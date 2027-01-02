import 'dart:typed_data';
import 'vision.dart';

// The atlas is a tilted plane. In the 720-line sampling space, the optical
// centre is 360 - 61 rows below the crop's top. The perspective coefficient
// is fitted to ground landmarks across horizontal and vertical game pans.
class AtlasProjection {
  AtlasProjection(this.width, this.height);

  final int width, height;
  static const perspective = .00056;
  double get k => height == 536 ? perspective : 0;
  double get cx => width * .5;
  double get cy => 299;
  int get dy => (cy / (1 - cy * k)).ceil();
  int get flatWidth => (cx / (1 - cy * k)).ceil() * 2;
  int get flatHeight =>
      ((dy + (height - cy) / (1 + (height - cy) * k)).ceil() + 1) & ~1;

  Pixel project(Pixel p) {
    final scale = 1 / (1 + (p.y - cy) * k);
    return Pixel(
      (flatWidth / 2 + (p.x - cx) * scale).round(),
      (dy + (p.y - cy) * scale).round(),
    );
  }

  // Inverse mapping avoids gaps. Leave the area beyond the trapezoid
  // transparent so it contributes neither peaks nor correlation samples.
  AtlasShot flatten(AtlasShot a) {
    if (k == 0) return a;
    final w = flatWidth, h = flatHeight, sy = cy;
    final bytes = Uint8List(w * h * 4);
    final b = a.rgba;
    for (var j = 0; j < h; j++) {
      final v = j - dy;
      final scale = 1 / (1 - v * k);
      final y = sy + v * scale;
      if (y < 0 || y >= a.height - 1) continue;
      final iy = y.floor();
      for (var i = 0; i < w; i++) {
        final x = cx + (i - w ~/ 2) * scale;
        if (x < 0 || x >= a.width - 1) continue;
        final ix = x.floor();
        final p = (iy * a.width + ix) * 4;
        final target = (j * w + i) * 4;
        for (var c = 0; c < 4; c++) {
          final l = p + c, m = l + a.width * 4;
          final f = b[l] + (b[l + 4] - b[l]) * (x - ix),
              g = b[m] + (b[m + 4] - b[m]) * (x - ix);
          bytes[target + c] = (f + (g - f) * (y - iy)).round();
        }
      }
    }
    return AtlasShot(w, h, bytes);
  }
}
