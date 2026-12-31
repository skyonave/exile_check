import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../market/ninja.dart';
import '../services/artwork_bundle.dart';
import 'highlight.dart';
import 'live_offers.dart';
import 'quad.dart';
import 'reader.dart';

String offerPrice(StashTab tab, num? value) {
  if (value == null) return '—';
  return tab == StashTab.favours ? overlayAmount(value) : amount(value);
}

// Only the currency strip and report button receive clicks.
class OfferOverlay {
  static const _channel = MethodChannel('exile_check/offers');
  static const _units = {'divine': 'Div', 'chaos': 'Chaos', 'exalted': 'Ex'};

  static void onCurrency(
    ValueChanged<String>? change, {
    ValueChanged<int>? onReport,
  }) {
    _channel.setMethodCallHandler(
      change == null
          ? null
          : (call) async {
              final index = call.arguments;
              if (call.method == 'report' && index is int) {
                onReport?.call(index);
                return;
              }
              if (call.method == 'currency' &&
                  index is int &&
                  index >= 0 &&
                  index < _units.length) {
                change(_units.keys.elementAt(index));
              }
            },
    );
  }

  static Future<void> clear() async {
    await Future.wait([
      _channel.invokeMethod<void>('clear'),
      StashHighlight.clearOffers(),
    ]);
  }

  static Future<bool> visible() async =>
      await _channel.invokeMethod<bool>('visible') == true;

