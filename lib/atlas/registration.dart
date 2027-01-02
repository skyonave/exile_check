import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'vision.dart';

// A sparse set of local peaks votes for the pan offset. Then check the
// actual surrounding terrain: repeated node symbols alone are insufficient.
class AtlasReference {
  AtlasReference(this.origin, AtlasShot shot)
    : width = shot.width,
      peaks = <Pixel>[],
      height = shot.height,
      index = null,
      luma = Uint8List(shot.width * shot.height ~/ 4) {
    for (var y = 0; y < height; y += 2) {
      for (var x = 0; x < width; x += 2) {
        final k = (y * width + x) * 4;
        final row = width * 4;
        int light(int i) =>
            shot.rgba[i] + 2 * shot.rgba[i + 1] + shot.rgba[i + 2];
        // Reserve zero for the transparent HUD mask. Black terrain is
        // informative, particularly around the edges of revealed islands.
        if (shot.rgba[k + 3] != 0) {
          luma[(y ~/ 2) * (width ~/ 2) + x ~/ 2] = math.max(
            1,
            (light(k) + light(k + 4) + light(k + row) + light(k + row + 4)) ~/
                16,
          );
        }
      }
    }
    for (var y = 4; y < height ~/ 2 - 4; y += 20) {
      for (var x = 4; x < width ~/ 2 - 4; x += 20) {
        var best = 40, px = 0, py = 0;
        for (var j = y; j < math.min(y + 20, height ~/ 2 - 4); j++) {
          for (var i = x; i < math.min(x + 20, width ~/ 2 - 4); i++) {
            final index = j * (width ~/ 2) + i;
            final value = luma[index];
            if (value <= best) continue;
            final mean =
                (luma[index - 4] +
                    luma[index + 4] +
                    luma[index - 2 * width] +
                    luma[index + 2 * width]) ~/
                4;
            if (value - mean > best) {
              best = value - mean;
              px = i;
              py = j;
            }
          }
        }
        if (best > 40) peaks.add(Pixel(px * 2, py * 2));
      }
    }
  }
  // A small signature stays resident. Only candidate tiles need the full
  // brightness plane and landmark coordinates, read on the worker.
  AtlasReference.indexed(
    this.origin,
    this.width,
    this.height,
    this.index,
    this.signature,
  ) : peaks = const [],
      luma = Uint8List(0);
  AtlasReference._expanded(AtlasReference r, this.peaks, this.luma)
    : origin = r.origin,
      width = r.width,
      height = r.height,
      index = null,
      signature = r.signature;
  AtlasReference.at(AtlasReference source, this.origin)
    : width = source.width,
      height = source.height,
      index = source.index,
      signature = source.signature,
      luma = source.luma,
      peaks = source.peaks;
  final int width, height;
  final Pixel origin;
  final Uint8List luma;
  final List<Pixel> peaks;
  final File? index;
  Uint16List? signature;

  Uint16List fingerprint() {
    if (signature != null) return signature!;
    final stride = width ~/ 2;
    final codes = Uint16List(peaks.length);
    for (final (i, p) in peaks.indexed) {
      final x = p.x ~/ 2, y = p.y ~/ 2;
      if (x < 12 || x + 12 >= stride || y < 12 || y + 12 >= height ~/ 2) {
        continue;
      }
      int sample(int u, int v) {
        final k = (y + v) * stride + x + u;
        return luma[k] + luma[k + 1] + luma[k + stride] + luma[k + stride + 1];
      }

      var bits = 0;
      for (final r in [5, 10]) {
        for (final (a, b) in const [(1, 0), (1, 1), (0, 1), (-1, 1)]) {
          final left = sample(a * r, b * r), right = sample(-a * r, -b * r);
          bits =
              (bits << 2) |
              (left > right ? 2 : 0) |
              (left > sample(-b * r, a * r) ? 1 : 0);
        }
      }
      codes[i] = bits;
    }
    return signature = codes;
  }

  AtlasReference? expand() {
    final file = index;
    if (file == null) return this;
    try {
      final bytes = file.readAsBytesSync();
      final n = signature!.length;
      final end = bytes.length - width * height ~/ 4;
      final start = end - n * 4;
      if (start < 24 || start.isOdd) return null;
      final points = Uint16List.sublistView(bytes, start, end);
      final decoded = <Pixel>[];
      for (var i = 0; i < points.length; i += 2) {
        if (points[i] >= width || points[i + 1] >= height) return null;
        decoded.add(Pixel(points[i], points[i + 1]));
      }
      return AtlasReference._expanded(
        this,
        decoded,
        Uint8List.sublistView(bytes, end),
      );
    } on FileSystemException {
      return null;
    }
  }

  // A static view should not produce a new tile on each animation tick.
  bool sameView(AtlasReference other) {
    if (width != other.width || height != other.height) return false;
    var different = 0;
    for (var i = 0; i < luma.length; i += 67) {
      if ((luma[i] - other.luma[i]).abs() > 16) different++;
    }
    return different * 67 < luma.length * .07;
  }

