import 'dart:math' as math;
import 'dart:typed_data';

import 'reader.dart';
import 'digits.dart';

typedef _Size = (int, int);
typedef _Template = ({String id, Uint8List pixels, bool base, bool unique});
typedef _Match = ({double score, List<_Template> choices, _Size size});

final _tiers = {
  for (final row in currencyTiers)
    for (final id in row) id: row,
};

// Area samples in normalized icon coordinates. The two masks let a level
// label or a large stack number cover the middle of a small icon.
Uint8List _sample(int Function(int, int, int) channel, bool mask) {
  final values = <int>[];
  for (var y = 0; y < 14; y++) {
    for (var x = 0; x < 14; x++) {
      if (mask &&
          ((x >= 3 && x <= 11 && y < 7) ||
              (x >= 6 && x < 12 && y >= 7 && y < 11))) {
        continue;
      }
      for (var c = 0; c < 3; c++) {
        final i = 2 * x + 2, j = 2 * y + 2;
        values.add(
          (channel(i, j, c) +
                  channel(i + 1, j, c) +
                  channel(i, j + 1, c) +
                  channel(i + 1, j + 1, c)) ~/
              4,
        );
      }
    }
  }
  return Uint8List.fromList(values);
}

// A pair of empty sockets covers both ends of a 2×1 icon. Compare the
// remaining artwork, including the buckle, against bases as well as uniques.
final _outsideSockets = [
  for (var y = 0; y < 14; y++)
    for (var x = 0; x < 14; x++)
      if (math.pow((x + 1.5) * 3.5 % 28 - 14, 2) +
              math.pow((y + 1.5) * 1.75 - 14, 2) >=
          121)
        for (var c = 0; c < 3; c++) (14 * y + x) * 3 + c,
];

// Centre each colour channel separately. A red overlay adds a constant
// to one channel, while dimming scales the entire image.
double _colourContrast(Uint8List a, Uint8List b, {bool maskCorners = false}) {
  final n = (maskCorners ? _favourPixels.length : a.length) ~/ 3;
  var aa = 0, bb = 0, ab = 0;
  for (var c = 0; c < 3; c++) {
    var sumA = 0, sumB = 0;
    for (var j = 0; j < n; j++) {
      final i = (maskCorners ? _favourPixels[j * 3] : j * 3) + c;
      final x = a[i], y = b[i];
      sumA += x;
      sumB += y;
      aa += x * x;
      bb += y * y;
      ab += x * y;
    }
    aa -= sumA * sumA ~/ n;
    bb -= sumB * sumB ~/ n;
    ab -= sumA * sumB ~/ n;
  }
  if (aa < n * 48 || bb < n * 48) return 0;
  return ab / math.sqrt(aa * bb);
}

double _contrastScore(
  Uint8List a,
  Uint8List b, {
  bool socketed = false,
  bool dimmed = false,
  bool maskCorners = false,
}) {
  var sumA = 0, sumB = 0, aa = 0, bb = 0, ab = 0;
  final indices = socketed
      ? _outsideSockets
      : maskCorners
      ? _favourPixels
      : null;
  final step = dimmed ? 3 : 1;
  final n = (indices?.length ?? a.length) ~/ step;
  for (var j = 0; j < n; j++) {
    final i = indices?[j * step] ?? j * step;
    // On grey Ritual offers the green channel is least affected by the
    // blue/red cell backing. Compare it to the reference icon's luminance.
    final x = dimmed ? a[i + 1] : a[i];
    final y = dimmed ? (b[i] + 2 * b[i + 1] + b[i + 2]) ~/ 4 : b[i];
    sumA += x;
    sumB += y;
    aa += x * x;
    bb += y * y;
    ab += x * y;
  }
  // Don't amplify near-flat cell noise into a confident silhouette.
  if (dimmed && aa * n - sumA * sumA < 16 * n * n) return 0;
  final energy = (aa * n - sumA * sumA) * (bb * n - sumB * sumB);
  if (energy <= 0) return 0;
  final correlation = (ab * n - sumA * sumB) / math.sqrt(energy);
  if (!socketed) return correlation;
  // Cap the brightness correction so a faint outline can't win on shape alone.
  return math.min(2 * ab / (aa + bb) + .10, (1 + correlation) / 2);
}

// Deferred favours have a frame, a seal in the lower right and may be
// dimmed. Compare the remaining art independently of its overall brightness.
final _favourPixels = [
  for (var y = 1; y < 13; y++)
    for (var x = 1; x < 13; x++)
      if (!(y < 5 && x < 3 || y > 8 && x > 8))
        for (var c = 0; c < 3; c++) 3 * (y * 14 + x) + c,
];

double _favourScore(Uint8List a, Uint8List b) {
  var aa = 0, bb = 0, ab = 0;
  for (final i in _favourPixels) {
    aa += a[i] * a[i];
    bb += b[i] * b[i];
    ab += a[i] * b[i];
  }
  if (aa == 0 || bb == 0 || aa < .10 * bb || aa > 2 * bb) return 0;
  return ab / math.sqrt(aa * bb);
}

Uint8List _keyDetail(int Function(int, int, int) channel) =>
    Uint8List.fromList([
      for (var y = 17; y < 28; y++)
        for (var x = 17; x < 29; x++)
          for (var c = 0; c < 3; c++) channel(x, y, c),
    ]);

class QuadIndex {
  static const reviewThreshold = .75;
  final _groups = <(_Size, bool), List<_Template>>{};
  final _offerIcons = <_Size, List<_Template>>{};
  final _single = <String>{};
  final _fragments = <String>{};
  final _art = <String, Uint8List>{};
  final _emblems = <String, Uint8List>{};
  final _tabletRims = <Uint8List>[];
  final _runeSymbols = <String, Uint8List>{};
  final _stacks = <_Template>[];

  void addOfferSignature(String id, Uint8List pixels, int width, int height) {
    if (pixels.length != 14 * 14 * 3) throw FormatException(id);
    (_offerIcons[(width, height)] ??= []).add(
      (id: id, pixels: pixels, unique: true, base: false),
    );
  }

