import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../market/ninja.dart';
import 'live_offers.dart';
import 'quad.dart';

// A separate click-through layer sits outside the captured cells so the
// next scan never reads our own prices, including with desktop capture.
class OfferOverlay {
  static const _channel = MethodChannel('exile_check/offers');
  static Future<void> clear() => _channel.invokeMethod<void>('clear');
  static Future<bool> visible() async =>
      await _channel.invokeMethod<bool>('visible') == true;

  static Future<void> paint(
    OfferPrices page,
    bool Function() current,
    bool en,
  ) async {
    final view = page.viewport;
    final scale = QuadLayout.scale(view.height);
    final left = view.width ~/ 2 + (25 * scale).round();
    final top = (180 * scale).round();
    const width = 284.0, line = 32.0;
    const limit = 23;
    final rows = page.rows.take(limit).toList();
    final more = page.rows.length - rows.length;
    final footer = [
      if (more > 0) '+$more',
      if (page.pending > 0)
        en ? 'Review · ${page.pending}' : 'Уточнить · ${page.pending}',
      if (page.stale) en ? 'Cached' : 'Из кэша',
    ].join('   ·   ');
    final height = 38 + line * rows.length + (footer.isEmpty ? 0 : 28);
    final icons = <String, ui.Image>{};
    try {
      await Future.wait(
        {page.currency, for (final row in rows) row.id}.map((id) async {
          final asset = page.assets.byId(id);
          if (asset == null) return;
          final bytes = await rootBundle.load(asset.asset);
          final codec = await ui.instantiateImageCodec(
            Uint8List.sublistView(bytes),
            targetHeight: (26 * scale).ceil(),
          );
          try {
            icons[id] = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
        }),
      );
      if (!current()) return;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(scale);
      const gold = Color(0xffebcc90),
          muted = Color(0xffabb6c5),
          white = Color(0xfff0f3f6);
      void text(
        String label,
        double x,
        double y,
        double maxWidth,
        Color color, {
        bool right = false,
        bool bold = false,
      }) {
        final painter = TextPainter(
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
          text: TextSpan(
            text: label,
            style: TextStyle(
              fontFamily: 'Segoe UI',
              fontSize: 14.5,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
              color: color,
            ),
          ),
        )..layout(maxWidth: maxWidth);
        painter.paint(
          canvas,
          Offset(right ? x - painter.width : x, y - painter.height / 2),
        );
        painter.dispose();
      }

      void icon(String id, double x, double y, double size) {
        final image = icons[id];
        if (image == null) return;
        final w = image.width.toDouble(), h = image.height.toDouble();
        final fit = size / math.max(w, h);
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, w, h),
          Rect.fromCenter(
            center: Offset(x, y),
            width: w * fit,
            height: h * fit,
          ),
          Paint()..filterQuality = FilterQuality.medium,
        );
      }

      final bounds = RRect.fromRectAndRadius(
        Rect.fromLTWH(.5, .5, width - 1, height - 1),
        const Radius.circular(5),
      );
      canvas.drawRRect(bounds, Paint()..color = const Color(0xf414171d));
      canvas.drawRRect(
        bounds,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0xff535965),
      );
      text(en ? page.tab.en : page.tab.ru, 10, 19, 166, white, bold: true);
      text('poe.ninja', width - 40, 19, 80, muted, right: true);
      icon(page.currency, width - 20, 19, 22);
      for (final (i, row) in rows.indexed) {
        final y = 38 + line * i;
        canvas.drawLine(
          Offset(1, y),
          Offset(width - 1, y),
          Paint()..color = const Color(0xff2b313a),
        );
        final item = page.assets.byId(row.id)!;
        final center = y + line / 2;
        icon(row.id, 19, center, 26);
        final name = en ? item.en : item.ru;
        text(
          row.quantity == 1 ? name : '${row.quantity}× $name',
          37,
          center,
          155,
          white,
        );
        text(
          row.value == null ? '—' : amount(row.value!),
          width - 10,
          center,
          80,
          row.value == null
              ? muted
              : i == 0
              ? gold
              : const Color(0xff94dcca),
          right: true,
          bold: true,
        );
      }
      if (footer.isNotEmpty) text(footer, 10, height - 15, width - 20, gold);
      final picture = recorder.endRecording();
      final image = await picture.toImage(
        (width * scale).ceil(),
        (height * scale).ceil(),
      );
      picture.dispose();
      final w = image.width, h = image.height;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (!current() || data == null) return;
      final pixels = Uint8List.sublistView(data);
      for (var i = 0; i < pixels.length; i += 4) {
        final r = pixels[i];
        pixels[i] = pixels[i + 2];
        pixels[i + 2] = r;
      }
      final shown = await _channel.invokeMethod<bool>('paint', [
        view.window,
        left,
        top,
        w,
        h,
        pixels,
        view.width,
        view.height,
      ]);
      if (shown != true && current()) {
        throw StateError('Offer overlay unavailable');
      }
    } finally {
      for (final icon in icons.values) {
        icon.dispose();
      }
    }
  }
}
