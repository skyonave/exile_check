import 'dart:math' as math;
import 'dart:typed_data';
import 'digits.dart';
import 'tabs.dart';
export 'tabs.dart';

class StashFrame {
  StashFrame(this.bgra, this.width, this.height);
  final Uint8List bgra;
  final int width, height;
  double get scale => height / 1152;
  bool get valid =>
      height >= 720 &&
      width >= height * .62 &&
      bgra.length == width * height * 4;

  int _index(int x, int y) =>
      4 * (((y + .5) * scale).floor() * width + ((x + .5) * scale).floor());

  // Sample at pixel centres without rounding first to the reference grid
  // and again to the screen. A one-pixel error matters for small Quad icons.
  int channel(double x, double y, int c) {
    final ix = x.floor(), iy = y.floor();
    final k = (iy * width + ix) * 4 + 2 - c;
    final dx = x - ix, dy = y - iy;
    final next = k + width * 4;
    final top = bgra[k] + dx * (bgra[k + 4] - bgra[k]);
    final bottom = bgra[next] + dx * (bgra[next + 4] - bgra[next]);
    return (top + dy * (bottom - top)).round();
  }

  Uint8List patch(
    num x,
    num y, {
    double step = 1,
    double? factor,
    double gain = 1,
  }) {
    final data = Uint8List(56 * 18);
    for (var j = 0; j < 18; j++) {
      for (var i = 0; i < 56; i++) {
        final sx = (x + (i - 25.5) * step) * (factor ?? scale) - .5,
            sy = (y + (j - 25.5) * step) * (factor ?? scale) - .5;
        final k = 4 * (sy.floor() * width + sx.floor());
        int gray(int k) =>
            math.min(bgra[k], math.min(bgra[k + 1], bgra[k + 2]));
        double line(int p) =>
            gray(p) + (gray(p + 4) - gray(p)) * (sx - sx.floor());
        final v = line(k) + (line(k + 4 * width) - line(k)) * (sy - sy.floor());
        data[j * 56 + i] = math.min(255, (v * gain).round());
      }
    }
    // Suppress bright item art behind small white numbers.
    final result = Uint8List(data.length);
    for (var i = 0; i < data.length; i++) {
      final v = data[i];
      int at(int delta) => data[(i + delta).clamp(0, data.length - 1)];
      final mean = (at(-2) + at(2) + at(-112) + at(112)) / 4;
      result[i] = ((v - 90 + .25 * (v - mean)) * 255 / 130).round().clamp(
        0,
        255,
      );
    }
    return result;
  }
}

// Compare low-resolution colour samples. Skip the stack count and tier numerals.
Uint8List _signature(int Function(int, int, int) channel) {
  final values = <int>[];
  void sample(int x, int y) {
    for (var c = 0; c < 3; c++) {
      var sum = 0;
      for (var j = 1 + y * 3; j < 4 + y * 3; j++) {
        for (var i = 1 + x * 3; i < 4 + x * 3; i++) {
          sum += channel(i, j, c);
        }
      }
      values.add(sum ~/ 9);
    }
  }

  for (var y = 0; y < 10; y++) {
    for (var x = 0; x < 10; x++) {
      if ((y < 4 && x < 8) || (y > 6 && x > 6)) continue;
      sample(x, y);
    }
  }
  // Recover the visible part of the top row for short counts. Store
  // columns right to left so a wider number just shortens the comparison.
  for (var x = 7; x >= 2; x--) {
    for (var y = 0; y < 4; y++) {
      sample(x, y);
    }
  }
  return Uint8List.fromList(values);
}

Uint8List iconSignature(Uint8List rgba) => _signature((i, j, c) {
  final k = (j * 32 + i) * 4;
  return rgba[k + c] * rgba[k + 3] ~/ 255;
});

double stackSimilarity(Uint8List a, Uint8List b, int? count) {
  final columns = count == null || count >= 100
      ? 6
      : count >= 10
      ? 2
      : 0;
  return similarity(a, b, length: a.length - columns * 4 * 3);
}

