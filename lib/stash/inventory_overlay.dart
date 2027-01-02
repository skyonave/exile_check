import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../market/ninja.dart';
import '../services/artwork_bundle.dart';
import 'live_offers.dart';
import 'quad.dart';

({num? total, int priced}) inventorySummary(Iterable<PricedOffer> rows) {
  num? total;
  var priced = 0;
  for (final row in rows) {
    final value = row.value;
    if (value == null) continue;
    total = (total ?? 0) + value;
    priced++;
  }
  return (total: total, priced: priced);
}

String inventoryCountLabel(OfferPrices page, int priced, bool en) {
  final missing = page.pending + page.rows.length - priced;
  return [
    en ? 'Priced $priced' : 'Оценено $priced',
    if (missing > 0) en ? 'Unpriced $missing' : 'Без цены $missing',
    if (page.stale) en ? 'cached' : 'кэш',
  ].join(' · ');
}

// One click-through line between the game's gold counter and mana globe.
class InventoryOverlay {
  static const _channel = MethodChannel('exile_check/inventory');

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
    final summary = inventorySummary(page.rows);
    final total = summary.total;
    final asset = page.assets.byId(page.currency);
    ui.Image? icon;
    if (asset != null && total != null) {
      final bytes = await artworkBundle.load(asset.asset);
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(bytes),
        targetHeight: (21 * scale).ceil(),
      );
      try {
        icon = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }
    const gold = Color(0xffefd08b);
    TextPainter text(String label, double size, Color color) => TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontFamily: 'Segoe UI',
          fontSize: size,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final amountText = text(
      total == null ? '—' : '≈ ${overlayAmount(total)} ${unit(page.currency)}',
      16,
      gold,
    );
    final countText = text(
      inventoryCountLabel(page, summary.priced, en),
      14,
      const Color(0xffc7c1af),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    const height = 27.0;
    final start = icon == null ? 10.0 : 32.0;
    final divider = start + amountText.width + 12;
    final width = divider + countText.width + 22;
    final factor = width > 320 ? 320 / width : 1.0;
    canvas.scale(factor, 1);
    final bounds = Rect.fromLTWH(0, 0, width, height);
    canvas.drawRect(bounds, Paint()..color = const Color(0xef090908));
    canvas.drawRect(
      bounds.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xff554a30),
    );
    if (icon != null) {
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
        const Rect.fromLTWH(6, 3, 21, 21),
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    amountText.paint(canvas, Offset(start, (height - amountText.height) / 2));
    canvas.drawLine(
      Offset(divider, 6),
      Offset(divider, 21),
      Paint()..color = const Color(0xff594d32),
    );
    countText.paint(
      canvas,
      Offset(divider + 11, (height - countText.height) / 2),
    );
    amountText.dispose();
    countText.dispose();
    final picture = recorder.endRecording();
    final w = (width * factor * scale).ceil(), h = (height * scale).ceil();
    final ui.Image image;
    try {
      image = await picture.toImage(w, h);
    } finally {
      picture.dispose();
      icon?.dispose();
    }
    final ByteData? data;
    try {
      data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    } finally {
      image.dispose();
    }
    if (!current() || data == null) return;
    final pixels = Uint8List.sublistView(data);
    for (var i = 0; i < pixels.length; i += 4) {
      final r = pixels[i];
      pixels[i] = pixels[i + 2];
      pixels[i + 2] = r;
    }
    final shown = await _channel.invokeMethod<bool>('paint', [
      view.window,
      view.width - (572 * scale).round(),
      (927 * scale).round(),
      w,
      h,
      pixels,
      view.width,
      view.height,
    ]);
    if (shown != true && current()) {
      throw StateError('Inventory overlay unavailable');
    }
  }
}