  void add(
    String id,
    Uint8List rgba,
    int width,
    int height, {
    bool base = false,
    bool tablet = false,
    bool unique = false,
    bool markedOnly = false,
    bool single = false,
    bool centerSquare = false,
    bool fragment = false,
    bool keyEmblem = false,
  }) {
    if (single) _single.add(id);
    if (fragment && !id.endsWith('-splinter') && id != 'call-of-the-shadows') {
      _fragments.add(id);
    }
    final size = (width, height);
    if (_tiers[id] case final family?) {
      if (id != family.first) return;
    }
    if (!base && !unique && !single && size == (1, 1)) {
      _stacks.add((
        id: id,
        base: false,
        unique: false,
        pixels: iconSignature(rgba),
      ));
    }
    int pixel(int x, int y, int c) {
      if (centerSquare) {
        y = ((y + .5) * 1.5 - 8).floor();
        if (y < 0 || y >= 32) return 0;
      }
      final k = (32 * y + x) * 4;
      return rgba[k + c] * rgba[k + 3] ~/ 255;
    }

    if (keyEmblem) _emblems[id] = _keyDetail(pixel);
    if (id.startsWith('ancient-rune-of-')) _runeSymbols[id] = _symbol(pixel);
    for (final mask in [false, if (!base && !unique && !single) true]) {
      final icon = (
        id: id,
        base: base,
        unique: unique,
        pixels: _sample(pixel, mask),
      );
      if (!mask && !base && !unique) _art[id] = icon.pixels;
      if (tablet && !mask) _tabletRims.add(_rim(icon.pixels));
      if (unique) (_offerIcons[size] ??= []).add(icon);
      if (!markedOnly) (_groups[(size, mask)] ??= []).add(icon);
    }
  }

  // Normalized RGB of the brighter parts of a 14x14 icon. Ignore the
  // dark slot backing and the white number in the top left corner.
  static (double, double, double)? _tint(Uint8List pixels) {
    var r = 0, g = 0, b = 0;
    for (var i = 0; i < pixels.length; i += 3) {
      if (i < 42 * 5 && i % 42 < 3 * 6) continue;
      if (pixels[i] < 45 && pixels[i + 1] < 45 && pixels[i + 2] < 45) continue;
      r += pixels[i];
      g += pixels[i + 1];
      b += pixels[i + 2];
    }
    final sum = r + g + b;
    return sum == 0 ? null : (r / sum, g / sum, b / sum);
  }

  // Keep the fine strokes of the symbol at 32px, excluding the label.
  static Uint8List _symbol(int Function(int, int, int) pixel) =>
      Uint8List.fromList([
        for (var y = 6; y < 26; y++)
          for (var x = 5; x < 27; x++)
            if (y >= 16 || x >= 15)
              for (var c = 0; c < 3; c++) pixel(x, y, c),
      ]);

  void _resolveRune(_Board board, int col, int row, List<_Template> choices) {
    final scores = {for (final id in _runeSymbols.keys) id: 0.0};
    // Account for subpixel alignment of Quad cells at fractional UI scales.
    for (final dx in [-.5, 0.0, .5]) {
      for (final dy in [-.5, 0.0, .5]) {
        final pixels = _symbol(
          (x, y, c) => board.frame.channel(
            (QuadLayout.left(col) + board.layout.dx + (x + .5) * 28 / 32) *
                    board.s -
                .5 +
                dx,
            (QuadLayout.top(row) + board.layout.dy + (y + .5) * 28 / 32) *
                    board.s -
                .5 +
                dy,
            c,
          ),
        );
        scores.updateAll(
          (id, prev) =>
              math.max(prev, _contrastScore(pixels, _runeSymbols[id]!)),
        );
      }
    }
    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    if (best.value >= .90 &&
        best.value - ranked[1].value >= .045 &&
        choices.any((c) => c.id == best.key)) {
      choices.removeWhere((c) => c.id != best.key);
    }
  }

  // Similar runes and keys share the same background. Compare the artwork
  // where the variants actually differ, without counting the stack label.
  void _resolveVariants(_Board board, int x, int y, List<_Template> choices) {
    final ids = choices.map((c) => c.id).toSet();
    if (ids.length < 2 || ids.any((id) => !_art.containsKey(id))) return;
    if (board.side == 24 && ids.every(_runeSymbols.containsKey)) {
      _resolveRune(board, x, y, choices);
      return;
    }
    // On reliquary keys the only difference can be a tiny Roman numeral.
    if (ids.every(_emblems.containsKey)) {
      final image = board.emblem(x, y);
      final scores = {
        for (final id in ids) id: similarity(image, _emblems[id]!),
      };
      final keys = ids.toList()
        ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
      final best = scores[keys.first]!;
      if (best >= .87 && best - scores[keys[1]]! >= .012) {
        choices.removeWhere((c) => c.id != keys.first);
      }
      return;
    }
    final image = board.sample(x, y, (1, 1), false);
    final scores = <String, double>{};
    for (final id in ids) {
      scores[id] = _contrastScore(image, _art[id]!);
    }
    final sorted = ids.toList()
      ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    final winner = sorted.first;
    if (board.layout.tab == StashTab.inventory &&
        (ids.every((id) => id.contains('essence-of-')) ||
            ids.every(const {'scrap', 'vaal-armourers-infuser'}.contains))) {
      // Check colour outside the count before trusting a small shape advantage.
      final tint = _tint(image);
      if (tint == null) return;
      var best = double.infinity, second = double.infinity;
      String? match;
      for (final id in ids) {
        final other = _tint(_art[id]!);
        if (other == null) return;
        final error =
            (tint.$1 - other.$1).abs() +
            (tint.$2 - other.$2).abs() +
            (tint.$3 - other.$3).abs();
        if (error < best) {
          second = best;
          best = error;
          match = id;
        } else {
          second = math.min(second, error);
        }
      }
      if (match != null &&
          best <= .035 &&
          second - best >= .015 &&
          scores[match]! >= .73 &&
          scores[match]! >= scores[winner]! - .04) {
        choices.removeWhere((c) => c.id != match);
        return;
      }
    }
    if (scores[winner]! < .87) return;
    final a = _art[winner]!;
    for (final id in sorted.skip(1)) {
      final b = _art[id]!;
      var delta = 0, separation = 0;
      for (var i = 0; i < image.length; i++) {
        if (i < 42 * 5 && i % 42 < 3 * 5) continue;
        final difference = a[i] - b[i];
        if (difference.abs() < 18) continue;
        delta += (2 * image[i] - a[i] - b[i]) * difference;
        separation += difference * difference;
      }
      if (separation < 5000 || delta < .45 * separation) return;
    }
    choices.removeWhere((c) => c.id != winner);
  }