double similarity(Uint8List a, Uint8List b, {int? length}) {
  var dot = 0, energy = 0;
  for (var i = 0; i < (length ?? a.length); i++) {
    dot += a[i] * b[i];
    energy += a[i] * a[i] + b[i] * b[i];
  }
  return energy == 0 ? 0 : 2 * dot / energy;
}

typedef Unresolved = ({
  int slot,
  int? count,
  List<String> candidates,
  int width,
  int height,
});
typedef StashSlot = ({int slot, int width, int height});

extension SlotArea on Unresolved {
  StashSlot get area => (slot: slot, width: width, height: height);
}

typedef StashRead = ({
  Map<String, int> counts,
  List<Unresolved> pending,
  Map<String, List<StashSlot>> positions,
  // Individual stacks can have different prices even for the same item.
  Map<int, int> stackSizes,
});

extension ReadStash on StashFrame {
  Uint8List slotIcon(int x, int y, int w, int h) => _signature((i, j, c) {
    final v = channel(
      (x + (i - 15.5) * w / 32) * scale - .5,
      (y + (j - 15.5) * h / 32) * scale - .5,
      c,
    );
    return math.max(0, v - (c == 2 ? 23 : 5));
  });

  // Dark blue background distinguishes occupied cells from ghost icons.
  bool _occupied(int x, int y, int size) {
    final r = size ~/ 2 - 1;
    var count = 0, lit = 0, blue = 0;
    for (var j = -r; j <= r; j += 2) {
      for (var i = -r; i <= r; i += 2) {
        final k = _index(x + i, y + j);
        final v = math.max(bgra[k + 1], bgra[k + 2]);
        if (v > 90) lit++;
        if (v < 25 && bgra[k] > v + 10) count++;
        if (v < 35 && bgra[k] > v + 6) blue++;
      }
    }
    // Large, bright orbs can cover all but the corners of the blue backing.
    return lit >= 4 &&
        (count >= 60 ||
            (count >= 24 && lit >= 60) ||
            (blue >= 32 && lit >= 140));
  }

  // Match long horizontal ridges, including the ones around empty sockets.
  static const _minimumRimScore = .38;
  // A partial rim match can also occur on a regular grid. Only rely on
  // position alone when most edges line up. Currency keeps its icon checks.
  bool trustPositions(StashTab tab, int dy) =>
      !tab.grid && tab != StashTab.currency && rimScore(tab, dy) >= .60;

  double rimScore(StashTab tab, int dy) {
    final r = tab.size ~/ 2 + 2;
    int strip(int x, int y) {
      var light = 0;
      for (var i = -20; i <= 20; i += 4) {
        final k = _index(x + i, y);
        light += math.min(bgra[k], math.min(bgra[k + 1], bgra[k + 2]));
      }
      return light ~/ 11;
    }

    var edges = 0, sampled = 0;
    for (final (index, (x, y, _)) in tab.sockets.indexed) {
      if (tab.dimensions(index).$2 != tab.size) continue;
      sampled++;
      for (final sign in [-1, 1]) {
        final center = y + dy + sign * r;
        var peak = 0;
        for (var i = -2; i <= 2; i++) {
          peak = math.max(peak, strip(x, center + i));
        }
        if (peak > strip(x, center - sign * 5) + 14 &&
            peak > strip(x, center + sign * 4) + 7) {
          edges++;
        }
      }
    }
    return sampled == 0 ? 0 : edges / (sampled * 2);
  }

  ({StashTab tab, int dy})? specialLayout() {
    if (!valid) return null;
    var best = _minimumRimScore;
    ({StashTab tab, int dy})? winner;
    for (final tab in StashTab.values.where((t) => !t.grid)) {
      for (final dy in const [0, 38]) {
        final score = rimScore(tab, dy);
        if (score > best) {
          best = score;
          winner = (tab: tab, dy: dy);
        }
      }
    }
    return winner;
  }