  ({Pixel point, double quality})? locate(
    AtlasReference current, [
    AtlasShot? image,
  ]) {
    if (peaks.length < 8 || current.peaks.length < 8) return null;
    // Two staggered grids. A bounded dense histogram avoids allocating
    // a map entry per pair of peaks on every previous frame.
    final stride = (width + current.width + 12) ~/ 8;
    final votes = Uint16List(
      stride * ((height + current.height + 12) ~/ 8) * 2,
    );
    var best = 0, bin = 0;
    for (final a in peaks) {
      for (final b in current.peaks) {
        final dx = a.x - b.x + current.width, dy = a.y - b.y + current.height;
        for (final extra in const [0, 4]) {
          final k =
              (((dy + extra) ~/ 8) * stride + (dx + extra) ~/ 8) * 2 +
              extra ~/ 4;
          final score = ++votes[k];
          if (score > best) {
            best = score;
            bin = k;
          }
        }
      }
    }
    if (best < 6) return null;
    final dx = (bin ~/ 2 % stride) * 8 - current.width + 3 - (bin % 2) * 4;
    final dy = (bin ~/ 2 ~/ stride) * 8 - current.height + 3 - (bin % 2) * 4;
    final overlapW = math.min(width, dx + current.width) - math.max(0, dx);
    final overlapH = math.min(height, dy + current.height) - math.max(0, dy);
    if (overlapW * overlapH <
        .20 * math.min(width * height, current.width * current.height)) {
      return null;
    }
    // Refine to a single pixel. Compare luminance averaged on the same
    // 2x2 footprint at each end, even for an odd number of pixels of pan.
    double correlation(int x, int y, int step) {
      var a = 0, b = 0, aa = 0, bb = 0, ab = 0, n = 0;
      final right = math.min(width, x + current.width) - 2;
      final bottom = math.min(height, y + current.height) - 2;
      final row = current.width * 4;
      final bytes = image?.rgba ?? current.luma;
      int light(int k) => bytes[k] + 2 * bytes[k + 1] + bytes[k + 2];
      for (var j = (math.max(y, 0) + 1) & ~1; j < bottom; j += step) {
        for (var i = (math.max(x, 0) + 1) & ~1; i < right; i += step) {
          final k = (j - y) * row + (i - x) * 4;
          final p = luma[(j ~/ 2) * (width ~/ 2) + i ~/ 2];
          if (p == 0 || (image != null && bytes[k + 3] == 0)) continue;
          final q = image == null
              ? bytes[((j - y) ~/ 2) * (current.width ~/ 2) + (i - x) ~/ 2]
              : (light(k) +
                        light(k + 4) +
                        light(k + row) +
                        light(k + row + 4)) ~/
                    16;
          if (image == null && q == 0) continue;
          a += p;
          b += q;
          aa += p * p;
          bb += q * q;
          ab += p * q;
          n++;
        }
      }
      if (n < 100) return 0;
      final va = aa / n - a / n * a / n, vb = bb / n - b / n * b / n;
      if (va < 64 || vb < 64) return 0;
      return (ab / n - a / n * b / n) / math.sqrt(va * vb);
    }

    var score = 0.0;
    var move = const Pixel(0, 0);
    final pitch = image == null ? 2 : 1;
    for (var j = dy - 5; j <= dy + 5; j += pitch) {
      for (var i = dx - 5; i <= dx + 5; i += pitch) {
        final c = correlation(i, j, 20);
        if (c > score) {
          score = c;
          move = Pixel(i, j);
        }
      }
    }
    // Trees and raised symbols have parallax even after rectification.
    // Require a substantial cluster of landmarks for a softer terrain test.
    final supported = best >= 18;
    if (score < (supported ? .50 : .68)) return null;
    final coarse = move;
    score = 0;
    for (var j = coarse.y - 2; j <= coarse.y + 2; j += pitch) {
      for (var i = coarse.x - 2; i <= coarse.x + 2; i += pitch) {
        final c = correlation(i, j, 8);
        if (c > score) {
          score = c;
          move = Pixel(i, j);
        }
      }
    }
    if (score < (supported ? .55 : .74)) return null;
    return (point: origin + move, quality: score);
  }
}

// Rank distant views by shared local contrast patterns. Exact alignment
// and terrain checks are still required before accepting any candidate.
Iterable<AtlasReference> _shortlist(
  List<AtlasReference> refs,
  AtlasReference target,
) {
  if (refs.length <= 32) return refs.reversed;
  final present = Uint8List(65536);
  for (final h in target.fingerprint()) {
    if (h != 0) present[h] = 1;
  }
  final ranked = <({int score, AtlasReference ref})>[];
  for (final ref in refs.reversed) {
    var score = 0;
    for (final h in ref.fingerprint()) {
      score += present[h];
    }
    ranked.add((score: score, ref: ref));
  }
  ranked.sort((a, b) => b.score.compareTo(a.score));
  return {...refs.reversed.take(4), ...ranked.take(28).map((e) => e.ref)};
}

