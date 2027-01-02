import 'dart:async';
import 'dart:io';

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/stash/live_offers.dart';
import 'package:exile_check/stash/inventory_overlay.dart';
import 'package:exile_check/stash/offer_overlay.dart';
import 'package:exile_check/stash/quad.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/scanner.dart';
import 'package:exile_check/services/bug_report.dart';
import 'package:exile_check/services/diagnostics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  const viewport = (window: 42, width: 2048, height: 1151);
  final time = DateTime(2026);
  final quote = {'vaal': Quote(2, 'exalted', time)};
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
        if (capture.tab == StashTab.inventory) capture.inventoryPositions = 7;
        return (
          counts: {'vaal': roll},
          pending: <Unresolved>[],
          positions: {
            'vaal': [(slot: 5, width: 1, height: 1)],
          },
          stackSizes: {5: roll},
        );
      },
      quote: (items) async => waiting == null ? quote : await waiting!.future,
      rates: () async =>
          DivineRates({'exalted': 20, 'chaos': 10, 'divine': 1}, time),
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

  test('inventory counts repeated divine stacks by position', () {
    final rows = priceOffers(
      (
        counts: {'divine': 27},
        stackSizes: {11: 10, 23: 10, 35: 7},
        positions: {
          'divine': [
            for (final slot in [11, 23, 35]) (slot: slot, width: 1, height: 1),
          ],
        },
        pending: <Unresolved>[],
      ),
      {},
      null,
      'divine',
      0,
    );
    expect(inventorySummary(rows), (total: 27, priced: 3));
  });

  testWidgets(
    'inventory totals stacks, skips unpriced items and clears on disable',
    (tester) async {
      tab = StashTab.inventory;
      roll = 3;
      live.configureInventory(true, 'exalted');
      await tester.pump();
      addTearDown(live.dispose);
      final page = pages.single;
      expect(page.tab, StashTab.inventory);
      expect(page.minimum, 0);
      expect(inventorySummary(page.rows), (total: 6, priced: 1));
      expect(inventoryCountLabel(page, 1, false), 'Оценено 1 · Без цены 6');
      live.configureInventory(true, 'divine');
      await tester.pump();
      expect(pages.last.pending, 6);
      roll++;
      waiting = Completer();
      await tester.pump(poll);
      expect(visible, isFalse);
      waiting!.complete({});
      await tester.pump();
      expect(inventorySummary(pages.last.rows), (total: null, priced: 0));
      expect(inventoryCountLabel(pages.last, 0, true), 'Priced 0 · Unpriced 7');
      live.configureInventory(false, 'exalted');
      expect(visible, isFalse);
      final stopped = scans;
      await tester.pump(poll);
      expect(scans, stopped);
      live.dispose();
    },
  );

  testWidgets(
    'inventory bitmap fits between gold and mana and has no click targets',
    (tester) async {
      const channel = MethodChannel('exile_check/inventory');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.arguments as List);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tab = StashTab.inventory;
      live.configureInventory(true, 'exalted');
      await tester.pump();
      live.dispose();
      await tester.runAsync(() async {
        final page = pages.single;
        await InventoryOverlay.paint(page, () => false, true);
        expect(calls, isEmpty);
        await InventoryOverlay.paint(page, () => true, false);
      });
      final args = calls.single;
      expect(args, hasLength(8));
      expect(args[1], viewport.width - 572);
      expect(args[2], 927);
      expect(args[3], inInclusiveRange(100, 320));
      expect(args[4], 27);
      expect(args[5], hasLength(args[3] * args[4] * 4));
    },
  );

  testWidgets('overlay report is tied to one active page and deduplicated', (
    tester,
  ) async {
    live.configure(ritual: true, vendor: false, currency: 'exalted');
    await tester.pump();
    addTearDown(live.dispose);
    final id = live.reportId;
    expect(id, greaterThan(0));
    var sent = 0;
    final log = Diagnostics(File('test/fixtures/missing-log-exile-test'));
    Future<ReportReceipt> deliver(BugReport report, bool en) async {
      sent++;
      expect(report.category, 'ritual');
      expect(report.recognition!['positions'].single['slot'], 5);
      expect(report.recognition!['counts'], {'vaal': 1});
      return (id: 'abcdef12-0000-4000-8000-0123456789ab', expiresAt: time);
    }

    await tester.runAsync(() async {
      await live.report(id - 1, false, send: deliver, journal: log);
      expect(sent, 0);
      await Future.wait([
        for (var i = 0; i < 2; i++)
          live.report(id, false, send: deliver, journal: log),
      ]);
      await live.report(id, false, send: deliver, journal: log);
      expect(sent, 1);
      expect(live.reportStatus, 'EC-abcdef12');
    });
    roll++;
    await tester.pump(poll);
    expect(live.reportId, isNot(id));
    expect(live.reportStatus, isEmpty);
    live.dispose();
  });
  test(
    'Ritual rounds only the displayed total, leaving vendor prices intact',
    () {
      final rows = priceOffers(
        (
          counts: {'vaal': 3},
          pending: <Unresolved>[],
          positions: {
            'vaal': [(slot: 0, width: 1, height: 1)],
          },
          stackSizes: {0: 3},
        ),
        {'vaal': Quote(3.33, 'chaos', time)},
        null,
        'chaos',
        10,
      );
      expect(rows.single.valuable, isFalse);
      expect(offerPrice(StashTab.favours, rows.single.value), '10');
      expect(offerPrice(StashTab.favours, 2.716), '2,7');
      expect(offerPrice(StashTab.favours, .0047), '<0,1');
      expect(offerPrice(StashTab.favours, null), '—');
      expect(offerPrice(StashTab.vendor, .0047), '0,0047');
    },
  );

  testWidgets('overlay currency buttons reprice the same lots in place', (
    tester,
  ) async {
    void select(String currency) => live.configure(
      ritual: true,
      vendor: false,
      currency: currency,
      minimum: 1,
    );
    select('exalted');
    await tester.pump();
    OfferOverlay.onCurrency(select);
    addTearDown(() => OfferOverlay.onCurrency(null));
    for (final (index, currency, value) in [
      (0, 'divine', .1),
      (1, 'chaos', 1.0),
      (2, 'exalted', 2.0),
    ]) {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'exile_check/offers',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('currency', index),
        ),
        null,
      );
      await tester.pump();
      expect(pages.last.currency, currency);
      expect(pages.last.rows.single.value, value);
      expect(pages.last.rows.single.valuable, isTrue);
    }
    expect(scans, 1);
    expect(reads, 1);
    expect(clears, 0);
    live.dispose();
  });

  testWidgets(
    'menu hides automatic scans and resumes with the chosen independent threshold',
    (tester) async {
      live.configure(ritual: true, vendor: false, currency: 'exalted');
      await tester.pump();
      expect(pages.single.rows.single.valuable, isFalse);
      live.pause(true);
      expect(visible, isFalse);
      final before = scans;
      live.configure(
        ritual: true,
        vendor: false,
        currency: 'divine',
        minimum: 1.5,
        minimumCurrency: 'exalted',
      );
      await tester.pump(poll);
      expect(scans, before);
      live.pause(false);
      await tester.pump();
      expect(pages.last.rows.single.value, .1);
      expect(pages.last.rows.single.valuable, isTrue);
      expect(pages.last.minimumCurrency, 'exalted');
      live.configure(
        ritual: true,
        vendor: false,
        currency: 'divine',
        minimumCurrency: 'chaos',
      );
      await tester.pump();
      expect(pages.last.rows.single.valuable, isFalse);
      live.dispose();
    },
  );

  test(
    'threshold applies to each offer in Chaos regardless of display currency',
    () {
      final rates = DivineRates({
        'exalted': 200,
        'chaos': 20,
        'divine': 1,
      }, time);
      final StashRead read = (
        counts: {'vaal': 11},
        pending: [],
        positions: {
          'vaal': [
            (slot: 2, width: 1, height: 1),
            (slot: 3, width: 1, height: 1),
            (slot: 9, width: 1, height: 1),
          ],
        },
        stackSizes: {2: 3, 3: 3, 9: 5},
      );
      final prices = {'vaal': Quote(.1, 'divine', time)};
      expect(live.minimum, 10);
      for (final (currency, value) in [
        ('divine', .5),
        ('chaos', 10),
        ('exalted', 100),
      ]) {
        final rows = priceOffers(
          read,
          prices,
          rates,
          currency,
          live.minimum,
        );
        expect(rows.first.value, value);
        expect(rows.where((r) => r.valuable).single.area.slot, 9);
      }
      expect(
        priceOffers(read, prices, rates, 'divine', 0).any((r) => r.valuable),
        isFalse,
      );
      expect(
        priceOffers(read, prices, rates, 'divine', 6).every((r) => r.valuable),
        isTrue,
      );
      expect(
        priceOffers(read, prices, null, 'divine', 10).any((r) => r.valuable),
        isFalse,
      );
      expect(
        priceOffers(read, {}, rates, 'chaos', 10).any((r) => r.valuable),
        isFalse,
      );
    },
  );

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
      expect(clears, 0);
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

  testWidgets('Ritual replaces prices in place and skips identical results', (
    tester,
  ) async {
    live.configure(ritual: true, vendor: false, currency: 'exalted');
    await tester.pump();
    expect(pages.single.rows.single.value, 2);
    final next = waiting = Completer();
    roll = 2;
    await tester.pump(poll);
    expect(visible, isTrue);
    expect(pages, hasLength(1));
    next.complete(quote);
    await tester.pump();
    expect(pages.last.rows.single.value, 4);
    // Two changes before the first quote resolves, back to the same offers.
    final outdated = waiting = Completer();
    roll = 3;
    await tester.pump(poll);
    roll = 2;
    waiting = null;
    await tester.pump(poll);
    outdated.complete(quote);
    await tester.pump();
    expect(pages, hasLength(2));
    expect(clears, 0);
    live.dispose();
  });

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

  testWidgets('pending prices cannot reopen a dismissed native window', (
    tester,
  ) async {
    live.configure(ritual: true, vendor: false, currency: 'exalted');
    await tester.pump();
    final pending = waiting = Completer();
    roll = 2;
    await tester.pump(poll);
    visible = false;
    tab = null;
    await tester.pump(poll);
    pending.complete(quote);
    await tester.pump();
    expect(visible, isFalse);
    expect(pages, hasLength(1));
    live.dispose();
  });

  testWidgets(
    'offer bitmap fits to the right of the grid and respects cancellation',
    (tester) async {
      const channel = MethodChannel('exile_check/offers');
      const marks = MethodChannel('exile_check/offer_marks');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <List>[];
      final frames = <MethodCall>[];
      messenger.setMockMethodCallHandler(marks, (call) async {
        frames.add(call);
        return call.method == 'paint' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(marks, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'clear') return null;
        calls.add(call.arguments as List);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(() async {
        final OfferPrices page = (
          viewport: viewport,
          tab: StashTab.favours,
          dx: 309,
          dy: 150,
          assets: assets,
          currency: 'exalted',
          stale: false,
          pending: 1,
          minimum: 10,
          minimumCurrency: 'chaos',
          rows: [
            (
              id: 'chaos',
              quantity: 10,
              value: 100,
              area: (slot: 86, width: 2, height: 1),
              valuable: true,
            ),
            (
              id: 'chaos',
              quantity: 1,
              value: 10,
              area: (slot: 98, width: 1, height: 1),
              valuable: false,
            ),
          ],
        );
        await OfferOverlay.paint(page, () => false, true);
        expect(calls, isEmpty);
        expect(frames, isEmpty);
        await OfferOverlay.paint(page, () => true, false, reportId: 37);
      });
      final border = frames.single.arguments as List;
      expect(border.sublist(0, 5), [42, 439, 677, 112, 56]);
      final pixels = border[5] as Uint8List;
      expect(pixels[3], 255);
      expect(pixels[4 * (28 * 112 + 56) + 3], 0);
      final args = calls.single;
      expect(args.first, 42);
      expect(args[1], greaterThan(1024));
      expect(args[1] + args[3], lessThan(1340));
      expect((args[5] as Uint8List).length, args[3] * args[4] * 4);
      expect(args.sublist(6, 12), [2048, 1151, 108, 6, 171, 32]);
      expect(args[12] + args[14], lessThanOrEqualTo(args[3]));
      expect(args[13] + args[15], lessThanOrEqualTo(args[4]));
      expect(args[16], 37);
      await OfferOverlay.clear();
      expect(frames.last.method, 'clear');
    },
  );
}
