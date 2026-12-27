import 'dart:math' as math;
import 'dart:typed_data' show Uint32List;
import 'package:flutter/services.dart';
import '../services/diagnostics.dart';
import 'quad.dart';
import 'offer_marks.dart';
import 'reader.dart';
import 'scanner.dart';

Rect slotBounds(StashSlot slot, {required StashTab tab}) {
  if (tab.grid) {
    final pitch = 672 / tab.cells;
    return Rect.fromLTWH(
      18 + pitch * (slot.slot % tab.cells),
      135 + pitch * (slot.slot ~/ tab.cells),
      (pitch * slot.width).toDouble(),
      (pitch * slot.height).toDouble(),
    );
  }
  final (x, y, _) = tab.sockets[slot.slot];
  final (w, h) = tab.dimensions(slot.slot);
  return Rect.fromCenter(
    center: Offset(x.toDouble(), y.toDouble()),
    width: w.toDouble(),
    height: h.toDouble(),
  );
}

// Windows layered windows consume premultiplied BGRA, independent of Flutter's
// window DPI. Draw synchronously so a late frame cannot undo a mouse exit.
class StashHighlight {
  static const _channel = MethodChannel('exile_check/stash');
  static const _marks = MethodChannel('exile_check/offer_marks');

  static OfferMarks? activeMarks;

  static Future<void> clearOffers() {
    activeMarks = null;
    return _marks.invokeMethod<void>('clear');
  }

  static Future<void> show(
    StashViewport? view,
    List<StashSlot> areas, {
    required StashTab tab,
    QuadLayout? layout,
    int folderOffset = 0,
    bool offers = false,
  }) async {
    final channel = offers ? _marks : _channel;
    try {
      if (areas.isEmpty || view == null) {
        if (offers) activeMarks = null;
        await channel.invokeMethod<void>('clear');
        return;
      }
      final scale = tab.grid
          ? QuadLayout.scale(view.height)
          : view.height / 1152;
      final boxes = areas.map((slot) {
        final bounds = slotBounds(slot, tab: tab).translate(
          layout?.dx.toDouble() ?? 0,
          layout?.dy.toDouble() ?? folderOffset.toDouble(),
        );
        return Rect.fromLTRB(
          (bounds.left * scale).roundToDouble(),
          (bounds.top * scale).roundToDouble(),
          (bounds.right * scale).roundToDouble(),
          (bounds.bottom * scale).roundToDouble(),
        );
      }).toList();
      final region = boxes.reduce((a, b) => a.expandToInclude(b));
      final left = region.left.toInt(), top = region.top.toInt();
      final stride = region.width.toInt(), rows = region.height.toInt();
      final pixels = Uint32List(stride * rows);
      final marks = offers ? OfferMarks(view.window, view.height, boxes) : null;
      final stroke = math.max(2, (2 * scale).round());
      for (final box in boxes) {
        final width = box.width.toInt(), height = box.height.toInt();
        final start =
            (box.top.toInt() - top) * stride + box.left.toInt() - left;
        if (marks != null) {
          marks.visit(
            box,
            (x, y, color) => pixels[start + y * stride + x] = color,
          );
          continue;
        }
        final corner = math.min(
          math.min(width, height) ~/ 3,
          (11 * scale).round(),
        );

        for (var y = 0; y < height; y++) {
          final dy = math.min(y, height - 1 - y);
          for (var x = 0; x < width; x++) {
            final dx = math.min(x, width - 1 - x);
            final distance = math.min(dx, dy);
            final accent = math.max(dx, dy) < corner;
            pixels[start + y * stride + x] = distance < stroke
                ? (accent ? 0xfffff8ca : 0xffffbf49)
                : accent && distance < stroke * 2
                ? 0xffffbf49
                : distance == stroke
                ? 0xcc241707
                : 0x302f2108;
          }
        }
      }
      if (offers) activeMarks = marks;
      await channel.invokeMethod<bool>('paint', [
        view.window,
        left,
        top,
        stride,
        rows,
        pixels.buffer.asUint8List(),
        view.width,
        view.height,
      ]);
    } on PlatformException catch (e, st) {
      diagnostics.error('stash-highlight', e, st);
    } on MissingPluginException {
      // The review diagram also works with runners predating this channel.
    }
  }
}
