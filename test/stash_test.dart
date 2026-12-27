import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/screens/stash_panel.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/scanner.dart';
import 'package:exile_check/stash/summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final time = DateTime(2026, 12, 26);
  final rates = DivineRates({'divine': 1, 'chaos': 25, 'exalted': 300}, time);
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );

  test('fixed slots map to bundled trade assets', () {
    for (final tab in StashTab.values.where((t) => !t.grid)) {
      final centers = <(int, int)>{};
      for (final (index, (x, y, id)) in tab.sockets.indexed) {
        expect(centers.add((x, y)), isTrue, reason: tab.name);
        for (final key in [?id, ...?tab.alternatives(index)]) {
          expect(assets.byId(key), isNotNull, reason: key);
        }
      }
      expect(centers, isNotEmpty);
    }
    expect(slots.skip(slots.length - 14).every((p) => p.$3 == null), isTrue);
  });

  test(
    'rejects non-stash frames and checks icons before reading amounts',
    () async {
      const width = 944, height = 1152;
      final bytes = Uint8List(width * height * 4);
      final frame = StashFrame(bytes, width, height);
      final ref = Uint8List(32 * 32 * 4);
      for (var j = 8; j < 24; j++) {
        for (var i = 8; i < 24; i++) {
          final at = 4 * (j * 32 + i);
          ref[at] = 150;
          ref[at + 3] = 255;
        }
      }
      final icons = {
        for (final id in ['divine', 'exalted', 'chaos']) id: iconSignature(ref),
      };
      expect(frame.read(icons), isNull);
      StashCapture capture() =>
          StashCapture(frame, (window: 1, width: 2048, height: height));
      await expectLater(capture().read(icons: icons), throwsA(StashError.tab));
      for (final (x, y, id) in slots) {
        if (!icons.containsKey(id)) continue;
        for (var j = -28; j < 28; j++) {
          for (var i = -28; i < 28; i++) {
            final at = 4 * ((j + y) * width + x + i);
            final inside = i >= -14 && i < 14 && j >= -14 && j < 14;
            bytes[at] = inside ? 0 : 30;
            bytes[at + 2] = inside ? 155 : 5;
          }
        }
        // Two independent white ones in the stack corner.
        for (final dx in [-22, -16]) {
          for (var j = 0; j < 10; j++) {
            for (var i = 0; i < 4; i++) {
              if (i < 2 && j != 1) continue;
              final at = ((j + y - 22) * width + x + dx + i) * 4;
              bytes.fillRange(at, at + 3, 255);
            }
          }
        }
      }
      expect(frame.read(icons)?.counts, {
        'divine': 11,
        'exalted': 11,
        'chaos': 11,
      });
      expect(frame.read({'divine': icons['divine']!}), isNull);
      for (final (x, y, _) in slots) {
        final start = ((y - 30) * width + x - 22) * 4;
        bytes.fillRange(start, start + 44 * 4, 160);
      }
      expect(frame.read({'divine': icons['divine']!})?.counts, {'divine': 11});
      final scan = await capture().read(icons: icons);
      expect(scan.tab, StashTab.currency);
      expect(scan.read.counts['divine'], 11);
      expect(StashFrame(Uint8List(12), width, height).read(icons), isNull);
    },
  );

  test(
    'short stack numbers preserve the cap colour when comparing similar vials',
    () {
      Uint8List vial(int cap) {
        final rgba = Uint8List(32 * 32 * 4);
        for (var y = 2; y < 26; y++) {
          for (var x = 8; x < 16; x++) {
            final offset = 4 * (y * 32 + x);
            rgba[offset] = 160;
            rgba[offset + 1] = y < 12 ? cap : 0;
            rgba[offset + 3] = 255;
          }
        }
        return iconSignature(rgba);
      }

      final gold = vial(180), dark = vial(0);
      expect(stackSimilarity(gold, dark, null), 1);
      expect(stackSimilarity(gold, dark, 1), lessThan(.95));
      expect(stackSimilarity(gold, gold, 1), 1);
    },
  );
  test(
    'free currency sockets alone are recognized, ambiguous stacks stay unpriced',
    () {
      const width = 944, height = 1152;
      final bytes = Uint8List(width * height * 4);
      final frame = StashFrame(bytes, width, height);
      for (final (x, y, _) in slots) {
        for (final d in [-30, 30]) {
          final start = 4 * ((y + d) * width + x - 22);
          bytes.fillRange(start, start + 44 * 4, 160);
        }
      }
      final icon = Uint8List(32 * 32 * 4);
      for (var i = 0; i < 32 * 32; i++) {
        if (i % 32 < 8 || i % 32 >= 24 || i ~/ 32 < 8 || i ~/ 32 >= 24) {
          continue;
        }
        icon[i * 4] = 150;
        icon[i * 4 + 3] = 255;
      }
      for (final (x, y, _) in slots.skip(slots.length - 2)) {
        for (var i = -28; i < 28; i++) {
          for (var j = -28; j < 28; j++) {
            final k = 4 * ((y + j) * width + x + i);
            final inside = i >= -14 && i < 14 && j >= -14 && j < 14;
            bytes[k] = inside ? 0 : 30;
            bytes[k + 2] = inside ? 155 : 5;
            if ((i == -20 || i == -19) && j >= -22 && j < -12) {
              bytes.fillRange(k, k + 3, 255);
            }
          }
        }
      }
      final ref = iconSignature(icon);
      final read = frame.read({'a': ref})!;
      expect(read.counts, {'a': 2});
      expect(read.positions['a']!.map((p) => p.slot), [49, 50]);
      final ambiguous = frame.read({'a': ref, 'b': ref})!;
      expect(ambiguous.pending, hasLength(2));
      expect(ambiguous.counts, isEmpty);
    },
  );

  test(
    'special tab layouts work with and without a folder and ignore empty cells',
    () {
      const width = 944, height = 1152;
      for (final tab in StashTab.values.where((t) => !t.grid)) {
        for (final dy in [0, 38]) {
          final bytes = Uint8List(width * height * 4);
          final frame = StashFrame(bytes, width, height);
          for (final (index, (x, y, _)) in tab.sockets.indexed) {
            final (w, h) = tab.dimensions(index);
            for (final sign in [-1, 1]) {
              final start =
                  4 * ((y + dy + sign * (h ~/ 2 + 2)) * width + x - w ~/ 2);
              bytes.fillRange(start, start + w * 4, 135);
            }
          }
          expect(frame.specialLayout(), (tab: tab, dy: dy), reason: tab.name);
          final read = frame.read({}, tab: tab, dy: dy)!;
          expect(read.counts, isEmpty);
          expect(read.pending, isEmpty);
        }
      }
    },
  );

  test('one exchange snapshot, partial valuation and sorting', () {
    final summary = StashSummary(
      {'chaos': 25, 'divine': 3, 'exalted': 600, 'unknown': 10, 'extra': 2},
      {'extra': Quote(5, 'chaos', time)},
      rates,
      'divine',
    );
    expect(summary.total, closeTo(6.4, .001));
    expect(summary.items, 640);
    expect(summary.missing, 1);
    expect(summary.rows.map((r) => r.id), [
      'divine',
      'exalted',
      'chaos',
      'extra',
      'unknown',
    ]);
    expect(StashSummary({'divine': 3}, {}, rates, 'chaos').total, 75);
    expect(StashSummary({'chaos': 1}, {}, null, 'divine').total, isNull);
    expect(StashSummary({'chaos': 1}, {}, null, 'chaos').total, 1);
  });

  test('choosing a similar icon adds the pending slot only once', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/snapshot.json');
    final initial = StashSnapshot(time, (
      counts: {'a': 2},
      stackSizes: const <int, int>{},
      positions: const <String, List<StashSlot>>{},
      pending: [
        (slot: 49, count: 3, candidates: ['a', 'b'], width: 1, height: 1),
      ],
    ));
    initial.save(file);
    final restored = StashSnapshot.load(file)!;
    final p = restored.read.pending.single;
    final fixed = restored.correct('a', 3, slot: p).correct('a', 3, slot: p);
    expect(fixed.read.counts, {'a': 5});
    expect(fixed.read.positions['a'], [p.area]);
    expect(fixed.read.pending, isEmpty);
    fixed.correct('a', 7).save(file);
    expect(StashSnapshot.load(file)!.read.counts, {'a': 7});
    file.writeAsStringSync('invalid');
    expect(StashSnapshot.load(file), isNull);
  });

  testWidgets(
    'manual scan, amount correction, replacement and failure keep latest result',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/league.json');
      var reads = 0;
      final highlights = <int?>[];
      var areas = <StashSlot>[];
      final requests = ValueNotifier(0);
      addTearDown(requests.dispose);
      await tester.pumpWidget(
        ExileUi(
          en: false,
          assets: assets,
          switchLanguage: () {},
          child: MaterialApp(
            home: Center(
              child: SizedBox(
                width: 450,
                height: 510,
                child: StashPanel(
                  file: (tab) => tab == StashTab.currency
                      ? file
                      : File('${dir.path}/${tab.name}.json'),
                  scanRequests: requests,
                  highlight: (p, tab) {
                    areas = p;
                    highlights.add(p.firstOrNull?.slot);
                  },
                  onBack: () {},
                  onClose: () {},
                  onDrag: () {},
                  league: 'League',
                  assets: assets,
                  rates: () async => rates,
                  quotes: (items) async => {
                    if (reads == 2)
                      for (final item in items)
                        if (item.id == 'bloodvial-of-rithva')
                          item.id: Quote(2, 'divine', time),
                  },
                  scan: () async {
                    if (++reads == 3) throw StashError.tab;
                    if (reads == 4) {
                      return (
                        tab: StashTab.quad,
                        read: (
                          counts: {'divine': 7},
                          stackSizes: const <int, int>{},
                          positions: const <String, List<StashSlot>>{},
                          pending: <Unresolved>[],
                        ),
                      );
                    }
                    return (
                      tab: StashTab.currency,
                      read: (
                        counts: {'divine': 83, 'chaos': 25},
                        stackSizes: const <int, int>{},
                        positions: {
                          'divine': [
                            (slot: 20, width: 1, height: 1),
                            (slot: 41, width: 1, height: 1),
                          ],
                        },
                        pending: [
                          (
                            slot: 49,
                            width: 1,
                            height: 1,
                            count: 1,
                            candidates: reads == 2
                                ? <String>[]
                                : [
                                    'bloodvial-of-komaki',
                                    'bloodvial-of-eldra',
                                  ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(reads, 0);
      Future<void> scan() async {
        await tester.tap(find.text('Сканировать'));
        await tester.pumpAndSettle();
      }

      requests.value++;
      await tester.pumpAndSettle();
      expect(find.text('≈ 84'), findsOneWidget);
      expect(find.text('Уточнить ›'), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('83').first));
      await tester.pump();
      expect(areas.map((p) => p.slot), [20, 41]);
      await mouse.moveTo(tester.getCenter(find.text('Уточнить ›')));
      await tester.pump();
      expect(highlights.last, 49);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(highlights.last, isNull);
      await tester.tap(find.text('Уточнить ›'));
      await tester.pumpAndSettle();
      expect(highlights.last, 49);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(highlights.last, isNull);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.text('Уточнить ›'));
      await tester.pumpAndSettle();
      expect(highlights.last, 49);
      const choice = 'bloodvial-of-rithva';
      for (final vial in assets.all.where(
        (a) => a.id.startsWith('bloodvial-of-'),
      )) {
        expect(find.text(vial.ru), findsOneWidget);
      }
      await tester.tap(find.text(assets.byId(choice)!.ru).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(highlights.last, isNull);
      await mouse.removePointer();
      expect(find.text('Уточнить ›'), findsNothing);
      expect(StashSnapshot.load(file)!.read.counts[choice], 1);
      await tester.tap(find.text('Диваны'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Хаосы').last);
      await tester.pumpAndSettle();
      expect(find.text('≈ 2100'), findsOneWidget);
      await tester.tap(find.text('Хаосы'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Диваны').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('83').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '10');
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(find.text('≈ 11'), findsOneWidget);
      await scan();
      await tester.tap(find.text('Выбрать ›'));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('stash-search'));
      await tester.enterText(search, 'RITHVA');
      await tester.pumpAndSettle();
      expect(find.text(assets.byId(choice)!.ru), findsOneWidget);
      await tester.enterText(search, 'Ритвы');
      await tester.pumpAndSettle();
      await tester.tap(find.text(assets.byId(choice)!.ru));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(StashSnapshot.load(file)!.read.counts[choice], 1);
      expect(StashSnapshot.load(file)!.read.pending, isEmpty);
      expect(find.text('≈ 86'), findsOneWidget);
      await scan();
      expect(find.text('≈ 86'), findsOneWidget);
      expect(find.textContaining('Вкладка не распознана'), findsOneWidget);
      expect(StashSnapshot.load(file)!.read.counts['divine'], 83);
      await scan();
      expect(find.text('Quad 24×24'), findsOneWidget);
      expect(find.text('≈ 7'), findsOneWidget);
      expect(StashSnapshot.load(file)!.read.counts['divine'], 83);
      expect(
        StashSnapshot.load(
          File('${dir.path}/quad.json'),
          tab: StashTab.quad,
        )!.read.counts,
        {'divine': 7},
      );
      await tester.tap(find.text('Quad 24×24'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Валюта').last);
      await tester.pumpAndSettle();
      expect(find.text('≈ 84'), findsOneWidget);
      expect(reads, 4);
    },
  );
}
