import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../catalog/trade_assets.dart';
import '../services/artwork_bundle.dart';
import '../market/ninja.dart' show overlayAmount;
import 'rewards.dart';
import 'scanner.dart';

class PriceOverlay {
  PriceOverlay(this.assets);
  final TradeAssets assets;
  static const _channel = MethodChannel('exile_check/expedition');
  static const _units = {'divine': 'Div', 'chaos': 'Chaos', 'exalted': 'Ex'};
  final _icons = <String, ByteData>{};

  // Keep the three small WebPs across frames. Cache only successful reads so
  // a temporarily unavailable asset can recover on the next page.
  Future<ui.Image?> _icon(String currency, int height) async {
    final asset = assets.byId(currency);
    if (asset == null) return null;
    try {
      final data = _icons[currency] ?? await artworkBundle.load(asset.asset);
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(data),
        targetWidth: height,
      );
      try {
        final image = (await codec.getNextFrame()).image;
        _icons[currency] = data;
        return image;
      } finally {
        codec.dispose();
      }
    } on FlutterError {
      // PlatformAssetBundle throws FlutterError for a missing asset.
      return null;
    } on Exception {
      // A damaged icon must not hide a valid price.
      return null;
    }
  }

  Future<void> clear() => _channel.invokeMethod<void>('clear');

  Future<void> paint(
    ScanPage page,
    List<PriceTag> tags,
    String currency,
    bool Function() current,
  ) async {
    final scale = (page.height / 1080).clamp(.85, 2.5);
    final width = (116 * scale).ceil();
    final height = (34 * scale).ceil();
    final top = tags.first.y - height ~/ 2;
    final bottom = tags.last.y + height - height ~/ 2;
    final max = tags.map((tag) => tag.total).reduce((a, b) => a > b ? a : b);
    final icon = await _icon(currency, height);
    if (!current()) {
      icon?.dispose();
      return;
    }
    final unit = icon == null ? ' ${_units[currency] ?? currency}' : '';
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final tag in tags) {
      final winner = tags.length > 1 && tag.total == max && !tag.stale;
      final center = (tag.y - top).toDouble();
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(1, center - height / 2 + 1, width - 2, height - 2),
        Radius.circular(4 * scale),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = winner ? const Color(0xfa392d1e) : const Color(0xf214171d),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = scale
          ..color = winner ? const Color(0xffe6be78) : const Color(0xff59616d),
      );
      final size = icon == null ? 0.0 : height * .78;
      if (icon != null) {
        canvas.drawImageRect(
          icon,
          Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
          Rect.fromLTWH(6 * scale, center - size / 2, size, size),
          Paint()..filterQuality = FilterQuality.medium,
        );
      }
      final text = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: '${tag.stale ? '~' : ''}${overlayAmount(tag.total)}$unit',
          style: TextStyle(
            fontFamily: 'Segoe UI',
            fontSize: 17 * scale,
            fontWeight: FontWeight.w600,
            color: winner ? const Color(0xffffd68c) : const Color(0xfff0f3f6),
          ),
        ),
      )..layout();
      canvas.save();
      canvas.translate(width - 9 * scale, center);
      final fit = ((width - size - 20 * scale) / text.width).clamp(.5, 1.0);
      canvas.scale(fit);
      text.paint(canvas, Offset(-text.width, -text.height / 2));
      canvas.restore();
      text.dispose();
    }
    final picture = recorder.endRecording();
    icon?.dispose();
    final image = await picture.toImage(width, bottom - top);
    picture.dispose();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (!current() || bytes == null) return;
    final pixels = bytes.buffer.asUint8List(
      bytes.offsetInBytes,
      bytes.lengthInBytes,
    );
    // Windows layered bitmaps use premultiplied BGRA.
    for (int i = 0; i < pixels.length; i += 4) {
      final r = pixels[i];
      pixels[i] = pixels[i + 2];
      pixels[i + 2] = r;
    }
    final shown = await _channel.invokeMethod<bool>('paint', [
      page.window,
      page.edge + (page.height * .055).round(),
      top,
      width,
      bottom - top,
      pixels,
    ]);
    if (shown != true && current()) {
      throw StateError('Price overlay unavailable');
    }
  }
}
