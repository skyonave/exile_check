import 'dart:async';
import 'dart:io';

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/stash/live_offers.dart';
import 'package:exile_check/stash/offer_overlay.dart';
import 'package:exile_check/stash/quad.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/scanner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  const viewport = (window: 42, width: 2048, height: 1151);
  final time = DateTime(2026);
  final quote = {'chaos': Quote(2, 'exalted', time)};
  const poll = Duration(milliseconds: 800);

  late LiveOffers live;
  late int scans, reads, clears, roll;
  late List<OfferPrices> pages;
  late StashTab? tab;
  late bool visible;
  Completer<Map<String, Quote>>? waiting;

  setUp(() {
    scans = reads = clears = 0;
    roll = 1;
    pages = [];
    tab = StashTab.favours;
    visible = false;
    waiting = null;
    live = LiveOffers(
      scan: (enabled, previous) async {
        scans++;
        final current = tab;
        if (current == null || !enabled.contains(current)) return null;
        final changed =
            previous?.tab != current || previous?.samples.first != roll;
        return (
          signature: (
            viewport: viewport,
            tab: current,
            samples: Uint8List.fromList([roll]),
          ),
          capture: changed
              ? StashCapture(
                  StashFrame(Uint8List(0), 0, 0),
                  viewport,
                  detected: QuadLayout(309, 150, tab: current),
                )
              : null,
        );
      },
      catalog: () async => assets,
      read: (capture, assets) async {
        reads++;
        return (
          counts: {'chaos': roll},
          pending: <Unresolved>[],
          positions: <String, List<StashSlot>>{},
        );
      },
      quote: (items) async => waiting == null ? quote : await waiting!.future,
      rates: () async =>
          DivineRates({'exalted': 100, 'chaos': 10, 'divine': 1}, time),
      league: () => 'League',
      visible: () async => visible,
      clear: () async {
        visible = false;
        clears++;
      },
      paint: (page, current) async {
        expectSync(current(), isTrue);
        visible = true;
        pages.add(page);
      },
    );
  });

  testWidgets(
    'automatic offers are opt-in and independent, refresh on reroll and clear on loss of focus',
    (tester) async {
      await tester.pump(poll);
      expect(scans, 0);
      live.configure(ritual: false, vendor: true, currency: 'exalted');
      await tester.pump();
      expect(reads, 0);
      tab = StashTab.vendor;
      await tester.pump(poll);
      expect(pages.single.tab, StashTab.vendor);
      await tester.pump(poll);
      expect(reads, 1);
      roll = 3;
      await tester.pump(poll);
      expect(pages.last.rows.single.value, 6);
      expect(clears, 1);
      tab = StashTab.favours;
      await tester.pump(poll);
      expect(visible, isFalse);
      live.configure(ritual: true, vendor: false, currency: 'divine');
      await tester.pump();
      expect(pages.last.tab, StashTab.favours);
      expect(pages.last.rows.single.value, closeTo(.3, .0001));
      visible = false; // native window was dismissed between polls
      await tester.pump(poll);
      expect(visible, isTrue);
      tab = null;
      await tester.pump(poll);
      expect(visible, isFalse);
      live.configure(ritual: false, vendor: false, currency: 'exalted');
      final before = scans;
      await tester.pump(const Duration(seconds: 3));
      expect(scans, before);
      live.dispose();
    },
  );

  testWidgets('late quotes cannot overwrite a reroll or a disabled overlay', (
    tester,
  ) async {
    final old = waiting = Completer();
    live.configure(ritual: true, vendor: true, currency: 'exalted');
    await tester.pump();
    expect(reads, 1);
    waiting = null;
    roll = 4;
    await tester.pump(poll);
    old.complete(quote);
    await tester.pump();
    expect(pages.single.rows.single.value, 8);
    final late = waiting = Completer();
    tab = StashTab.vendor;
    await tester.pump(poll);
    expect(visible, isFalse);
    live.configure(ritual: false, vendor: false, currency: 'exalted');
    late.complete(quote);
    await tester.pump();
    expect(pages, hasLength(1));
    live.dispose();
  });

  testWidgets(
    'offer bitmap fits to the right of the grid and respects cancellation',
    (tester) async {
      const channel = MethodChannel('exile_check/offers');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.arguments as List);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(() async {
        final OfferPrices page = (
          viewport: viewport,
          tab: StashTab.vendor,
          assets: assets,
          currency: 'exalted',
          stale: false,
          pending: 1,
          rows: [(id: 'chaos', quantity: 2, unit: 2, value: 4)],
        );
        await OfferOverlay.paint(page, () => false, true);
        expect(calls, isEmpty);
        await OfferOverlay.paint(page, () => true, false);
      });
      final args = calls.single;
      expect(args.first, 42);
      expect(args[1], greaterThan(1024));
      expect(args[1] + args[3], lessThan(1340));
      expect((args[5] as Uint8List).length, args[3] * args[4] * 4);
      expect(args.sublist(6), [2048, 1151]);
    },
  );
}