  // A currency match inside a shield must never split the offer. Several
  // adjacent items or a bronze part of the art can suggest extra end points.
  // Compare whole icons at each plausible size before choosing the bounds.
  _Match? _markedOffer(_Board board, int col, int row) {
    final bounds = board.uniqueBounds(col, row);
    _Match? match;
    for (final size in bounds) {
      final scores = <_Template, double>{};
      var best = 0.0;
      // Some staff icons occupy only the centre column of a 2×4 offer.
      for (final shape in [size, if (size == (2, 4)) (1, 4)]) {
        final pixels = board.sample(
          col,
          row,
          shape,
          false,
          centered: shape != size,
        );
        final raw = board.sample(
          col,
          row,
          shape,
          false,
          centered: shape != size,
          raw: true,
        );
        for (final icon in _offerIcons[shape] ?? const <_Template>[]) {
          final score = math.max(
            similarity(pixels, icon.pixels),
            _colourContrast(raw, icon.pixels),
          );
          if (score < reviewThreshold) continue;
          scores[icon] = score;
          best = math.max(best, score);
        }
      }
      if (match != null && best <= match.score) continue;
      final choices =
          scores.keys.where((v) => scores[v]! >= best - .035).toList()
            ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
      match = (size: size, score: best, choices: choices);
    }
    return match;
  }

  // On small icons a bright label can hide most of the artwork.
  // Only resolve a tie if contrast across both masks confirms the leader.
  void _confirmStack(_Board board, int col, int row, List<_Template> choices) {
    final leader = choices.first.id;
    final scores = {for (final item in choices) item.id: 0.0};
    if (scores.length == 1) return;
    for (final mask in const [true, false]) {
      final pixels = board.sample(col, row, (1, 1), mask);
      final matches = <String, double>{};
      for (final item in _groups[((1, 1), mask)] ?? const <_Template>[]) {
        if (!scores.containsKey(item.id)) continue;
        final score = _contrastScore(pixels, item.pixels);
        matches[item.id] = math.max(matches[item.id] ?? -1.0, score);
      }
      if (matches.length != scores.length) return;
      scores.updateAll((id, score) => score + matches[id]! / 2);
    }
    final lead = scores[leader]!;
    if (lead >= .70 &&
        scores.entries.every((e) => e.key == leader || lead - e.value >= .08)) {
      choices.removeWhere((item) => item.id != leader);
    }
  }

  // On Quad the count and the III label obscure most of the centre.
  static Uint8List _outsideTier(Uint8List pixels) => Uint8List.fromList([
    for (var y = 0; y < 14; y++)
      for (var x = 0; x < 14; x++)
        if (!(y < 8 && x >= 3 && x <= 7 ||
            y >= 3 && y <= 10 && x >= 4 && x <= 12))
          for (var c = 0; c < 3; c++) pixels[(y * 14 + x) * 3 + c],
  ]);

  // Large white charges cover the centre of ordinary tablets in Quad.
  static Uint8List _rim(Uint8List p) => Uint8List.fromList([
    for (var i = 0; i < p.length; i++)
      if (i ~/ 42 < 3 || i ~/ 42 >= 11 || i % 42 < 6 || i % 42 >= 36) p[i],
  ]);

  bool _chargedTablet(_Board board, int x, int y) {
    if (_tabletRims.isEmpty) return false;
    final p = board.sample(x, y, (1, 1), false);
    var white = 0;
    for (var row = 4; row < 10; row++) {
      for (var col = 3; col < 11; col++) {
        final k = (row * 14 + col) * 3;
        if (p[k] > 155 && p[k + 1] > 155 && p[k + 2] > 155) white++;
      }
    }
    if (white < 5) return false;
    final rim = _rim(p);
    return _tabletRims.any((t) => similarity(rim, t) >= .91);
  }

  _Match? _match(_Board board, int col, int row) {
    var best = 0.0;
    _Size size = (1, 1);
    final scored = <_Template, double>{};
    // In a regular tab the icon and the digits have the same size as in
    // currency sockets. Ignore the corner occupied by the stack label.
    final count = board.side == 12 ? board.quantity(col, row, 1) : null;
    if (count != null) {
      final pixels = board.frame.slotIcon(
        46 + col * 56 + board.layout.dx,
        163 + row * 56 + board.layout.dy,
        56,
        56,
      );
      for (final item in _stacks) {
        final score = stackSimilarity(pixels, item.pixels, count);
        if (score >= .86) {
          scored[item] = score;
          best = math.max(best, score);
        }
      }
      if (board.layout.tab == StashTab.inventory && scored.isEmpty) {
        // A wide digit can cover a thin tool. Validate the remaining
        // silhouette independently, including the margin to the runner-up.
        _Template? winner;
        var lead = 0.0, second = 0.0;
        for (final item in _stacks) {
          final score = stackSimilarity(pixels, item.pixels, null);
          if (score > lead) {
            second = lead;
            lead = score;
            winner = item;
          } else {
            second = math.max(second, score);
          }
        }
        if (winner != null &&
            lead >= .92 &&
            lead - second >= .07 &&
            stackSimilarity(pixels, winner.pixels, count) >= .78) {
          best = lead;
          scored[winner] = lead;
        }
      }
    }
    if (board.layout.tab == StashTab.favours && best < .93) {
      final pixels = board.sample(col, row, (1, 1), false);
      for (final item in _groups[((1, 1), false)] ?? const <_Template>[]) {
        if (item.base || item.unique) continue;
        final score = _favourScore(pixels, item.pixels);
        if (score >= .90) {
          scored[item] = score;
          best = math.max(best, score);
        }
      }
    }
    final knownStack = best >= .93;
    for (final group in _groups.entries) {
      if (knownStack) break;
      final (shape, mask) = group.key;
      if (!board.fits(col, row, shape)) continue;
      final pixels = board.sample(col, row, shape, mask);
      final tiered =
          board.side == 24 &&
              shape == (1, 1) &&
              !mask &&
              board.tier(col, row) > 1
          ? _outsideTier(pixels)
          : null;
      final socketed =
          shape == (2, 1) &&
          board.hasSocket(col, row) &&
          board.hasSocket(col + 1, row);
      for (final item in group.value) {
        var score = socketed
            ? _contrastScore(pixels, item.pixels, socketed: true)
            : similarity(pixels, item.pixels);
        if (tiered != null && _tiers.containsKey(item.id) && score >= .74) {
          final visible = similarity(tiered, _outsideTier(item.pixels));
          if (visible >= .88 && visible > score) score = visible;
        }
        // A three- or four-digit stack spans the upper half of a Quad cell.
        // Require independent confirmation from the digits before using
        // the lower half alone, never infer a stack from colour alone.
        if (board.side == 24 &&
            shape == (1, 1) &&
            !mask &&
            item.id == 'verisium') {
          const start = 7 * 14 * 3;
          final lower = similarity(
            Uint8List.sublistView(pixels, start),
            Uint8List.sublistView(item.pixels, start),
          );
          if (lower > .91 &&
              board.quantity(col, row, 1, wideStack: true) != null) {
            score = lower;
          }
        }
        if (score < .69) continue;
        if (score > best) {
          best = score;
          size = shape;
        }
        if (score >= best - .035) scored[item] = score;
      }
    }
    if (best == 0) return null;
    final choices = [
      for (final entry in scored.entries)
        if (entry.value >= best - .035) entry.key,
    ];
    choices.sort((a, b) => scored[b]!.compareTo(scored[a]!));
    if (!board.layout.tab.offers &&
        size == (1, 1) &&
        choices.length > 1 &&
        choices.every((c) => !c.unique && !c.base)) {
      _resolveVariants(board, col, row, choices);
    }
    if ((board.side == 24 ||
            (board.layout.tab == StashTab.inventory &&
                best >= .90 &&
                _tiers.containsKey(choices.first.id))) &&
        size == (1, 1) &&
        choices.length > 1 &&
        choices.every(
          (v) => !v.unique && !v.base && !_emblems.containsKey(v.id),
        )) {
      _confirmStack(board, col, row, choices);
    }
    return (score: best, choices: choices, size: size);
  }

