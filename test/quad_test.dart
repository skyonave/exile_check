import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/stash/offer_marks.dart';
import 'package:exile_check/stash/digits.dart';
import 'package:exile_check/stash/quad.dart';
import 'package:exile_check/stash/quad_catalog.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/scanner.dart';
import 'package:exile_check/stash/summary.dart';
import 'package:flutter_test/flutter_test.dart';

const _width = 944, _height = 1151;
StashFrame _frame({int step = 28}) {
  final bytes = Uint8List(4 * _width * _height);
  for (var y = 0; y < 672; y++) {
    for (var x = 0; x < 672; x++) {
      if (x % step != 0 && y % step != 0) continue;
      final k = 4 * ((135 + y) * _width + 18 + x);
      bytes.fillRange(k, k + 3, 24);
    }
  }
  return StashFrame(bytes, _width, _height);
}

Uint8List _icon(int red, int green, int blue) {
  final bytes = Uint8List(32 * 32 * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = red;
    bytes[i + 1] = green;
    bytes[i + 2] = blue;
    bytes[i + 3] = 255;
  }
  return bytes;
}

void _place(StashFrame frame, int col, int row, int w, int h, Uint8List rgba) {
  for (var y = 1; y < h * 28; y++) {
    for (var x = 1; x < w * 28; x++) {
      final k = 4 * ((135 + row * 28 + y) * _width + 18 + col * 28 + x);
      frame.bgra[k] = rgba[2];
      frame.bgra[k + 1] = rgba[1];
      frame.bgra[k + 2] = rgba[0];
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('inventory follows raised dividers while keeping the right anchor', () {
    const width = 720, left = width - 691;
    for (final shift in [0, -4]) {
      final pixels = Uint8List(width * _height * 4);
      final frame = StashFrame(pixels, width, _height);
      final top = 632 + shift;
      for (var y = 0; y < 280; y++) {
        for (var x = 0; x < 672; x++) {
          if (y % 56 != 0 && x % 56 != 0) continue;
          final k = ((top + y) * width + left + x) * 4;
          pixels.fillRange(k, k + 3, 24);
        }
      }
      const anchor = QuadLayout(left - 18, 497, tab: StashTab.inventory);
      final layout = QuadLayout.detect(frame, offer: anchor)!;
      expect(layout.dx, anchor.dx);
      expect(layout.dy, shift == 0 ? 497 : lessThan(497));
      expect(layout.dy, greaterThanOrEqualTo(495));
      // The visible trim stays put when items hide different dividers.
      for (var x = left; x < left + 672; x++) {
        pixels[(914 * width + x) * 4 + 2] = 76;
      }
      final aligned = QuadLayout.detect(frame, offer: anchor)!;
      expect(aligned.dy, 496);
      expect(aligned.dx, anchor.dx);
    }
  });

  test(
    'gem labels distinguish XIX from IX, XIV and XX and reject missing text',
    () {
      final patch = Uint8List(56 * 20);
      expect(gemLevel(patch), isNull);
      for (final (label, level) in [
        ('I', 1),
        ('IV', 4),
        ('IX', 9),
        ('XIV', 14),
        ('XIX', 19),
        ('XX', 20),
      ]) {
        patch.fillRange(0, patch.length, 0);
        var end = 49;
        for (final letter in label.split('').reversed) {
          for (var y = 0; y < 11; y++) {
            final line = (4 + y) * 56 + end;
            final inset = letter == 'V' ? (y * .3).round() : (y * .6).round();
            if (letter == 'I') {
              patch.fillRange(line - 1, line + 1, 255);
            } else {
              patch.fillRange(line - 7 + inset, line - 5 + inset, 255);
              patch.fillRange(line - 1 - inset, line + 1 - inset, 255);
            }
          }
          end -= letter == 'I' ? 4 : 10;
        }
        expect(gemLevel(patch), level, reason: label);
      }
      patch.fillRange(0, patch.length, 200);
      expect(gemLevel(patch), isNull);
    },
  );

  test(
    'inventory needs title, counter and grid, only backpack cells trigger refresh',
    () async {
      const width = 720, left = width - 691, top = 632;
      const viewport = (window: 42, width: 2560, height: _height);
      final pixels = Uint8List(width * _height * 4);
      final frame = StashFrame(pixels, width, _height);
      OfferProbe? probe([OfferSignature? previous]) =>
          probeOffers(frame, viewport, {StashTab.inventory}, previous);
      void rect(int x, int y, int w, int h, int r, int g, int b) {
        for (var j = y; j < y + h; j++) {
          for (var i = x; i < x + w; i++) {
            final k = 4 * (width * j + i);
            pixels[k] = b;
            pixels[k + 1] = g;
            pixels[k + 2] = r;
          }
        }
      }

      rect(255, 60, 220, 25, 230, 200, 125);
      expect(probe(), isNull);
      rect(37, 938, 30, 4, 185, 160, 40);
      expect(probe(), isNull);
      for (var x = 0; x < 12; x++) {
        rect(left + x * 56, top, 1, 280, 24, 24, 24);
      }
      for (var y = 0; y < 5; y++) {
        rect(left, top + y * 56, 672, 1, 24, 24, 24);
      }
      final first = probe()!;
      expect(first.signature.tab.capacity, 60);
      rect(270, 350, 55, 55, 70, 80, 180);
      rect(200, 928, 250, 27, 90, 90, 90);
      expect(probe(first.signature)!.capture, isNull);
      rect(left + 1, top + 1, 54, 54, 220, 50, 45);
      rect(left + 11 * 56 + 1, top + 4 * 56 + 1, 54, 54, 70, 80, 180);
      final next = probe(first.signature)!.capture!;
      final index = QuadIndex()
        ..add('base', _icon(220, 50, 45), 1, 1, base: true)
        ..add('item', _icon(70, 80, 180), 1, 1, single: true);
      final result = await next.read(index: index);
      expect(result.read.stackSizes, {59: 1});
      expect(next.inventoryPositions, 2);
      expect(next.reportCrop, isNull);
      rect(255, 60, 220, 25, 0, 0, 0);
      expect(probe(first.signature), isNull);
    },
  );

  test('inventory resolves similar essences only with distinct colour', () {
    final frame = _frame(step: 56);
    final a = _icon(75, 155, 190), b = _icon(83, 147, 190);
    final index = QuadIndex()
      ..add('greater-essence-of-a', a, 1, 1, single: true)
      ..add('greater-essence-of-b', b, 1, 1, single: true);
    _place(frame, 0, 0, 2, 2, a);
    _place(frame, 2, 0, 2, 2, b);
    _place(frame, 4, 0, 2, 2, _icon(79, 151, 190));
    const layout = QuadLayout(0, 0, tab: StashTab.inventory);
    final result = index.read(frame, layout: layout)!;
    expect(result.counts, {
      'greater-essence-of-a': 1,
      'greater-essence-of-b': 1,
    });
    expect(result.pending.single.slot, 2);
  });

  test('Quad requires consensus on partial and full wide stacks', () {
    expect(wideStackConsensus({702: 4}), 702);
    expect(wideStackConsensus({702: 2}), isNull);
    expect(wideStackConsensus({702: 3, 703: 2}), isNull);
    expect(wideStackConsensus({100: 3, 1000: 2}), 1000);
    expect(wideStackConsensus({100: 4, 1000: 1}), isNull);
    expect(wideStackConsensus({1000: 2, 700: 2}), isNull);
  });

  test('Quad keeps identical rune symbols ambiguous', () {
    final frame = _frame();
    final art = _icon(102, 88, 184);
    _place(frame, 0, 0, 1, 1, art);
    final index = QuadIndex()
      ..add('ancient-rune-of-a', art, 1, 1)
      ..add('ancient-rune-of-b', art, 1, 1);
    final read = index.read(frame, layout: const QuadLayout(0, 0))!;
    expect(read.counts, isEmpty);
    expect(
      read.pending.single.candidates,
      unorderedEquals(['ancient-rune-of-a', 'ancient-rune-of-b']),
    );
  });

  test('Quad rejects a tablet with charges obscuring its centre', () {
    final frame = _frame();
    final art = _icon(68, 78, 87);
    _place(frame, 0, 0, 1, 1, art);
    for (var y = 8; y < 20; y++) {
      for (var x = 7; x < 21; x++) {
        final k = ((135 + y) * _width + 18 + x) * 4;
        frame.bgra.fillRange(k, k + 3, (x ~/ 3).isEven ? 255 : 0);
      }
    }
    final index = QuadIndex()
      ..add('base:tablet', art, 1, 1, base: true, tablet: true);
    final decisions = <Map<String, Object>>[];
    final read = index.read(
      frame,
      layout: const QuadLayout(0, 0),
      decisions: decisions,
    )!;
    expect(
      decisions.single['decision'],
      'tablet',
      reason: decisions.toString(),
    );
    expect(read.pending, isEmpty);
    expect(read.counts, isEmpty);
  });

  test('Quad confirms the currency family around the III tier label', () {
    final frame = _frame();
    final art = _icon(135, 105, 73);
    _place(frame, 0, 0, 1, 1, art);
    for (var y = 9; y <= 20; y++) {
      for (var x = 10; x <= 23; x++) {
        final k = ((135 + y) * _width + 18 + x) * 4;
        frame.bgra.fillRange(k, k + 3, (x - 11) % 5 == 0 ? 255 : 12);
      }
    }
    final index = QuadIndex()..add('exalted', art, 1, 1);
    final trace = <Map<String, Object>>[];
    final read = index.read(
      frame,
      layout: const QuadLayout(0, 0),
      decisions: trace,
    )!;
    expect(trace.single['tier'], 3);
    expect(trace.single['score'], greaterThan(.88));
    // Missing count must still go to review, with the correct tier.
    expect(read.pending.single.candidates, ['perfect-exalted-orb']);
  });

  test('a red Roman numeral inside a bronze rim is not a Vaal stack', () {
    final frame = _frame();
    _place(frame, 0, 0, 1, 1, _icon(155, 99, 42));
    _place(frame, 1, 0, 1, 1, _icon(155, 99, 42));
    for (var y = 7; y < 22; y++) {
      for (var x = 5; x < 23; x++) {
        final k = ((135 + y) * _width + 18 + x) * 4;
        frame.bgra.fillRange(k, k + 3, 0);
        if ((x - 14).abs() == (y - 14).abs() ||
            (x - 13).abs() == (y - 14).abs()) {
          frame.bgra[k + 2] = 255;
        }
      }
    }
    final decisions = <Map<String, Object>>[];
    final index = QuadIndex()
      ..add('item', _icon(155, 99, 42), 1, 1, single: true);
    final result = index.read(
      frame,
      layout: const QuadLayout(0, 0),
      decisions: decisions,
    )!;
    expect(decisions.first['decision'], 'waystone');
    expect(result.stackSizes, {1: 1});
    expect(result.pending, isEmpty);
  });
  test(
    'vendor and Ritual offers use distinct rectangular grids and ignore the footer',
    () async {
      for (final (tab, inset, top, rows) in const [
        (StashTab.vendor, 691, 294, 11),
        (StashTab.favours, 696, 285, 10),
      ]) {
        for (final width in [1024, 1344]) {
          final left = width - inset;
          final bytes = Uint8List(4 * width * _height);
          for (var y = 0; y < rows * 56; y++) {
            for (var x = 0; x < 672; x++) {
              if (x % 56 != 0 && y % 56 != 0) continue;
              final k = 4 * ((top + y) * width + left + x);
              bytes.fillRange(k, k + 3, 24);
            }
          }
          final icon = _icon(95, 150, 90);
          final index = QuadIndex()..add('belt', icon, 2, 1, unique: true);
          index.add('currency', _icon(70, 80, 180), 1, 1, single: true);
          for (var y = 1; y < 56; y++) {
            for (var x = 1; x < 56; x++) {
              final k = 4 * ((top + y) * width + left + x);
              bytes[k] = 180;
              bytes[k + 1] = 80;
              bytes[k + 2] = 70;
            }
          }
          // The last real offer and the decoration directly below look alike.
          for (var y = (rows - 1) * 56 + 1; y < (rows + 1) * 56; y++) {
            for (var x = 561; x < 672; x++) {
              final k = 4 * ((top + y) * width + left + x);
              bytes[k] = 90;
              bytes[k + 1] = 150;
              bytes[k + 2] = 95;
            }
          }
          final cap = StashCapture(StashFrame(bytes, width, _height), (
            window: 1,
            width: width * 2,
            height: _height,
          ));
          expect(cap.tab, tab);
          expect(cap.layout!.dx, left - 18);
          expect(cap.layout!.dy, top - 135);
          final result = await cap.read(index: index);
          expect(result.read.counts, {
            'belt': 1,
            if (tab == StashTab.favours) 'currency': 1,
          });
          expect(result.read.pending, isEmpty);
          expect(result.read.positions['belt']!.single, (
            slot: rows * 12 - 2,
            width: 2,
            height: 1,
          ));
        }
      }
    },
  );
  test(
    'title resolves overlapping grids and a tooltip holds Ritual prices',
    () async {
      const viewport = (window: 42, width: 2048, height: _height);
      const width = 1024;
      final bytes = Uint8List(4 * width * _height);
      final frame = StashFrame(bytes, width, _height);
      void rect(int x, int y, int w, int h, int r, int g, int b) {
        for (var j = y; j < y + h; j++) {
          for (var i = x; i < x + w; i++) {
            final k = 4 * (j * width + i);
            bytes[k] = b;
            bytes[k + 1] = g;
            bytes[k + 2] = r;
          }
        }
      }

      // Both divider patterns pass the grid check in the same frame.
      for (final (x, y, rows) in [(333, 294, 11), (328, 285, 10)]) {
        for (var i = 1; i < 12; i++) {
          rect(x + 56 * i, y, 1, 56 * rows, 24, 24, 24);
        }
        for (var j = 1; j < rows; j++) {
          rect(x, y + 56 * j, 672, 1, 24, 24, 24);
        }
      }
      const ritual = {StashTab.favours};
      rect(580, 211, 180, 20, 213, 180, 65);
      expect(StashCapture(frame, viewport).tab, StashTab.vendor);
      expect(probeOffers(frame, viewport, ritual, null), isNull);
      rect(580, 211, 180, 20, 0, 0, 0);
      rect(580, 154, 180, 20, 213, 180, 65);
      final first = probeOffers(frame, viewport, ritual, null)!;
      expect(first.signature.tab, StashTab.favours);
      expect(StashCapture(frame, viewport).layout!.dy, 150);
      expect(first.capture!.layout!.dx, 310);
      // A desktop capture includes the overlay. A game-only capture does not.
      const box = Rect.fromLTWH(328, 285, 112, 112);
      const marks = OfferMarks(42, _height, [box]);
      final desktop = StashFrame(Uint8List.fromList(bytes), width, _height);
      marks.removeFrom(desktop, 42);
      expect(desktop.bgra[4 * (341 * width + 328)], 24);
      marks.visit(box, (x, y, color) {
        final k = 4 * ((285 + y) * width + 328 + x);
        for (var c = 0; c < 3; c++) {
          desktop.bgra[k + c] =
              ((color >> (8 * c)) & 255) +
              (desktop.bgra[k + c] * (255 - (color >> 24)) / 255).round();
        }
      });
      final unmarked = probeOffers(
        desktop,
        viewport,
        ritual,
        first.signature,
        marks: marks,
      )!;
      expect(unmarked.capture, isNull);
      expect(desktop.bgra[4 * (341 * width + 328)], closeTo(24, 2));
      rect(329, 678, 54, 54, 0, 36, 0);
      expect(probeOffers(frame, viewport, ritual, null), isNull);
      final held = probeOffers(frame, viewport, ritual, first.signature)!;
      expect(held.capture, isNull);
      expect(held.signature, same(first.signature));
      await expectLater(
        StashCapture(frame, viewport).read(index: QuadIndex()),
        throwsA(StashError.tooltip),
      );
      rect(329, 678, 54, 54, 0, 0, 0);
      for (var i = 0; i < 12; i++) {
        rect(330 + 56 * i, 287, 1, 1, 180, 180, 180);
      }
      expect(
        probeOffers(frame, viewport, ritual, first.signature)!.capture,
        isNull,
      );
      rect(445, 740, 10, 12, 240, 240, 240);
      expect(
        probeOffers(frame, viewport, ritual, first.signature)!.capture,
        isNotNull,
      );
    },
  );
  test(
    'shared art needs both unique corners and consumes the entire offer',
    () {
      final icon = _icon(112, 137, 172);
      final index = QuadIndex()
        ..add('base', icon, 2, 3, base: true)
        ..add('shield', icon, 2, 3, unique: true, markedOnly: true);
      final frame = _frame(step: 56);
      _place(frame, 0, 0, 4, 6, icon);
      const layout = QuadLayout(0, 0, tab: StashTab.favours);
      void corner(int x, int y) {
        for (var j = 0; j < 10; j++) {
          for (var i = 0; i < 10; i++) {
            final k = 4 * ((135 + y + j) * _width + 18 + x + i);
            frame.bgra.setRange(k, k + 3, [10, 50, 145]);
          }
        }
      }

      expect(index.read(frame, layout: layout)!.counts, isEmpty);
      corner(0, 0);
      // Bronze detail inside the shield is not the true bottom right.
      corner(46, 46);
      corner(102, 158);
      final result = index.read(frame, layout: layout)!;
      expect(result.counts, {'shield': 1});
      expect(result.positions['shield']!.single, (
        slot: 0,
        width: 2,
        height: 3,
      ));
      expect(result.pending, isEmpty);
      expect(
        index
            .read(frame, layout: const QuadLayout(0, 0, tab: StashTab.regular))!
            .counts,
        isEmpty,
      );
      final unknown = QuadIndex()..add('base', icon, 2, 3, base: true);
      final review = unknown.read(frame, layout: layout)!;
      expect(review.counts, isEmpty);
      expect(review.pending.first.slot, 0);
    },
  );
  test(
    'dim Ritual artwork needs a clear silhouette and cannot override a base',
    () {
      final frame = _frame(step: 56);
      const ritual = QuadLayout(0, 0, tab: StashTab.favours);
      const vendor = QuadLayout(0, 0, tab: StashTab.vendor);
      // Two equal halves, rendered at half brightness on the Ritual grid.
      final icon = _icon(64, 64, 64);
      for (var y = 0; y < 32; y++) {
        for (var x = 16; x < 32; x++) {
          final k = (32 * y + x) * 4;
          icon.fillRange(k, k + 3, 128);
        }
      }
      _place(frame, 0, 0, 2, 2, _icon(32, 32, 32));
      _place(frame, 2, 0, 2, 2, _icon(64, 64, 64));
      final index = QuadIndex()..add('belt', icon, 2, 1, unique: true);
      final read = index.read(frame, layout: ritual)!;
      expect(read.counts, {'belt': 1});
      expect(read.pending, isEmpty);
      expect(index.read(frame, layout: vendor)!.counts, isEmpty);

      index.add('second belt', icon, 2, 1, unique: true);
      final tie = index.read(frame, layout: ritual)!;
      expect(tie.counts, isEmpty);
      expect(
        tie.pending.single.candidates,
        unorderedEquals(['belt', 'second belt']),
      );
      index.add('ordinary', icon, 2, 1, base: true);
      expect(index.read(frame, layout: ritual)!.counts, isEmpty);
    },
  );

  test('a small detail separates similar grey Ritual rewards', () {
    final frame = _frame(step: 56);
    final icon = _icon(64, 64, 64);
    for (var y = 0; y < 32; y++) {
      for (var x = 16; x < 32; x++) {
        final k = (32 * y + x) * 4;
        icon.fillRange(k, k + 3, 128);
      }
    }
    final similar = Uint8List.fromList(icon);
    for (var y = 10; y < 18; y++) {
      for (var x = 8; x < 14; x++) {
        final k = (32 * y + x) * 4;
        similar.fillRange(k, k + 3, 128);
      }
    }
    final index = QuadIndex()
      ..add('similar', similar, 1, 1, single: true)
      ..add('exact', icon, 1, 1, single: true);
    _place(frame, 0, 0, 1, 2, _icon(32, 32, 32));
    _place(frame, 1, 0, 1, 2, _icon(64, 64, 64));
    const ritual = QuadLayout(0, 0, tab: StashTab.favours);
    expect(index.read(frame, layout: ritual)!.counts, {'exact': 1});
    index.add('same artwork', icon, 1, 1, single: true);
    expect(index.read(frame, layout: ritual)!.pending, hasLength(1));
  });

  test('red and dim Ritual offers keep their identities and footprints', () {
    const ritual = QuadLayout(0, 0, tab: StashTab.favours);
    final sword = _icon(0, 0, 0);
    final omen = _icon(0, 0, 0);
    for (var y = 0; y < 32; y++) {
      for (var x = 0; x < 32; x++) {
        final k = (32 * y + x) * 4;
        if ((x + y - 31).abs() <= 4) sword.fillRange(k, k + 3, 160);
        if (x >= 16) omen.fillRange(k, k + 3, 120);
      }
    }
    final index = QuadIndex()
      ..add('sword', sword, 2, 3, unique: true)
      ..add('omen', omen, 1, 1, single: true);
    for (final gain in [1.0, .4, .2]) {
      for (final red in [0, 80]) {
        final frame = _frame(step: 56);
        void draw(Uint8List icon, int top, int width, int height) {
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              final k = 4 * ((135 + top + y) * _width + 18 + x);
              final i = 4 * ((y * 32 ~/ height) * 32 + x * 32 ~/ width);
              final value = (icon[i] * gain).round();
              // Only the backing is visible in two corners of the sword.
              frame.bgra[k] = value == 0 ? 11 : value;
              frame.bgra[k + 1] = value;
              frame.bgra[k + 2] = value + red;
            }
          }
        }

        draw(sword, 0, 112, 168);
        draw(omen, 168, 56, 56);
        final read = index.read(frame, layout: ritual)!;
        expect(read.counts, {'sword': 1, 'omen': 1}, reason: '$gain / $red');
        expect(read.pending, isEmpty);
        expect(read.positions['sword']!.single, (slot: 0, width: 2, height: 3));
        expect(read.positions['omen']!.single.slot, 36);
      }
    }
  });

  test('a red tint cannot swap two omens with the same silhouette', () {
    const ritual = QuadLayout(0, 0, tab: StashTab.favours);
    final blue = _icon(0, 0, 0), red = _icon(0, 0, 0);
    for (var y = 0; y < 32; y++) {
      for (var x = 16; x < 32; x++) {
        final k = (32 * y + x) * 4;
        blue.setRange(k, k + 3, [20, 100, 180]);
        red.setRange(k, k + 3, [180, 100, 20]);
      }
    }
    final index = QuadIndex()
      ..add('red', red, 1, 1, single: true)
      ..add('blue', blue, 1, 1, single: true);
    final frame = _frame(step: 56);
    _place(frame, 0, 0, 1, 2, _icon(80, 0, 0));
    _place(frame, 1, 0, 1, 2, _icon(85, 25, 45));
    expect(index.read(frame, layout: ritual)!.counts, {'blue': 1});
  });

  test('distinguishes empty regular and Quad grids', () async {
    final index = QuadIndex();
    expect(index.read(_frame(step: 56))!.counts, isEmpty);
    expect(index.read(_frame())!.counts, isEmpty);
    expect(index.read(StashFrame(Uint8List(1), 944, 1151)), isNull);
    const viewport = (window: 1, width: 2048, height: _height);
    expect(QuadLayout.detect(_frame(step: 56))?.cells, 12);
    final captured = StashCapture(_frame(), viewport);
    final scan = await captured.read(index: index);
    expect(captured.reportCrop!.width, 672);
    expect(captured.reportCrop!.height, 672);
    expect(scan.tab, StashTab.quad);
    expect(scan.read.counts, isEmpty);
  });
  test('folder shifts the board without changing cell size', () {
    for (final step in [28, 56]) {
      final frame = _frame(step: step);
      final icon = _icon(95, 150, 90);
      final index = QuadIndex()..add('belt', icon, 2, 1, unique: true);
      final z = step ~/ 28;
      _place(frame, 24 - 2 * z, 24 - z, 2 * z, z, icon);
      final offset = 38 * _width * 4;
      frame.bgra.setRange(offset, frame.bgra.length, frame.bgra);
      final cap = StashCapture(frame, (
        window: 1,
        width: 2048,
        height: _height,
      ));
      expect(cap.tab, step == 28 ? StashTab.quad : StashTab.regular);
      expect(cap.layout!.dy, closeTo(38, 1));
      final result = index.read(frame)!;
      expect(result.positions['belt'], [
        (slot: cap.tab.capacity - 2, width: 2, height: 1),
      ]);
    }
  });
  test(
    'Quad sends 75–82% unique matches for review and skips weaker ones',
    () {
      final index = QuadIndex()
        ..add('unique', _icon(200, 200, 200), 1, 1, unique: true);
      final frame = _frame();
      _place(frame, 0, 0, 1, 1, _icon(95, 95, 95));
      _place(frame, 1, 0, 1, 1, _icon(86, 86, 86));
      _place(frame, 2, 0, 1, 1, _icon(200, 200, 200));
      final read = index.read(frame)!;
      expect(read.counts, {'unique': 1});
      expect(read.pending.single.slot, 0);
    },
  );
  test(
    'two socket rings do not hide the visible art of a belt on a shifted grid',
    () {
      final frame = _frame();
      final icon = _icon(66, 120, 80);
      final index = QuadIndex()..add('belt', icon, 2, 1, unique: true);
      _place(frame, 0, 8, 2, 1, icon);
      for (final cx in [14, 42]) {
        for (var y = -10; y <= 10; y++) {
          for (var x = -10; x <= 10; x++) {
            final r = x * x + y * y;
            if (r > 100) continue;
            final start = 4 * ((135 + 8 * 28 + 14 + y) * _width + 18 + cx + x);
            frame.bgra.fillRange(start, start + 3, r <= 56 ? 5 : 170);
          }
        }
      }
      final shifted = Uint8List(frame.bgra.length);
      shifted.setRange(0, shifted.length - 8, frame.bgra, 8);
      final moved = StashFrame(shifted, _width, _height);
      final layout = QuadLayout.detect(moved)!;
      expect(layout.dx, closeTo(-2, 1));
      expect(index.read(moved)!.counts, {'belt': 1});
    },
  );
  test(
    'count adjacent multi-slot uniques once each and ignore equipment bases',
    () {
      final frame = _frame();
      final body = _icon(172, 50, 58), base = _icon(46, 189, 90);
      final index = QuadIndex()
        ..add('body', body, 2, 3, unique: true)
        ..add('rare-base', base, 2, 2, base: true);
      _place(frame, 0, 0, 2, 3, body);
      _place(frame, 2, 0, 2, 2, base);
      _place(frame, 22, 21, 2, 3, body);
      final read = index.read(frame)!;
      expect(read.counts, {'body': 2});
      expect(read.positions['body'], [
        (slot: 0, width: 2, height: 3),
        (slot: 526, width: 2, height: 3),
      ]);
      expect(read.pending, isEmpty);
    },
  );
  test(
    'ambiguous artwork in the last slot persists without being priced twice',
    () {
      final frame = _frame();
      final icon = _icon(120, 90, 150);
      final index = QuadIndex()
        ..add('one', icon, 1, 1, unique: true)
        ..add('two', icon, 1, 1, unique: true);
      _place(frame, 23, 23, 1, 1, icon);
      final read = index.read(frame)!;
      expect(read.counts, isEmpty);
      expect(read.pending.single.slot, 575);
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/quad.json');
      StashSnapshot(DateTime.now(), read).save(file);
      expect(StashSnapshot.load(file), isNull);
      final snapshot = StashSnapshot.load(file, tab: StashTab.quad)!;
      expect(
        snapshot
            .correct('two', 1, slot: snapshot.read.pending.single)
            .read
            .counts,
        {'two': 1},
      );
    },
  );
  test(
    'catalog separates ordinary bases, unique gear and exchange items',
    () async {
      final exchange = TradeAssets.fromJson(
        File('assets/artwork/trade.json').readAsStringSync(),
      );
      final all = await quadCatalog(exchange);
      final unique = all.all.firstWhere(
        (e) => e.en.toLowerCase() == 'the auspex',
      );
      expect(unique.group, 'UniqueArmours');
      expect(unique.uniqueBase, 'exquisite vest');
      expect(
        all.byId('unique:Gloves:caged mammoth:titan mitts')?.group,
        'UniqueArmours',
      );
      expect(
        all.byId('unique:Crest_Shields:alkem eira:blazon crest shield')?.group,
        'UniqueArmours',
      );
      // Flax and Sekhema sandals (including Runeforged) share the same art.
      // All four must resolve to one exclusion, regardless of index order.
      final sandals = all.all.where(
        (e) => e.asset.endsWith(
          'f9aa1bf9b46813dace0f783f639c5878ca1452ab87928390305faf1c8a20323b.webp',
        ),
      );
      expect(sandals.single.group, 'Base');
      expect(
        all.all.where(
          (e) => e.asset == exchange.byId('preserved-jawbone')!.asset,
        ),
        hasLength(1),
      );
      expect(exchange.byId(unique.id), isNull);
      const belt = 'unique:Belts:mageblood:utility belt';
      const charm = 'unique:Charms:mageblood:utility belt';
      final mageblood = all.all.singleWhere(
        (a) => a.en.toLowerCase() == 'mageblood',
      );
      expect(mageblood.id, belt);
      expect(mageblood.group, 'UniqueAccessories');
      expect(all.byId(charm), same(mageblood));

      // Old scans listed a single belt twice, once per category.
      final folder = Directory.systemTemp.createTempSync();
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/quad.json');
      file.writeAsStringSync(
        jsonEncode({
          'time': DateTime.now().toIso8601String(),
          'counts': {charm: 1},
          'pending': [
            {
              'slot': 341,
              'count': 1,
              'candidates': [belt, charm],
            },
            {
              'slot': 342,
              'count': null,
              'candidates': [belt, charm],
            },
            {
              'slot': 343,
              'count': 1,
              'candidates': [belt, charm, unique.id],
            },
          ],
        }),
      );
      StashSnapshot restore() => StashSnapshot.load(
        file,
        tab: StashTab.quad,
        canonical: (id) => all.byId(id)?.id ?? id,
      )!;
      final fixed = restore();
      expect(fixed.read.counts, {belt: 2});
      expect(fixed.read.pending.first.candidates, [belt]);
      expect(fixed.read.pending.last.candidates, [belt, unique.id]);
      fixed.save(file);
      expect(restore().read.counts, {belt: 2});
    },
  );
  test(
    'one cached request per group, clean matching base only, no rare lookup',
    () async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final calls = <Uri>[];
      final market = Ninja(
        MarketCache((url, {body, etag}) async {
          calls.add(url);
          final isGear = url.queryParameters['type'] == 'UniqueArmours';
          return Reply({
            'core': {'primary': 'divine'},
            'lines': isGear
                ? [
                    {
                      'name': 'The Auspex',
                      'baseType': 'Runemastered Exquisite Vest',
                      'primaryValue': 99,
                    },
                    {
                      'name': 'The Auspex',
                      'baseType': 'Exquisite Vest',
                      'primaryValue': 2,
                    },
                    {
                      'name': 'The Auspex',
                      'baseType': 'Exquisite Vest',
                      'corrupted': true,
                      'primaryValue': 30,
                    },
                    {
                      'name': 'No price',
                      'baseType': 'Other',
                      'primaryValue': 8,
                    },
                  ]
                : [
                    {'id': 'exalted', 'primaryValue': .005},
                  ],
          });
        }, directory: dir),
      );
      const items = [
        TradeAsset(
          'u',
          'The Auspex',
          '',
          '',
          'UniqueArmours',
          uniqueBase: 'exquisite vest',
        ),
        TradeAsset(
          'v',
          'No price',
          '',
          '',
          'UniqueArmours',
          uniqueBase: 'unknown',
        ),
        TradeAsset('base', 'Rare', '', '', 'Base'),
        TradeAsset('exalted', 'Exalted Orb', '', '', 'Currency'),
      ];
      for (var i = 0; i < 2; i++) {
        final quotes = await market.rewards(items, 'League');
        expect(quotes.keys, unorderedEquals(['u', 'exalted']));
        expect(quotes['u']!.value, 2);
        expect(quotes['exalted']!.value, .005);
      }
      expect(
        calls.map((url) => url.path),
        unorderedEquals([
          '/poe2/api/economy/exchange/current/overview',
          '/poe2/api/economy/stash/current/item/overview',
        ]),
      );
    },
  );
}
