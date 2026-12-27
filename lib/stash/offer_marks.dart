import 'dart:math' as math;
import 'dart:ui' show Rect;
import 'reader.dart';

// The desktop fallback can capture our own marks. Keep the artwork visible
// under the border, with an opaque marker at each exact corner so that a
// clean game capture is never unblended.
class OfferMarks {
  const OfferMarks(this.window, this.height, this.boxes);
  final int window, height;
  final List<Rect> boxes;
  static const cornerColor = 0xfffff8ca;

  void visit(Rect box, void Function(int x, int y, int argb) write) {
    final scale = height / 1151;
    final stroke = math.max(2, (2 * scale).round());
    final w = box.width.toInt(), h = box.height.toInt();
    final corner = math.min(math.min(w, h) ~/ 3, (11 * scale).round());
    for (var y = 0; y < h; y++) {
      final dy = math.min(y, h - 1 - y);
      for (var x = 0; x < w; x++) {
        final dx = math.min(x, w - 1 - x);
        if (dx >= stroke * 2 && dy >= stroke * 2) {
          x = w - stroke * 2 - 1;
          continue;
        }
        final distance = math.min(dx, dy);
        final accent = math.max(dx, dy) < corner;
        // Premultiplied BGRA, alpha 192 everywhere except the four markers.
        if (distance < stroke || (accent && distance < stroke * 2)) {
          write(
            x,
            y,
            dx == 0 && dy == 0
                ? cornerColor
                : accent && distance < stroke
                ? 0xc0c0ba98
                : 0xc0c09037,
          );
        }
      }
    }
  }

  void removeFrom(StashFrame frame, int game) {
    if (game != window || frame.height != height) return;
    final p = frame.bgra;
    for (final box in boxes) {
      final left = box.left.toInt(), top = box.top.toInt();
      final right = box.right.toInt() - 1, bottom = box.bottom.toInt() - 1;
      if (left < 0 || top < 0 || right >= frame.width || bottom >= height) {
        continue;
      }
      int offset(int x, int y) => 4 * (y * frame.width + x);
      bool marker(int x, int y) {
        final k = offset(x, y);
        return p[k] == 0xca && p[k + 1] == 0xf8 && p[k + 2] == 0xff;
      }

      if (!marker(left, top) ||
          !marker(right, top) ||
          !marker(left, bottom) ||
          !marker(right, bottom)) {
        continue;
      }
      visit(box, (x, y, color) {
        final k = offset(left + x, top + y);
        for (var c = 0; c < 3; c++) {
          final component = (color >> (8 * c)) & 255;
          p[k + c] = ((p[k + c] - component) * 255 ~/ 63).clamp(0, 255);
        }
      });
    }
  }
}