  // Unaffordable favours lose colour, and a red overlay can even change
  // the best RGB match. Compare all fitting shapes before consuming cells.
  // Include ordinary bases so a shared silhouette cannot win as a unique.
  _Match? _contrastOffer(_Board board, int x, int y, _Match? bronze) {
    _Template? winner;
    _Size size = (1, 1);
    var best = 0.0, second = 0.0;
    final rivals = <(_Template, double, _Size)>[];
    for (final entry in _groups.entries) {
      final (shape, mask) = entry.key;
      if (mask || !board.fits(x, y, shape)) continue;
      final image = board.sample(x, y, shape, false, raw: true);
      for (final item in entry.value) {
        final score = _contrastScore(
          image,
          item.pixels,
          dimmed: true,
          maskCorners: shape == (1, 1),
        );
        if (score < .80) continue;
        rivals.add((item, score, shape));
        if (score > best) {
          second = best;
          best = score;
          winner = item;
          size = shape;
        } else if (score > second) {
          second = score;
        }
      }
    }
    final leader = winner;
    if (leader == null || leader.base || best < .86) return null;
    final confirmed =
        leader.unique &&
        bronze != null &&
        bronze.size == size &&
        bronze.choices.any((e) => e.id == leader.id);
    if (board.layout.tab == StashTab.vendor && !confirmed) return null;
    final marked =
        confirmed || leader.unique && board.dimmedCorners(x, y, size);
    if (!marked && best < .91) {
      if (size != (1, 1) || best < .90 || best - second < .08) return null;
      final image = board.sample(x, y, size, false, raw: true);
      if (_colourContrast(image, leader.pixels, maskCorners: true) < .86) {
        return null;
      }
    }
    if (best - second < (marked ? .03 : .04)) {
      // Some omens share an outline. Use colour detail only among the
      // close matches for that same silhouette and footprint.
      if (size != (1, 1) || board.layout.tab == StashTab.vendor) return null;
      final image = board.sample(x, y, size, false, raw: true);
      final colours = <(_Template, double)>[];
      for (final (item, score, shape) in rivals) {
        if (best - score >= .04) continue;
        if (shape != size || item.base) return null;
        colours.add((
          item,
          _colourContrast(image, item.pixels, maskCorners: true),
        ));
      }
      colours.sort((a, b) => b.$2.compareTo(a.$2));
      final (item, score) = colours.first;
      if (score < (item == leader ? .86 : .91) || score - colours[1].$2 < .04) {
        return null;
      }
      return (size: size, choices: [item], score: score);
    }
    return (size: size, choices: [leader], score: best);
  }