Pixel? registerAtlas(
  List<AtlasReference> previous,
  AtlasShot next, [
  AtlasReference? reference,
]) {
  if (previous.isEmpty) return const Pixel(0, 0);
  final current = reference ?? AtlasReference(const Pixel(0, 0), next);
  Pixel? point;
  double best = 0;
  for (final tile in _shortlist(previous, current)) {
    final match = tile.expand()?.locate(current, next);
    if (match == null) continue;
    if (match.quality > best) {
      best = match.quality;
      point = match.point;
    }
    if (best > .78) break;
  }
  return point;
}

// A pan between two immutable captures does not depend on which sections
// contain them. Reuse both hits and misses, but always shortlist and check
// agreement again as new captures may change which pairs are relevant.
class _PairCache {
  final Map<String, dynamic> _saved = {};
  final Map<String, dynamic> _used = {};
  final Map<AtlasReference, String> _names = {};
  String name(AtlasReference r) => _names.putIfAbsent(r, () {
    final path = r.index!.uri.pathSegments;
    return '${path[path.length - 2].startsWith('part-') ? path[path.length - 2] : 'root'}/${path.last}';
  });
  void read(File file) {
    try {
      if (file.lengthSync() > 8000000) return;
      final data = jsonDecode(file.readAsStringSync());
      if (data is Map<String, dynamic>) _saved.addAll(data);
    } on FileSystemException {
      return;
    } on FormatException {
      return;
    }
  }

  void write(File file) {
    if (_used.isEmpty) return;
    if (_used.length == _saved.length &&
        _used.keys.every((k) => identical(_used[k], _saved[k]))) {
      return;
    }
    try {
      final tmp = File('${file.path}.$pid.tmp');
      tmp.writeAsStringSync(jsonEncode(_used));
      tmp.renameSync(file.path);
    } on FileSystemException {
      return;
    }
  }

  Pixel? locate(AtlasReference a, AtlasReference target, AtlasReference b) {
    if (a.index == null || target.index == null) {
      return a.expand()?.locate(b)?.point;
    }
    final key = '${name(a)}|${name(target)}';
    final saved = _used[key] ?? _saved[key];
    if (saved == false ||
        saved is List &&
            saved.length == 2 &&
            saved[0] is int &&
            saved[1] is int &&
            (saved[0] as int).abs() <= a.width + b.width &&
            (saved[1] as int).abs() <= a.height + b.height) {
      if (_used.length < 40000) _used[key] = saved;
      return saved == false
          ? null
          : a.origin + Pixel(saved[0] as int, saved[1] as int);
    }
    final source = a.expand();
    if (source == null) return null;
    final point = source.locate(b)?.point;
    if (_used.length < 40000) {
      _used[key] = point == null
          ? false
          : [point.x - a.origin.x, point.y - a.origin.y];
    }
    return point;
  }
}

typedef AtlasJoin = ({int base, int part, Pixel shift});

// Keep one worker for the whole pass instead of copying the growing map
// across isolates for every pair of sections.
Future<List<AtlasJoin>> planAtlasJoins(
  List<List<AtlasReference>> groups,
  File file,
) => Isolate.run(() {
  final cache = _PairCache()..read(file);
  final joins = <AtlasJoin>[];
  for (var i = 0; i < groups.length - 1; i++) {
    final base = groups[i];
    for (var j = i + 1; j < groups.length;) {
      final part = groups[j];
      final shift = _sectionOffset(base, part, cache);
      if (shift == null) {
        j++;
        continue;
      }
      joins.add((base: i, part: j, shift: shift));
      base.addAll(part.map((r) => AtlasReference.at(r, r.origin + shift)));
      groups.removeAt(j);
      j = i + 1;
    }
  }
  cache.write(file);
  return joins;
});

// Reconnect saved sections only when two distinct frame pairs agree.
Pixel? _sectionOffset(
  List<AtlasReference> base,
  List<AtlasReference> part,
  _PairCache cache,
) {
  final votes = <Pixel>[];
  for (final ref in part.reversed) {
    final b = ref.expand();
    if (b == null) continue;
    for (final a in _shortlist(base, b)) {
      final point = cache.locate(a, ref, b);
      if (point == null) continue;
      final delta = point - b.origin;
      for (final v in votes) {
        if (v.squaredDistanceTo(delta) <= 36) {
          return Pixel(
            ((v.x + delta.x) / 2).round(),
            ((v.y + delta.y) / 2).round(),
          );
        }
      }
      votes.add(delta);
    }
  }
  return null;
}

List<Pixel> distinctLilies(Iterable<Pixel> points) {
  final result = <Pixel>[];
  for (final p in points) {
    if (result.every((other) => p.squaredDistanceTo(other) > 144)) {
      result.add(p);
    }
  }
  return result;
}
