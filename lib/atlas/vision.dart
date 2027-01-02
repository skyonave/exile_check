import 'dart:math' as math;
import 'dart:typed_data';

import '../stash/reader.dart';

typedef Pixel = math.Point<int>;

// The world title, active endgame tab and the red crossed swords must
// agree. Coordinates are relative to the centre or the left edge.
bool isAtlas(StashFrame frame) {
  if (!frame.valid || frame.width < frame.height) return false;
  final s = frame.height / 1440;
  final p = frame.bgra;
  int at(int x, int y) => 4 * ((y * s).floor() * frame.width + (x * s).floor());
  final mid = frame.width ~/ 2;
  int center(int x, int y) => at(x, y) + 4 * mid;
  var gold = 0, selected = 0, inactive = 0, swords = 0;
  for (final sign in [-1, 1]) {
    for (var x = 70; x <= 138; x += 4) {
      for (final y in [32, 40, 48]) {
        final k = center(x * sign, y);
        if (p[k + 2] > 140 && p[k + 1] > 108 && p[k + 2] > p[k] + 45) gold++;
      }
    }
  }
  for (var x = 270; x < 380; x += 4) {
    final k = center(x, 82);
    if (p[k + 2] >= 46 && p[k + 2] > p[k] + 7) selected++;
  }
  for (var x = -380; x < 220; x += 6) {
    final k = center(x, 108);
    if (p[k + 2] >= 8 && p[k + 2] < 36 && p[k + 1] < 32 && p[k] < 30) {
      inactive++;
    }
  }
  for (var y = 192; y < 238; y += 3) {
    for (var x = 12; x < 61; x += 3) {
      final k = at(x, y);
      if (p[k + 2] > 42 && p[k + 2] > 1.6 * p[k + 1] && p[k + 2] > 1.6 * p[k]) {
        swords++;
      }
    }
  }
  return gold >= 70 && selected >= 14 && inactive >= 60 && swords >= 36;
}

// Fixed sampling pitch for a given game zoom. Only the central map is
// retained. The HUD, currency strip and sidebars never become landmarks.
class AtlasShot {
  AtlasShot(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;

  static AtlasShot? read(StashFrame frame) {
    if (!isAtlas(frame)) return null;
    final s = frame.height / 720;
    final w = ((frame.width / s).floor() - 136) & ~1;
    const h = 536;
    final bytes = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      final sy = (y + 61.5) * s - .5;
      for (var x = 0; x < w; x++) {
        if (y >= 470 && (x < 110 || x >= w - 110)) continue;
        final sx = (x + 68.5) * s - .5;
        final k = (y * w + x) * 4;
        for (var c = 0; c < 3; c++) {
          bytes[k + c] = frame.channel(sx, sy, c);
        }
        bytes[k + 3] = 255;
      }
    }
    return AtlasShot(w, h, bytes);
  }

  // Red enamel on both sides, a gold stem and two bright lateral petals.
  // Check their arrangement to reject red circles, beams and orange nodes.
  late final _lilies = _findLilies();
  List<Pixel> lilies() => _lilies;
  List<Pixel> _findLilies() {
    final hits = <({Pixel point, double score})>[];
    for (var y = 7; y < height - 7; y++) {
      for (var x = 7; x < width - 7; x++) {
        final k = 4 * (y * width + x);
        if (rgba[k] < 110 || rgba[k + 1] < 65 || rgba[k + 1] > rgba[k]) {
          continue;
        }
        bool red(int i) =>
            rgba[i] > 49 && rgba[i + 1] < 56 && rgba[i] > rgba[i + 1] * 2;
        if (!red(k - width * 8 - 16) &&
            !red(k - width * 8 - 12) &&
            !red(k - width * 8 + 16)) {
          continue;
        }
        var gold = 0, ruby = 0, brightness = 0, dark = 0;
        for (final (dx, dy) in _petals) {
          final i = k + 4 * (dy * width + dx);
          if (rgba[i] > 127 && rgba[i + 1] > 78 && rgba[i] > rgba[i + 2] + 24) {
            gold++;
          }
          brightness += rgba[i + 1];
        }
        if (gold < _petals.length * .62) continue;
        for (final (dx, dy) in _sides) {
          final i = k + 4 * (dy * width + dx);
          if (red(i)) ruby++;
          dark += rgba[i + 1];
        }
        final contrast = brightness / _petals.length - dark / _sides.length;
        if (ruby < _sides.length * .55 || contrast < 65) continue;
        hits.add((point: Pixel(x, y + 2), score: contrast + gold + ruby));
      }
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    final result = <Pixel>[];
    for (final hit in hits) {
      if (result.every((p) => p.squaredDistanceTo(hit.point) > 100)) {
        result.add(hit.point);
      }
    }
    return result;
  }

  static final _petals = [
    for (var y = -3; y <= 5; y++)
      for (var x = 0; x <= 1; x++) (x, y),
    for (var x = -4; x <= 4; x++)
      if (x < 0 || x > 1)
        for (final y in [0, 1]) (x, y),
  ];
  static final _sides = [
    for (final sign in [-1, 1])
      for (final dx in [3, 4])
        for (final y in [-3, -2, -1, 3, 4]) (sign * dx, y),
  ];
}