  StashRead? read(
    StashFrame frame, {
    QuadLayout? layout,
    List<Map<String, Object>>? decisions,
  }) {
    if (!frame.valid) return null;
    layout ??= QuadLayout.detect(frame);
    if (layout == null) return null;
    final board = _Board(frame, layout);
    final counts = <String, int>{};
    final positions = <String, List<StashSlot>>{};
    final stackSizes = <int, int>{};
    final pending = <Unresolved>[];
    for (var i = 0; i < board.occupied.length; i++) {
      if (!board.occupied[i]) continue;
      final x = i % layout.cells, y = i ~/ layout.cells;
      if (!layout.tab.offers && board.corruptedWaystone(x, y)) {
        decisions?.add({'slot': i, 'decision': 'waystone'});
        continue;
      }
      final marked = layout.tab.offers ? _markedOffer(board, x, y) : null;
      var match = marked;
      if ((layout.tab == StashTab.favours || marked != null) &&
          (marked == null ||
              marked.score < .93 ||
              marked.choices.length != 1)) {
        match = _contrastOffer(board, x, y, marked) ?? marked;
      }
      match ??= _match(board, x, y);
      final trace = decisions == null
          ? null
          : <String, Object>{
              'slot': i,
              'decision': match == null ? 'unmatched' : 'filtered',
              if (match != null) ...{
                'score': match.score,
                'best': match.choices.first.id,
                'width': match.size.$1,
                'height': match.size.$2,
              },
            };
      if (trace != null) decisions!.add(trace);
      if (match == null) continue;
      if (layout.tab == StashTab.quad &&
          match.size == (1, 1) &&
          match.score < .84 &&
          _chargedTablet(board, x, y)) {
        trace?['decision'] = 'tablet';
        continue;
      }
      if (marked != null && match.score < .82) {
        trace?['decision'] = 'uncertain_mark';
        board.consume(x, y, marked.size);
        pending.add((
          slot: i,
          width: marked.size.$1,
          height: marked.size.$2,
          count: 1,
          candidates: marked.choices.map((e) => e.id).toSet().toList(),
        ));
        continue;
      }

      // Vendor stock includes ordinary equipment and waystones. Never
      // promote a mixed base/currency match to a unique or a review row.
      if (layout.tab == StashTab.vendor &&
          match.choices.any((choice) => !choice.unique)) {
        trace?['decision'] = 'vendor_non_unique';
        continue;
      }
      // Unaffordable Ritual offers have grey highlights and muted artwork.
      // Only break a tie with an ordinary base when the best match is a
      // unique and both markers agree with its footprint.
      if (layout.tab == StashTab.favours &&
          match.score >= .82 &&
          match.choices.first.unique &&
          match.choices.any((e) => e.base) &&
          board.dimmedCorners(x, y, match.size)) {
        match = (
          size: match.size,
          score: match.score,
          choices: match.choices.where((e) => e.unique).toList(),
        );
      }
      // A weak base match across adjacent rewards must not consume them.
      if (layout.tab.offers && match.score < .82 && match.choices.first.base) {
        trace?['decision'] = 'weak_base';
        continue;
      }
      final first = match.choices.first;
      if (match.score < reviewThreshold && !first.base) {
        trace?['decision'] = 'below_review_threshold';
        continue;
      }
      // Several stacked belts can look like one tall equipment base. Keep
      // scanning the next row if it contains a stronger independent match.
      if (first.base && match.score < .82 && match.size.$2 > 1) {
        final next = _match(board, x, y + 1);
        if (next != null &&
            next.score >= .84 &&
            next.choices.every((e) => !e.base)) {
          continue;
        }
      }
      board.consume(x, y, match.size);
      if (match.choices.any((v) => v.base)) {
        trace?['decision'] = 'base';
        continue;
      }
      final family = _tiers[first.id];
      final tier = family == null ? 1 : board.tier(x, y);
      final detected =
          first.unique ||
              _single.contains(first.id) ||
              (_fragments.contains(first.id) &&
                  !layout.tab.offers &&
                  board.noStackLabel(x, y, match.size, _art[first.id]!))
          ? 1
          : (layout.cells == 24 && first.id == 'verisium'
                    ? board.quantity(x, y, tier, wideStack: true)
                    : null) ??
                board.quantity(x, y, tier) ??
                (layout.tab == StashTab.favours
                    ? board.quantity(x, y, tier, gain: 2) ??
                          board.quantity(x, y, tier, gain: 4)
                    : null);
      // The bright swirl on a rune can look like a second digit. Require
      // changed pixels relative to the original art for a two-digit stack.
      final quantity =
          layout.tab == StashTab.quad &&
              first.id.contains('-rune-of-') &&
              detected != null &&
              detected >= 10 &&
              detected < 20 &&
              match.score >= .95 &&
              _art.containsKey(first.id) &&
              board.noStackLabel(x, y, match.size, _art[first.id]!)
          ? 1
          : detected;
      final choices = {
        for (final m in match.choices)
          if (!m.base) m.id,
      }.toList();
      if (layout.tab == StashTab.inventory &&
          choices.length > 1 &&
          first.id.startsWith('uncut-') &&
          first.id.contains('-gem-') &&
          match.score >= .84) {
        final prefix = first.id.substring(0, first.id.lastIndexOf('-') + 1);
        if (choices.every((id) => id.startsWith(prefix))) {
          final level = board.uncutLevel(x, y);
          final selected = '$prefix$level';
          if (level != null && choices.contains(selected)) {
            choices.retainWhere((id) => id == selected);
          }
        }
      }
      // Tier bars distinguish higher currency tiers from fragments with
      // similar colours. A single icon is shared by the entire family.
      if (family != null && (choices.length == 1 || tier > 1)) {
        choices
          ..clear()
          ..add(family[tier - 1]);
      }
      final threshold = first.unique ? .82 : .84;
      trace?.addAll({
        'threshold': threshold,
        'tier': tier,
        'decision': choices.length > 1
            ? 'ambiguous'
            : quantity == null
            ? 'quantity_unknown'
            : match.score < threshold
            ? 'low_score'
            : 'matched',
      });
      if (choices.length > 1 || quantity == null || match.score < threshold) {
        pending.add((
          slot: i,
          count: quantity,
          candidates: choices,
          width: match.size.$1,
          height: match.size.$2,
        ));
        continue;
      }
      stackSizes[i] = quantity;
      (positions[choices.single] ??= []).add((
        slot: i,
        width: match.size.$1,
        height: match.size.$2,
      ));
      counts.update(
        choices.single,
        (n) => n + quantity,
        ifAbsent: () => quantity,
      );
    }
    return (
      counts: counts,
      pending: pending,
      positions: positions,
      stackSizes: stackSizes,
    );
  }
}

class QuadLayout {
  const QuadLayout(this.dx, this.dy, {this.tab = StashTab.quad});
  final StashTab tab;
  int get cells => tab.cells;
  final int dx, dy;
  static const pitch = 28;
  static double scale(int height) => height / 1151;
  static int left(int col) => 18 + pitch * col;
  static int top(int row) => 135 + pitch * row;

  // Both panels are centred in the space left of the inventory. Their
  // dividers are only a few pixels apart, but the titles are 57 px apart.
  static Iterable<QuadLayout> _offers(StashFrame frame, int width) sync* {
    final s = scale(frame.height);
    final center = (width / (2 * s)).round();
    for (final (tab, inset, dy) in const [
      (StashTab.vendor, 709, 159),
      (StashTab.favours, 714, 150),
    ]) {
      final dx = center - inset;
      if (dx >= 0 && (dx + 695) * s <= frame.width) {
        yield QuadLayout(dx, dy, tab: tab);
      }
    }
  }

  static QuadLayout? offerTitle(StashFrame frame, int width) {
    if (!frame.valid) return null;
    final s = scale(frame.height);
    final p = frame.bgra;
    QuadLayout? best;
    var most = 4;
    for (final panel in _offers(frame, width)) {
      final y = panel.tab == StashTab.vendor ? 221 : 164;
      var gold = 0;
      for (final x in const [-65, -56, 56, 65]) {
        for (final j in const [-6, 0, 6]) {
          final k =
              4 *
              (((y + j) * s).floor() * frame.width +
                  ((354 + panel.dx + x) * s).floor());
          if (p[k + 2] > 150 && p[k + 1] > 115 && p[k + 2] > p[k] + 35) {
            gold++;
          }
        }
      }
      if (gold > most) {
        best = panel;
        most = gold;
      }
    }
    return best;
  }

