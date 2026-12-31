import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/screens/stash_panel.dart';
import 'package:exile_check/screens/report_bar.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/stash/digits.dart';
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

  List<Uint8List> decodeLabels(List<String> labels) {
    final patches = List.generate(
      labels.first.split(' ').length,
      (_) => Uint8List(56 * 18),
    );
    for (final (y, line) in labels.indexed) {
      for (final (slot, row) in line.split(' ').indexed) {
        for (var x = 0; x < row.length; x++) {
          patches[slot][y * 56 + x] = '.123456789abcdef'.indexOf(row[x]) * 17;
        }
      }
    }
    return patches;
  }

  test('Full HD fragment counts ignore facets and include top-aligned digits', () {
    // Quantised stack labels from the 1080p Fragments tab. Each group
    // starts at the top left of the 56 x 18 patch read by the scanner.
    const labels = [
      '............................... .................................... ................',
      '............................... .................................... ................',
      '................7ea77ab6....... ......2dfb.....9fe5.....1afe2....... ......beeb......',
      '......8e5.......7f87efffc5..... .....9fa9ff...fe8ff6....feaffe...... .....bfa7ff.....',
      '....6ffffe....457c52defffc..... .....37..ff..cf...ff...ff...ff....28 .....69..ff.....',
      '....af..df..6de969..fffffe2...1 .........ff..ff...af6..fa...9f8..cd9 .........fd.....',
      '........9f.1fe9548.4ccbaaa78bca .........ff..ff...3f9.6f7...1fc.2b73 ........ff......',
      '........cf..aaaaa714dcdecdcbdba ........8f9..ff...5f8.df5....cc..577 .......8ff7.....',
      '........fd..6bdcb2.1dcffcccac96 ........ff...7ffffff6.9f9.2..fb..38c .........ff5....',
      '.......ef..3adc52...b9cdbabbb76 .......fc.....1fe.4f7..fd...9f..39df .........afa....',
      '......4f3.1bff8.....a668999a955 ......fa..........de...ff3..ff.3feed .........ef8....',
      '.....5d4...6df6.....98557889943 .....9fffff9.....5f6....ffbff..bfdca ........2ff.....',
      '.....ff413..8e9.....7b86789aa73 .............7b9cf8..d5..8d...affea4 .....2acff1.....',
      '...3.998aa516ed3....7a988999a73 ..............bff7..df3.....3cffda5. .....6d93.......',
      '..13........6bc4....7889aa97763 ...................9f9..1..2dca94... ................',
      '..3745..5899997.....43787797763 ..................8fc1...23a8485.... ................',
      '..347...4788ac6.......32123563. ..............4798ac5..226dd1483.... ................',
      '..333...47679b7.....49a7665542. .............4b9a8551.6d99d5.2...... ................',
    ];
    final patches = decodeLabels(labels);
    expect(patches.map((p) => stackSize(p, fragments: true)), [2, 290, 3]);
    expect(patches.map(stackSize), [2, 290, 3]);
    expect(StashTab.fragments.sockets[19].$3, 'head-of-the-king');
    expect(StashTab.fragments.dimensions(19), (112, 56));
  });

  test('Full HD labels distinguish bright rune art from real digits', () {
    // Rune, compact essence and Orb of Annulment, sampled at 1080p.
    final labels = decodeLabels(const [
      '...................... ........................ ...............36982....',
      '...........1.......... ..............552....... .............49dfffb4...',
      '..........4466........ .............289962..... ............378998adb6..',
      '.........554897653.... ...21........27adb6..... ...........124433238898.',
      '.....8b5.289776777752. ..26658babc6.36adb4..... .....898751.1a7664143672',
      '....7ef9..6876556678b9 ..46337aadf6.a98ab4..... ....5b73663.4f24631334..',
      '......b9..47767656767a ..22..22.7e.1ed88a6...12 ....58..49936f..33763...',
      '......a9..577658757865 ......32.88.afecab6...34 ....59...5b57e....a93...',
      '......98..44554a767984 ......311a13fedeec82.143 .....7bd921227cfa..51...',
      '......98.2455527776665 ....12..79.cfccffeb6..22 .......8fc.....8fe......',
      '......a9..464434764589 .....2.1b41edabefffb41.. .....122bf5.456.df655...',
      '......a9..25346676558b .....1.7b.4daabeffffb61. .....aa6af73bfa.af767...',
      '......aa...23477665558 ....112a7.6a8bdefffeb757 ....5b74be43881.ef488...',
      '......56...23366665434 .....17b..65addeffea658c ....3316d9154..5f82cc...',
      '...........22356665433 .....1a8..53bebaefb647ac .....37a7.13.27b8.6ff4..',
      '.........1321245664442 .....26..1468dedde9338bb .....574..22256415dffa..',
      '.........143.145565443 ..23....6ac656bc7113558a ....355448963..38efffd6.',
      '..........34..44455432 ....12469cc7333551.25544 ...189888aa73.2bffffdca4',
    ]);
    expect(stackSize(labels[0]), 1);
    expect(stackSize(labels[1], compact: true), 7);
    expect(stackSize(labels[2]), 55);
  });

  testWidgets('Full HD keeps Fracturing Orbs separate from Mirrors', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const width = 900, height = 1080;
      final pixels = Uint8List(width * height * 4);
      final frame = StashFrame(pixels, width, height);
      final icons = <String, Uint8List>{};
      // Draw the three sockets independently of the scanner's slot table.
      for (final (x, y, id) in const [
        (355, 264, 'fracturing-orb'),
        (319, 336, 'mirror'),
        (427, 264, 'divine'),
      ]) {
        final codec = await ui.instantiateImageCodec(
          File(assets.byId(id)!.asset).readAsBytesSync(),
          targetWidth: 32,
          targetHeight: 32,
        );
        final image = (await codec.getNextFrame()).image;
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        image.dispose();
        codec.dispose();
        final rgba = Uint8List.sublistView(data!);
        icons[id] = iconSignature(rgba);
        final cx = (x * frame.scale).round(), cy = (y * frame.scale).round();
        for (var j = 0; j < 52; j++) {
          for (var i = 0; i < 52; i++) {
            final at = 4 * ((cy - 26 + j) * width + cx - 26 + i);
            final src = 4 * ((j * 32 ~/ 52) * 32 + i * 32 ~/ 52);
            final alpha = i < 17 && j < 18 ? 0 : rgba[src + 3];
            for (var c = 0; c < 3; c++) {
              pixels[at + c] =
                  (rgba[src + 2 - c] * alpha +
                      (c == 0 ? 30 : 5) * (255 - alpha)) ~/
                  255;
            }
          }
        }
        // One mirror, eleven orbs in each of the other two sockets.
        for (final dx in [-21, if (id != 'mirror') -15]) {
          for (var j = 0; j < 10; j++) {
            final at = 4 * ((cy - 21 + j) * width + cx + dx);
            pixels.fillRange(at + (j == 1 ? 0 : 8), at + 16, 255);
          }
        }
      }
      final read = frame.read(icons);
      expect(read?.counts, {'fracturing-orb': 11, 'mirror': 1, 'divine': 11});
      expect(read?.positions['fracturing-orb']?.single.slot, 19);
      expect(read?.positions['mirror']?.single.slot, 25);
    });
  });

  test('small rune labels reject a bright facet but keep two real digits', () {
    final labels = decodeLabels(const [
      '..................... ..............',
      '..................... ..............',
      '..........2.....342.. .....fff...fff',
      '.....aab7..441259a6.. ....ffff..ffff',
      '....9f27eb.476653.... ......ff....ff',
      '.....1..df.7bab94.... ......ff....ff',
      '........99.69aec8544. ......ff....ff',
      '.......9a...26da7895. ......ff....ff',
      '.......bf8..17a64673. ......ff....ff',
      '.....114cf...378874.. ......ff....ff',
      '....47729f51148ca6211 ......ff....ff',
      '...4ab929f4357ac83144 ......ff....ff',
      '...8ea.1df.49a7...377 ..............',
      '..2..27dc3.4a93..3678 ..............',
      '..4..144224763..25778 ..............',
    ]);
    expect(
      labels.map((p) => stackSize(p, lowResolution: true, brightArt: true)),
      [3, 11],
    );
  });

  test('fixed slots map to bundled trade assets', () {
    for (final tab in StashTab.values.where((t) => !t.grid)) {
      final centers = <(int, int)>{};
      for (final (x, y, id) in tab.sockets) {
        expect(centers.add((x, y)), isTrue, reason: tab.name);
        if (id != null) expect(assets.byId(id), isNotNull, reason: id);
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

  test('fixed rune slots identify stacks without an icon index', () {
    const width = 944, height = 1152;
    for (final (tab, expected) in [
      (
        StashTab.runes2,
        {
          17: 'ancient-rune-of-splinters',
          18: 'ancient-rune-of-dueling',
          30: 'ancient-rune-of-extraction',
          31: 'ancient-rune-of-blades',
        },
      ),
      (StashTab.idols, {8: 'stag-idol', 9: 'rabbit-idol', 10: 'fox-idol'}),
    ]) {
      for (final dy in [0, 38]) {
        final bytes = Uint8List(width * height * 4);
        final frame = StashFrame(bytes, width, height);
        for (final (index, (x, y, _)) in tab.sockets.indexed) {
          for (final d in [-30, 30]) {
            final start = 4 * ((y + dy + d) * width + x - 22);
            bytes.fillRange(start, start + 44 * 4, 160);
          }
          if (!expected.containsKey(index)) continue;
          for (var j = -28; j < 28; j++) {
            for (var i = -28; i < 28; i++) {
              final at = 4 * ((y + dy + j) * width + x + i);
              bytes[at] = 30;
              if (j >= -22 &&
                  j < -12 &&
                  i >= -22 &&
                  i < -18 &&
                  (i >= -20 || j == -21)) {
                bytes.fillRange(at, at + 3, 255);
              }
            }
          }
        }
        final capture = StashCapture(frame, (
          window: 1,
          width: 2048,
          height: height,
        ));
        expect(capture.tab, tab);
        expect(capture.needsIcons, isFalse);
        final read = frame.read({}, tab: tab, dy: dy)!;
        expect(read.pending, isEmpty);
        expect(read.counts, {for (final id in expected.values) id: 1});
        for (final entry in expected.entries) {
          expect(read.positions[entry.value]!.single.slot, entry.key);
        }
      }
    }
  });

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
      final scanReport = tester
          .widget<ReportBar>(find.byType(ReportBar))
          .report();
      expect(scanReport.tab, 'currency');
      expect(scanReport.description, contains('slots=49'));
      expect(find.text('Отправить отчёт об ошибке'), findsOneWidget);
      expect(scanReport.recognition!['pending'].first['slot'], 49);
      expect(scanReport.description, isNot(contains('divine')));
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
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
      final review = tester.widget<ReportBar>(find.byType(ReportBar)).report();
      expect(review.recognition!['activeSlot'], 49);
      expect(
        review.recognition!['reviewed'].single['suggested'],
        contains(choice),
      );
      for (final vial in assets.all.where(
        (a) => a.id.startsWith('bloodvial-of-'),
      )) {
        expect(find.text(vial.ru), findsOneWidget);
      }
      await tester.tap(find.text(assets.byId(choice)!.ru).last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReportBar>(find.byType(ReportBar))
            .report()
            .recognition!['reviewed']
            .single['picked'],
        choice,
      );
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReportBar>(find.byType(ReportBar))
            .report()
            .recognition!['reviewed']
            .single['selected'],
        choice,
      );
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
      expect(find.textContaining('Прошлый скан'), findsOneWidget);
      final failedReport = tester
          .widget<ReportBar>(find.byType(ReportBar))
          .report();
      expect(failedReport.error, 'tab');
      expect(failedReport.recognition, isNull);
      expect(find.text('Отправить отчёт об ошибке'), findsOneWidget);
      expect(failedReport.tab, isNull);
      expect(failedReport.description, isNot(contains('slots=')));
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