  static Future<void> paint(
    OfferPrices page,
    bool Function() current,
    bool en, {
    int reportId = 0,
    String reportStatus = '',
  }) async {
    final view = page.viewport;
    final scale = QuadLayout.scale(view.height);
    final left = view.width ~/ 2 + (25 * scale).round();
    final top = (180 * scale).round();
    const width = 286.0, header = 44.0, footer = 32.0;
    const stripX = 108.0, stripY = 6.0, stripW = 171.0, stripH = 32.0;
    const gold = Color(0xffffd78e),
        muted = Color(0xffa4acb9),
        white = Color(0xffe6e9ef);
    final matched = page.rows.where((row) => row.valuable).length;
    final threshold = page.minimum <= 0
        ? (en ? 'Highlights off' : 'Подсветка выкл.')
        : '≥ ${amount(page.minimum)} ${_units[page.minimumCurrency]}';
    final rows = page.rows.take(23).toList();
    final icons = <String, ui.Image>{};
    try {
      await Future.wait(
        {..._units.keys, for (final row in rows) row.id}.map((id) async {
          final asset = page.assets.byId(id);
          if (asset == null) return;
          final bytes = await artworkBundle.load(asset.asset);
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
      TextPainter layout(
        String label,
        double maxWidth, {
        Color color = white,
        double size = 14,
        bool bold = false,
        int lines = 1,
      }) => TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: lines,
        ellipsis: '…',
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: 'Segoe UI',
            fontSize: size,
            height: 1.16,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            color: color,
          ),
        ),
      )..layout(maxWidth: maxWidth);

      void text(
        String label,
        double x,
        double y,
        double maxWidth,
        Color color, {
        bool right = false,
        bool bold = false,
        double size = 14,
      }) {
        final painter = layout(
          label,
          maxWidth,
          color: color,
          bold: bold,
          size: size,
        );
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

      void fill(double x, double y, double w, double h, Color color) {
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = color);
      }

      final ritual = page.tab == StashTab.favours;
      const corner = Radius.circular(7);
      if (ritual) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            const Rect.fromLTWH(0, 0, width, header),
            topLeft: corner,
            topRight: corner,
          ),
          Paint()..color = const Color(0xff202027),
        );
        // The small gold lozenge echoes the marks on valuable rows.
        canvas.save();
        canvas.translate(18, 22);
        canvas.rotate(math.pi / 4);
        canvas.drawRect(
          const Rect.fromLTWH(-6, -6, 12, 12),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = gold,
        );
        fill(-3, -3, 6, 6, gold);
        canvas.restore();
        fill(0, header - 1, width, 1, const Color(0xff504333));
      } else {
        fill(0, 0, width, header, const Color(0xff20242c));
      }
      text(
        ritual ? (en ? 'Ritual' : 'Ритуал') : (en ? 'Vendor' : 'Торговец'),
        ritual ? 34 : 12,
        22,
        ritual ? 70 : 92,
        ritual ? gold : white,
        size: 16,
        bold: true,
      );
      const segment = stripW / 3;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(stripX, stripY, stripW, stripH),
          ritual ? const Radius.circular(5) : Radius.zero,
        ),
        Paint()..color = const Color(0xff11141a),
      );
      for (final (i, entry) in _units.entries.indexed) {
        final x = stripX + segment * i;
        final selected = entry.key == page.currency;
        if (selected && ritual) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x + 1, stripY + 2, segment - 2, stripH - 4),
              const Radius.circular(4),
            ),
            Paint()..color = const Color(0xff51402a),
          );
        } else if (selected) {
          fill(x, stripY, segment, stripH, const Color(0xff403423));
          fill(x, stripY + stripH - 2, segment, 2, gold);
        }
        final label = layout(
          entry.value,
          38,
          size: 12.5,
          color: selected ? gold : muted,
          bold: selected,
        );
        final mid = x + (segment - label.width - 18) / 2;
        icon(entry.key, mid + 8, 22, 16);
        label.paint(canvas, Offset(mid + 18, 22 - label.height / 2));
        label.dispose();
      }
      var y = header;
      var drawn = 0;
      for (final row in rows) {
        final item = page.assets.byId(row.id)!;
        final name = en ? item.en : item.ru;
        final price = layout(
          offerPrice(page.tab, row.value),
          84,
          color: row.value == null
              ? muted
              : row.valuable
              ? gold
              : const Color(0xffa9e3d3),
          size: ritual ? 16 : 14.5,
          bold: true,
        );
        final label = layout(
          row.quantity == 1 ? name : '${row.quantity}× $name',
          width - 63 - price.width,
          lines: 2,
          color: row.valuable ? gold : white,
          bold: row.valuable,
        );
        final line = math.max(35.0, (label.height + 10).ceilToDouble());
        if (y + line + footer + 28 + (reportId > 0 ? 66 : 0) >
            view.height / scale - 194) {
          label.dispose();
          price.dispose();
          break;
        }
        final center = y + line / 2;
        if (ritual) {
          _ritualRow(canvas, Rect.fromLTWH(0, y, width, line), row.valuable);
        } else if (row.valuable) {
          fill(0, y, width, line, const Color(0xff30291f));
          fill(1, y + 1, 3, line - 1, const Color(0xffedb760));
        } else {
          fill(
            0,
            y,
            width,
            line,
            drawn.isEven ? const Color(0xfc16191f) : const Color(0xfc191d24),
          );
        }
        icon(row.id, 22, center, 26);
        label.paint(canvas, Offset(42, center - label.height / 2));
        price.paint(
          canvas,
          Offset(width - 11 - price.width, center - price.height / 2),
        );
        label.dispose();
        price.dispose();
        y += line;
        drawn++;
      }
      final more = page.rows.length - drawn;
      final notes = [
        if (page.rows.isEmpty && page.pending == 0)
          en ? 'No items recognized' : 'Предметы не распознаны',
        if (more > 0) '+$more',
        if (page.pending > 0)
          en
              ? 'Recognized ${page.rows.length}/${page.rows.length + page.pending}'
              : 'Распознано ${page.rows.length}/${page.rows.length + page.pending}',
        if (page.stale) en ? 'Cached' : 'Из кэша',
      ];
      if (notes.isNotEmpty) {
        fill(0, y, width, 26, const Color(0xff16191f));
        text(notes.join('    '), 12, y + 13, width - 24, muted, size: 12.5);
        y += 26;
      }
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(0, y, width, footer),
          bottomLeft: ritual ? corner : Radius.zero,
          bottomRight: ritual ? corner : Radius.zero,
        ),
        Paint()..color = const Color(0xff20242c),
      );
      fill(0, y, width, 1, const Color(0xff363b43));
      text(
        en
            ? 'Highlighted  $matched / ${page.rows.length}'
            : 'Подсвечено  $matched / ${page.rows.length}',
        12,
        y + 16,
        143,
        matched > 0 ? gold : muted,
        size: 13,
      );
      text(threshold, width - 11, y + 16, 125, muted, right: true, size: 13);
      final reportY = y + footer + 3;
      final height = y + footer + (reportId > 0 ? 66 : 0);
      if (reportId > 0) {
        final urgent =
            page.pending > 0 ||
            page.rows.isEmpty ||
            page.rows.any((row) => row.value == null);
        fill(0, reportY, width, 63, const Color(0xff191b21));
        fill(
          6,
          reportY + 4,
          width - 12,
          31,
          urgent ? const Color(0xff513927) : const Color(0xff282c34),
        );
        final label = switch (reportStatus) {
          'sending' => en ? 'Sending…' : 'Отправка…',
          'failed' => en ? 'Retry report' : 'Повторить отправку',
          'limited' =>
            en ? 'Limit reached · retry later' : 'Лимит · повторить позже',
          '' => en ? 'Send bug report' : 'Отправить отчёт об ошибке',
          _ => en ? 'Sent · $reportStatus' : 'Отправлено · $reportStatus',
        };
        text(
          label,
          16,
          reportY + 19,
          width - 28,
          urgent ? gold : white,
          size: 14,
          bold: urgent,
        );
        text(
          en
              ? 'Grid image and log · 30 days'
              : 'Снимок сетки и журнал · 30 дней',
          12,
          reportY + 49,
          width - 24,
          muted,
          size: 12.5,
        );
      }
      if (!ritual) {
        canvas.drawRect(
          Rect.fromLTWH(.5, .5, width - 1, height - 1),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = const Color(0xff494e58),
        );
      }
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
        (stripX * scale).round(),
        (stripY * scale).round(),
        (stripW * scale).round(),
        (stripH * scale).round(),
        if (reportId > 0) ...[
          (6 * scale).round(),
          ((reportY + 4) * scale).round(),
          ((width - 12) * scale).round(),
          (31 * scale).round(),
          reportId,
        ],
      ]);
      if (shown != true && current()) {
        throw StateError('Offer overlay unavailable');
      }
      if (!current()) return;
      await StashHighlight.show(
        view,
        [
          for (final row in page.rows)
            if (row.valuable) row.area,
        ],
        tab: page.tab,
        layout: QuadLayout(page.dx, page.dy, tab: page.tab),
        offers: true,
      );
    } finally {
      for (final icon in icons.values) {
        icon.dispose();
      }
    }
  }

  static void _ritualRow(Canvas canvas, Rect row, bool valuable) {
    final background = Paint()..color = const Color(0xfc16191f);
    if (valuable) {
      background.shader = const LinearGradient(
        colors: [Color(0xff51381d), Color(0xff2e251e), Color(0xff413222)],
      ).createShader(row);
    }
    canvas.drawRect(row, background);
    if (valuable) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, row.top + 4, 3, row.height - 8),
          const Radius.circular(1.5),
        ),
        Paint()..color = const Color(0xffffc865),
      );
    }
    canvas.drawRect(
      Rect.fromLTWH(10, row.bottom - 1, row.width - 20, 1),
      Paint()..color = const Color(0x14ffffff),
    );
  }
}