  // The backpack is anchored to the right edge, independent of the
  // left-hand window. Check both the title and the dark gold counter
  // before looking for dividers. Don't depend on the language or balance.
  static QuadLayout? inventoryTitle(StashFrame frame) {
    if (!frame.valid) return null;
    final s = scale(frame.height);
    final p = frame.bgra;
    int at(int right, int y) =>
        4 * ((y * s).floor() * frame.width + frame.width - (right * s).round());
    var title = 0;
    for (final x in const [254, 274, 434, 454]) {
      for (final y in const [67, 75, 82]) {
        final k = at(x, y);
        if (p[k + 2] > 160 && p[k + 1] > 130 && p[k + 2] > p[k] + 35) {
          title++;
        }
      }
    }
    if (title < 7) return null;
    var dark = 0, gold = 0;
    for (var x = 586; x <= 688; x += 2) {
      for (var y = 931; y <= 949; y += 2) {
        final k = at(x, y);
        if (p[k + 2] < 30 && p[k + 1] < 30 && p[k] < 30) dark++;
        if (p[k + 2] > 90 && p[k + 1] > 65 && p[k + 2] > p[k] + 40) gold++;
      }
    }
    if (dark < 280 || gold < 5) return null;
    return QuadLayout(
      (frame.width / s).round() - 709,
      497,
      tab: StashTab.inventory,
    );
  }

  // Hover tints the slot background green while the item's tooltip covers
  // other offers. Sample the perimeter so green artwork alone isn't enough.
  bool hoveredOffer(StashFrame frame) {
    if (!tab.offers && tab != StashTab.inventory) return false;
    final s = scale(frame.height);
    final p = frame.bgra;
    for (var row = 0; row < tab.rows; row++) {
      for (var col = 0; col < cells; col++) {
        var green = 0;
        for (final j in const [9, 17, 25, 32, 40, 47]) {
          for (final (x, y) in [(j, 5), (j, 50), (5, j), (50, j)]) {
            final k =
                4 *
                (((135 + dy + 56 * row + y) * s).floor() * frame.width +
                    ((18 + dx + 56 * col + x) * s).floor());
            final b = p[k], g = p[k + 1], r = p[k + 2];
            if (r < 15 && b < 15 && g > 19 && g > r + 16 && g > b + 14) {
              if (++green >= 6) return true;
            }
          }
        }
      }
    }
    return false;
  }

  // Test the odd Quad dividers before the 12×12 grid shared by both.
  // Rounding in the game can shift either axis independently.
  static QuadLayout? detect(
    StashFrame frame, {
    int? viewportWidth,
    QuadLayout? offer,
  }) {
    if (!frame.valid) return null;
    int? axis(_Board board, bool vertical, StashTab tab) {
      final cells = tab.cells;
      final linesToCheck = vertical ? cells : tab.rows;
      final samples = vertical ? tab.rows * 24 ~/ cells : 24;
      var best = 0;
      int? offset;
      // The folder bar moves only the horizontal dividers, not the pitch.
      final inventory = tab == StashTab.inventory;
      final minHits = inventory && vertical ? 11 : 30;
      final minLines = inventory && !vertical ? 2 : 6;
      for (final origin in [
        0,
        if (!vertical && !tab.offers && !inventory) 38,
      ]) {
        for (final delta in const [0, -1, 1, -2, 2, -3, 3, -4, 4]) {
          final shift = origin + delta;
          var votes = 0, lines = 0;
          for (var i = 1; i < linesToCheck; i += cells == 24 ? 2 : 1) {
            var hits = 0;
            final line = i * (672 ~/ cells) + shift;
            for (var cell = 0; cell < samples; cell++) {
              for (final inset in const [2, 4, 23, 25]) {
                final j = cell * pitch + inset;
                int light(int d) => vertical
                    ? board._light(18 + line + d, 135 + j)
                    : board._light(18 + j, 135 + line + d);
                final rim = math.max(light(0), math.max(light(-1), light(1)));
                if (rim <= 42 && rim >= math.max(light(-3), light(3)) + 3) {
                  hits++;
                }
              }
            }
            if (hits >= minHits) lines++;
            votes += hits;
          }
          if (lines >= minLines && votes > best + (inventory ? 12 : 48)) {
            best = votes;
            offset = shift;
          }
        }
      }
      return offset;
    }

    final board = _Board(frame, const QuadLayout(0, 0));
    final width = viewportWidth ?? frame.width;
    // A gold item in a normal stash can lie at a shop title's position.
    if (offer == null) {
      for (final tab in const [StashTab.quad, StashTab.regular]) {
        final x = axis(board, true, tab);
        if (x == null) continue;
        final y = axis(board, false, tab);
        if (y != null) return QuadLayout(x, y, tab: tab);
      }
    }
    // Manual scans can still use the grid alone if a title is obscured.
    final title = offer ?? offerTitle(frame, width);
    for (final panel in title == null ? _offers(frame, width) : [title]) {
      final QuadLayout(:tab, :dx, :dy) = panel;
      final shop = _Board(frame, QuadLayout(dx, dy));
      final y = axis(shop, false, tab);
      if (y == null) continue;
      final x = axis(shop, true, tab);
      if (x != null) {
        if (tab == StashTab.inventory) {
          return panel._alignInventory(frame, y);
        }
        return QuadLayout(dx + x, dy + y, tab: tab);
      }
    }
    return null;
  }

  // The strongest inner divider changes with the number of empty slots.
  // Use the continuous bronze trim below the grid when visible. Its centre
  // lies about four reference pixels below the end of the last cell.
  QuadLayout _alignInventory(StashFrame frame, int divider) {
    final s = scale(frame.height);
    final bottom = 135 + dy + 5 * 56;
    int red(int x, int y) => frame.bgra[(y * frame.width + x) * 4 + 2];
    var lines = 0, sum = 0.0;
    for (var y = (bottom * s).floor(); y <= ((bottom + 7) * s).ceil(); y++) {
      var hits = 0;
      for (var x = 28; x < 684; x += 8) {
        final r = red(((dx + x) * s).floor(), y);
        if (r >= 49 && r <= 105) hits++;
      }
      if (hits < 55) continue;
      lines++;
      sum += y + .5;
    }
    final shift = lines == 0
        ? math.min(0, divider + 2)
        : (sum / lines / s - bottom - 3.8).round().clamp(-2, 0);
    // At low resolution one physical pixel can cover two sample columns.
    // Move inside the left rim only when it overlaps the first column.
    var left = dx;
    if (frame.height < 1000) {
      bool rim(int x) {
        var hits = 0;
        for (var y = 10; y < 270; y += 4) {
          final r = red(x, ((135 + dy + y) * s).floor());
          if (r >= 28 && r <= 110) hits++;
        }
        return hits >= 40;
      }

      final start = ((18 + dx) * s).floor();
      final end = ((690 + dx) * s).floor();
      if (rim(start) && !rim(start - 1)) {
        left += rim(end + 2) ? (1 / s).ceil() : 1;
      }
    }
    return QuadLayout(left, dy + shift, tab: tab);
  }
}