  StashRead? read(
    Map<String, Uint8List> icons, {
    StashTab tab = StashTab.currency,
    int dy = 0,
    List<Map<String, Object>>? decisions,
  }) {
    if (!valid || tab.grid) return null;
    final byPosition = trustPositions(tab, dy);
    final smallRunes =
        height < 1000 && (tab == StashTab.runes2 || tab == StashTab.idols);
    final counts = <String, int>{};
    final positions = <String, List<StashSlot>>{};
    final stackSizes = <int, int>{};
    final pending = <Unresolved>[];
    var anchors = 0;
    for (final (index, (x, top, fixed)) in tab.sockets.indexed) {
      final y = top + dy;
      final (w, h) = tab.dimensions(index);
      final cornerX = x - w ~/ 2 + 28, cornerY = y - h ~/ 2 + 28;
      if (!_occupied(
        x - w ~/ 2 + tab.size ~/ 2,
        y - h ~/ 2 + tab.size ~/ 2,
        tab.size,
      )) {
        continue;
      }
      int? readCount(double dx) => stackSize(
        // The last column on the left has a wider gutter beside the crystal.
        patch(
          cornerX + (tab == StashTab.essences && x == 249 ? 2 : 0) + dx,
          cornerY,
        ),
        compact: tab == StashTab.essences,
        fragments: tab == StashTab.fragments,
        brightArt: smallRunes,
        lowResolution: height < 1000,
      );
      var n = readCount(0);
      // At small scales a one-pixel stroke may fall between samples.
      if (smallRunes) {
        final left = readCount(-.5);
        if (left != null && left != n && left == readCount(.5)) n = left;
      }
      late final icon = slotIcon(x, y, w, h);
      String? id = fixed;
      var score = 0.0;
      final matches = <String, double>{};
      if (id != null && !byPosition) {
        final known = icons[id];
        if (known != null) score = stackSimilarity(icon, known, null);
      } else if (id == null) {
        for (final entry in icons.entries) {
          final match = stackSimilarity(icon, entry.value, n);
          if (match > score) {
            score = match;
            id = entry.key;
          }
          if (match > .82) matches[entry.key] = match;
        }
      }
      final candidates = fixed != null
          ? [fixed]
          : ([
              for (final entry in matches.entries)
                if (score - entry.value < .04) entry.key,
            ]..sort((a, b) => matches[b]!.compareTo(matches[a]!)));
      // Accept slightly softer free-slot icons only with a clear runner-up gap.
      final threshold = switch (fixed) {
        'mirror' => .92,
        null
            when id != 'mirror' &&
                matches.entries.every(
                  (e) => e.key == id || score - e.value >= .07,
                ) =>
          .90,
        null => .92,
        _ when tab == StashTab.currency => .86,
        _ => .75,
      };
      final positioned = byPosition && fixed != null;
      decisions?.add({
        'slot': index,
        'x': (x * scale).round(),
        'y': (y * scale).round(),
        'width': (w * scale).round(),
        'height': (h * scale).round(),
        'best': ?id,
        'quantity': ?n,
        if (!positioned) ...{
          'score': score,
          'threshold': threshold,
          'scores': matches,
        },
        'decision': id == null
            ? 'unmatched'
            : !positioned && score < threshold
            ? 'low_score'
            : candidates.length != 1
            ? 'ambiguous'
            : n == null
            ? 'quantity_unknown'
            : positioned
            ? 'position'
            : 'matched',
      });
      if (id == null ||
          ((!byPosition || fixed == null) && score < threshold) ||
          candidates.length != 1 ||
          n == null) {
        pending.add((
          slot: index,
          count: n,
          candidates: candidates,
          width: 1,
          height: 1,
        ));
        continue;
      }
      if (fixed != null) anchors++;
      counts[id] = (counts[id] ?? 0) + n;
      stackSizes[index] = n;
      (positions[id] ??= []).add((slot: index, width: 1, height: 1));
    }
    if (!byPosition &&
        (tab != StashTab.currency || anchors < 3) &&
        rimScore(tab, dy) <= _minimumRimScore) {
      return null;
    }
    return (
      counts: counts,
      pending: pending,
      positions: positions,
      stackSizes: stackSizes,
    );
  }
}