class _Board {
  _Board(this.frame, this.layout) : s = QuadLayout.scale(frame.height);
  final QuadLayout layout;
  final StashFrame frame;
  final double s;
  int get side => layout.cells;
  int get zoom => 24 ~/ side;
  late final occupied = List.generate(
    layout.tab.capacity,
    (i) => _hasItem(i % side, i ~/ side),
  );
  int _offset(num x, num y) =>
      4 *
      (((135 + (y - 135 + .5) * zoom + layout.dy) * s).floor() * frame.width +
          ((18 + (x - 18 + .5) * zoom + layout.dx) * s).floor());
  int _light(int x, int y) {
    final k = _offset(x, y), p = frame.bgra;
    return math.min(p[k], math.min(p[k + 1], p[k + 2]));
  }

  bool _corner(int col, int row, {required bool start, bool dim = false}) {
    var hits = 0;
    for (var j = 0; j < 10; j++) {
      for (var i = 0; i < 10; i++) {
        final k = _offset(
          QuadLayout.left(col) + (start ? i : 55 - i) / 2,
          QuadLayout.top(row) + (start ? j : 55 - j) / 2,
        );
        final p = frame.bgra;
        final b = p[k], g = p[k + 1], r = p[k + 2];
        if (dim
            ? g > 9 && r >= g - 8 && (g - b).abs() < 11
            : r > 30 && r > g * 1.4 && g > 10 && b < g * .8) {
          hits++;
        }
      }
    }
    // The bottom right ornament can be partly covered by the item.
    final minimum = dim ? (start ? 45 : 24) : (start ? 35 : 18);
    return hits >= minimum;
  }

  // The offers UI marks a unique with opposite bronze corners.
  Iterable<_Size> uniqueBounds(int col, int row) sync* {
    if (!_corner(col, row, start: true)) return;
    for (var h = 1; h <= 4; h++) {
      for (var w = 1; w <= 2; w++) {
        if (fits(col, row, (w, h)) &&
            _corner(col + w - 1, row + h - 1, start: false)) {
          yield (w, h);
        }
      }
    }
  }

  bool dimmedCorners(int col, int row, _Size size) =>
      _corner(col, row, start: true, dim: true) &&
      _corner(col + size.$1 - 1, row + size.$2 - 1, start: false, dim: true);

  bool hasSocket(int col, int row) {
    final cx = QuadLayout.left(col) + 14, cy = QuadLayout.top(row) + 14;
    var hits = 0;
    for (final (x, y) in const [
      (9, 0),
      (8, 4),
      (6, 6),
      (4, 8),
      (0, 9),
      (-4, 8),
      (-6, 6),
      (-8, 4),
    ]) {
      for (final sign in const [-1, 1]) {
        final inner = _light(cx + sign * (x ~/ 2), cy + sign * (y ~/ 2));
        final rim = _light(cx + sign * x, cy + sign * y);
        if (inner < 32 && rim > inner + 17) hits++;
      }
    }
    return hits >= 10;
  }

  bool _hasItem(int col, int row) {
    var n = 0;
    for (var y = 2; y < 27; y += 3) {
      for (var x = 2; x < 27; x += 3) {
        final k = _offset(QuadLayout.left(col) + x, QuadLayout.top(row) + y),
            p = frame.bgra;
        final b = p[k], g = p[k + 1], r = p[k + 2];
        // Dim blue/red backing is still visible in the empty corners of
        // narrow items. Black grid cells have little chromatic contrast.
        if (b > 17 ||
            g > 20 ||
            r > 22 ||
            (layout.tab.offers &&
                (b >= 9 && b > g + 5 || r >= 13 && r > g + 8))) {
          n++;
        }
      }
    }
    return n >= 18;
  }

  bool fits(int col, int row, _Size size) {
    final (w, h) = size;
    if (col + w > side || row + h > layout.tab.rows) return false;
    for (var y = row; y < row + h; y++) {
      for (var x = col; x < col + w; x++) {
        if (!occupied[side * y + x]) return false;
      }
    }
    return true;
  }

  void consume(int col, int row, _Size size) {
    for (var y = row; y < row + size.$2; y++) {
      for (var x = col; x < col + size.$1; x++) {
        occupied[side * y + x] = false;
      }
    }
  }

  Uint8List sample(
    int col,
    int row,
    _Size size,
    bool mask, {
    bool centered = false,
    bool raw = false,
  }) => _sample((x, y, c) {
    final px = col * 28 + (centered ? 14 : 0) + (x + .5) * 28 * size.$1 / 32;
    final py = row * 28 + (y + .5) * 28 * size.$2 / 32;
    final sx = (18 + layout.dx + px * zoom) * s;
    final sy = (135 + layout.dy + py * zoom) * s;
    // Keep fine detail on 1x1 Quad icons that are already smaller than the template.
    final small = side == 24 && size == (1, 1);
    int read(int c) => small
        ? frame.bgra[4 * (sy.floor() * frame.width + sx.floor()) + 2 - c]
        : frame.channel(sx - .5, sy - .5, c);
    final v = read(c);
    if (raw) return v;
    final green = c == 1 ? v : read(1);
    if (green < 16 && v > green + 12) {
      return math.max(0, v - (c == 0 ? 42 : 25));
    }
    return v;
  }, mask);

  // In free slots a lone fragment may have no count. Only assume one if
  // the top left still shows the original icon, not an unreadable number.
  bool noStackLabel(int col, int row, _Size size, Uint8List art) {
    final actual = sample(col, row, size, false);
    if (similarity(actual, art) < .88) return false;
    var changed = 0;
    for (var y = 0; y < (side == 24 ? 9 : 5) / size.$2; y++) {
      for (var x = 0; x < (side == 24 ? 10 : 5) / size.$1; x++) {
        final k = (y * 14 + x) * 3;
        if (actual[k + 1] > art[k + 1] + 60 && actual[k + 1] > 100) {
          changed++;
        }
      }
    }
    return changed < 2;
  }

  Uint8List emblem(int col, int row) {
    final size = 28 * zoom;
    final left = 18 + layout.dx + col * size;
    final top = 135 + layout.dy + row * size;
    return _keyDetail(
      (x, y, c) => frame.channel(
        (left + (x + .5) * size / 32) * s - .5,
        (top + (y + .5) * size / 32) * s - .5,
        c,
      ),
    );
  }

  // Corrupted waystones have bright red Roman numerals over a dark
  // centre surrounded by a bronze rim. Red artwork alone (Vaal) is not
  // enough. The tier sits at the bottom right in a full-size cell.
  bool corruptedWaystone(int col, int row) {
    final pixels = sample(col, row, (1, 1), false, raw: true);
    var red = 0, bronze = 0, dark = 0;
    for (var y = 0; y < 14; y++) {
      for (var x = 0; x < 14; x++) {
        final k = (y * 14 + x) * 3;
        final r = pixels[k], g = pixels[k + 1], b = pixels[k + 2];
        if (y < 3 || x < 2 || x > 11) {
          if (r > 70 && g > 40 && r > b * 1.5) bronze++;
        }
        if (side == 24
            ? y >= 4 && y <= 10 && x >= 2 && x <= 11
            : y >= 9 && x >= 6) {
          if (r > 140 && g < 40 && b < 40) red++;
          if (r < 60 && g < 50 && b < 50) dark++;
        }
      }
    }
    if (bronze < 20) return false;
    if (side == 24) return red >= 4 && dark >= 15;
    // Thin red strokes disappear in the downsampled corner on a 12-wide grid.
    var strokes = 0;
    for (var y = 36; y < 53; y++) {
      for (var x = 25; x < 54; x++) {
        final k = _offset(
          QuadLayout.left(col) + x / 2,
          QuadLayout.top(row) + y / 2,
        );
        if (frame.bgra[k + 2] > 155 &&
            frame.bgra[k + 1] < 35 &&
            frame.bgra[k] < 35) {
          strokes++;
        }
      }
    }
    // At full size antialiasing can leave only a few solid red pixels.
    // Require a substantial bronze rim and a dark background as well.
    if (layout.tab == StashTab.inventory &&
        bronze >= 30 &&
        dark >= 10 &&
        strokes >= 8) {
      return true;
    }
    return strokes >= 16 && dark >= 5;
  }

  int? uncutLevel(int col, int row) {
    final patch = Uint8List(56 * 20);
    for (var y = 0; y < 20; y++) {
      for (var x = 0; x < 56; x++) {
        final sx = (18 + layout.dx + col * 56 + x + .5) * s - .5;
        final sy = (135 + layout.dy + row * 56 + 33 + y + .5) * s - .5;
        final r = frame.channel(sx, sy, 0),
            g = frame.channel(sx, sy, 1),
            b = frame.channel(sx, sy, 2);
        final light = math.min(r, math.min(g, b));
        if (math.max(r, math.max(g, b)) - light < 55) {
          patch[y * 56 + x] = ((light - 70) * 2).clamp(0, 255);
        }
      }
    }
    return gemLevel(patch);
  }

  int tier(int col, int row) {
    var bars = 0, previous = false;
    if (side == 12) {
      // The tier is in the lower right on full-size currency icons.
      for (var x = 24; x < 55; x++) {
        var lit = 0;
        for (var y = 38; y < 49; y++) {
          final k = _offset(
            QuadLayout.left(col) + x / 2 - .25,
            QuadLayout.top(row) + y / 2 - .25,
          );
          if (frame.bgra[k] > 130 &&
              frame.bgra[k + 1] > 130 &&
              frame.bgra[k + 2] > 130) {
            lit++;
          }
        }
        if (lit >= 8 && !previous) bars++;
        previous = lit >= 8;
      }
      return bars == 3 || bars == 2 ? bars : 1;
    }
    for (var i = 10; i < 26; i++) {
      var n = 0;
      for (var j = 14; j <= 19; j++) {
        if (_light(QuadLayout.left(col) + i, QuadLayout.top(row) + j) > 140) {
          n++;
        }
      }
      if (n >= 5 && !previous) bars++;
      previous = n >= 5;
    }
    return bars == 3
        ? 3
        : bars == 2
        ? 2
        : 1;
  }

  int? quantity(
    int col,
    int row,
    int tier, {
    double gain = 1,
    bool wideStack = false,
  }) {
    if (side == 12) {
      final inventory = layout.tab == StashTab.inventory;
      int? read(double step) {
        final patch = frame.patch(
          18 + layout.dx + col * 56 + 28,
          135 + layout.dy + row * 56 + 28,
          step: step,
          factor: s,
          gain: gain,
        );
        if ((layout.tab == StashTab.regular || inventory) &&
            frame.height < 1000) {
          // Check the outline before accepting a bright facet as another digit.
          return stackSize(
                patch,
                lowResolution: true,
                fragments: true,
                wideStart: inventory,
              ) ??
              stackSize(patch, wideStart: inventory);
        }
        return stackSize(
          patch,
          lowResolution: frame.height < 1000,
          wideStart: inventory,
        );
      }

      final count = read(inventory ? 1.01 : 1);
      if (inventory && count == null && frame.height < 1000) {
        final retry = read(.98);
        return retry != null && retry == read(.97) ? retry : null;
      }
      // The left stroke of a 6 can match the narrow 1 template at a
      // fractional scale. Require both adjacent samples to see the loop.
      if (inventory && count == 1 && read(.99) == 6 && read(.98) == 6) {
        return 6;
      }
      return count;
    }
    final votes = <int, int>{};
    for (final (dx, step) in [
      (7, .75),
      (6, .75),
      (6, .8),
      if (wideStack) ...[(6, .78), (7, .72), (8, .75)],
    ]) {
      final patch = frame.patch(
        QuadLayout.left(col) + layout.dx + dx + 22 * step,
        QuadLayout.top(row) + layout.dy + 5.5 + 22 * step,
        step: step,
        factor: s,
      );
      final n = stackSize(patch, quad: true, tier: tier, wideStack: wideStack);
      if (n != null && (!wideStack || (n >= 100 && n <= 1000))) {
        votes[n] = (votes[n] ?? 0) + 1;
      }
    }
    if (frame.height < 950 && (votes.length > 1 || tier > 1)) return null;
    if (wideStack) return wideStackConsensus(votes);
    return votes.entries.where((e) => e.value >= 2).firstOrNull?.key;
  }
}

// Wide readings can lose the last zero. Never accept 100 from a split
// vote with 1000, or a stack with two independently supported counts.
int? wideStackConsensus(Map<int, int> votes) {
  if (votes.containsKey(1000)) {
    if (votes.keys.any((n) => n != 100 && n != 1000 && votes[n]! >= 2)) {
      return null;
    }
    return votes[1000]! >= 2 ? 1000 : null;
  }
  final supported = votes.entries.where((e) => e.value >= 2).singleOrNull;
  return supported != null && supported.value >= 3 ? supported.key : null;
}
