import 'dart:async';
import 'dart:io';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/expedition/expedition.dart';
import 'package:exile_check/expedition/ocr.dart';
import 'package:exile_check/expedition/price_overlay.dart';
import 'package:exile_check/expedition/rewards.dart';
import 'package:exile_check/expedition/scanner.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/screens/settings_panel.dart';
import 'package:exile_check/screens/report_bar.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/services/shortcut.dart';
import 'package:exile_check/services/bug_report.dart';
import 'package:exile_check/services/diagnostics.dart';
import 'package:exile_check/services/report_image.dart';
import 'package:exile_check/services/update_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  final reader = RewardReader(assets);
  final time = DateTime.utc(2026, 12, 26);
  final fx = DivineRates({'divine': 1, 'exalted': 300, 'chaos': 25}, time);

  test(
    'book rounds totals only and never displays a positive price as zero',
    () {
      expect(overlayAmount(.0893), '0,1');
      expect(overlayAmount(.0047), '<0,1');
      expect(overlayAmount(.05), '0,1');
      expect(overlayAmount(9.74), '9,7');
      expect(overlayAmount(9.75), '9,8');
      expect(overlayAmount(9.99), '10');
      final lines = [
        (y: 224, rewards: reader.read(['Сфера удачи (3)'])),
      ];
      final tags = priceRewards(
        lines,
        {'chance': Quote(.04, 'divine', time)},
        null,
        'divine',
      );
      expect(tags.single.total, closeTo(.12, .00001));
      expect(overlayAmount(tags.single.total), '0,1');
    },
  );

  test('Katla’s Gloom survives mixed alphabets and damaged OCR counts', () {
    for (final labels in [
      ['Мрачность Катлы (1)'],
      ["Mpa'4HocTb KaTnbl (1)", 'Мрачность Катлы (1)'],
      ['tv1paqt40cTb Karnbl (1)', 'Мрачность Катлы (Л)'],
      ["1x Katla's Gloom"],
      ['Мpaчнocть Kaтлы (Л)'],
      ['Мрачность Катлы О)'],
      ['Мрачность Катлы (I)'],
      ['VpaAHOCTb KaTßbl (1)', 'Мрачность КЕТЛЫ (1)'],
      ['lx MpaClHOCTb KaTßbl', '1х Мрачность Катяы'],
      ['lx (atlas Gloom', 'Лх katlas Gloom'],
    ]) {
      final reward = reader.read(labels).single;
      expect(reward.asset.id, 'katlas-gloom');
      expect(reward.count, 1);
    }
    expect(reader.read(['Мрачность Катлы (0)']), isEmpty);
    expect(
      reader.read(['Мрачность Катлы (2)', 'Мрачность Катлы (3)']),
      isEmpty,
    );
  });

  test('book separates levelled flux from skills and unquantified piles', () {
    final page = parsePage((
      window: 1,
      data:
          '22 577 1151\n'
          '140\t0 [ Чародейский расплав (Уровень 18) (2)\n'
          '190\t0 Уровень умения 12: Пример\n'
          '240\tумения 12: Пример\n'
          '290\tГруда веризия',
    ), reader);
    expect(page.skippedGems, 2);
    expect(page.verisiumPiles, 1);
    final flux = page.lines.single.rewards.single;
    expect(flux.asset.id, 'thaumaturgic-flux-18');
    expect(flux.count, 2);
    expect(
      reader.read(['# Thaumaturgic Flux (Level 19) (1)']).single.asset.id,
      'thaumaturgic-flux-19',
    );
    expect(reader.read(['Thaumaturgic Flux (Level 99) (1)']), isEmpty);
    expect(reader.read(['Verisium Pile']), isEmpty);
    expect(reader.read(['Verisium (23)']).single.count, 23);
  });

  test('Russian runic combinations with counts after the name', () {
    final page = parsePage((
      window: 1,
      data:
          '2298868337 577 1151\n'
          '183\t3KcnaHCL4BHblV1 cnnag (1)\tЭкспансивный сплав О)\n'
          '235\tCreKOJ1bHafi Macca (2)\tСтекольная масса (2)\n'
          '285\tC•epa uapeh (3)\tСфера царей (3)\n'
          '336\tCcbepa B03BblURHMfi (2)\tСфера возвышения (2)',
    ), reader);
    expect(page.lines.map((l) => l.y), [183, 235, 285, 336]);
    expect(page.lines.map((l) => l.rewards.single.asset.id), [
      'expansive-alloy',
      'bauble',
      'regal',
      'exalted',
    ]);
    expect(page.lines.map((l) => l.rewards.single.count), [1, 2, 3, 2]);
    expect(reader.read(['Экспансивный сплав (1)']).single.count, 1);
    expect(reader.read(['Экспансивный сплав О)']), isEmpty);
    expect(reader.read(['Сфера царей ( З )']).single.count, 3);
    expect(reader.read(['Regal Orb (2)', 'Сфера царей (3)']), isEmpty);
    expect(reader.read(['Regal Orb (0)']), isEmpty);
    expect(reader.read(['Regal Orb (3), Unknown']), isEmpty);
    expect(reader.read(['Unknown, 2x Divine Orb']), isEmpty);
    expect(
      reader.read(['Regal Orb (12), Divine Orb (2)']).map((r) => r.count),
      [12, 2],
    );
    expect(
      reader
          .read(['Неогранённый камень умения (уровень 20) (2)'])
          .single
          .asset
          .id,
      'uncut-skill-gem-20',
    );
  });

  testWidgets(
    'all six prices render even when the currency WebP is unavailable',
    (tester) async {
      final page = parsePage((
        window: 1,
        data:
            '42 635 1440\n'
            '197\tБольшая сфера царей (3)\n'
            '298\tБольшая сфера хаоса (3)\n'
            '399\tБольшая сфера возвышения (3)\n'
            '454\tБольшая сфера хаоса (1)\n'
            '513\tБольшая сфера возвышения (1)\n'
            '572\tБольшая сфера царей (1)',
      ), reader);
      final tags = priceRewards(
        page.lines,
        {
          'greater-regal-orb': Quote(1, 'divine', time),
          'greater-chaos-orb': Quote(2, 'divine', time),
          'greater-exalted-orb': Quote(3, 'divine', time),
        },
        null,
        'divine',
      );
      expect(tags.map((t) => t.total), [3, 6, 9, 2, 3, 1]);
      const channel = MethodChannel('exile_check/expedition');
      final messenger = tester.binding.defaultBinaryMessenger;
      final frames = <List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'paint');
        frames.add(call.arguments as List);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final missing = TradeAssets.fromJson(
        '{"divine":{"en":"Divine Orb","ru":"Божественная сфера","asset":"missing-test-icon.webp","group":"Currency"}}',
      );
      await tester.runAsync(() async {
        for (final overlay in [PriceOverlay(missing), PriceOverlay(assets)]) {
          await overlay.paint(page, tags, 'divine', () => true);
          await overlay.paint(page, tags, 'divine', () => false);
        }
      });
      expect(frames, hasLength(2));
      for (final args in frames) {
        final top = args[2] as int, width = args[3] as int;
        final pixels = args[5] as Uint8List;
        for (final tag in tags) {
          final start = (tag.y - top) * width * 4;
          expect(pixels[start + (width ~/ 2) * 4 + 3], greaterThan(0));
        }
      }
      expect(
        frames.first[5],
        isNot(orderedEquals(frames.last[5] as Uint8List)),
      );
    },
  );

  test('wrapped rune rows price only named rewards, preserving duplicates', () {
    final page = parsePage((
      window: 1,
      data:
          '129870168 577 1151\n'
          '224\tСфера удачл (3)\n'
          '312\tОчень редкий уникальный предмет\n'
          '397\tСфера удачи (2)\n'
          '445\tРедкий уникальный предмет\n'
          '494\tCc>epa yaaHL4 (1)\tСфера удачи (Л)\n'
          '545\tУникальный шлем',
    ), reader);
    expect(page.lines.map((l) => l.y), [224, 397, 494]);
    expect(page.lines.map((l) => l.rewards.single.count), [3, 2, 1]);
    final prices = priceRewards(
      page.lines,
      {'chance': Quote(2, 'chaos', time)},
      null,
      'chaos',
    );
    expect(prices.map((p) => p.total), [6, 4, 2]);
  });

  test('RU/EN strips, OCR alternatives, quantities and ambiguous results', () {
    final page = parsePage((
      window: 1,
      data:
          "422001531 718 1045\n283\tlx Cadigan's Epiphany\t1х Cadigan's Epjphany\n386\tlx Astrid's Creativity\t1х Astrid's Creatjvity\n499\tlx Aldur's Saga\t1х Aldur's Saga",
    ), reader);
    expect(page.edge, 718);
    expect(page.lines.map((l) => l.y), [283, 386, 499]);
    expect(page.lines.map((l) => l.rewards.single.asset.id), [
      'cadigans-epiphany',
      'astrids-creativity',
      'aldurs-saga',
    ]);
    expect(
      reader.read(['1х Наследие Альдура']).single.asset.id,
      'aldurs-legacy',
    );
    expect(
      reader
          .read(['rx Greater Chaos Orb', '7х Greacer Chaos 0rb'])
          .single
          .count,
      1,
    );
    expect(
      reader.read(['1x Greater Chaos Orb', '7x Greater Chaos Orb']),
      isEmpty,
    );
    expect(reader.read(['2× Большая сфера хаоса']).single.count, 2);
    expect(
      reader
          .read(['3x BomecTBeHH?14 c(bepa', 'зх Божественная сфера'])
          .single
          .count,
      3,
    );
    expect(
      reader.read(['Tx Greater Regal Orb']).single.asset.id,
      'greater-regal-orb',
    );
    expect(
      reader.read(['lx Greater Exalted Ort']).single.asset.id,
      'greater-exalted-orb',
    );
    expect(reader.read(['1x Unique Helmet']), isEmpty);
    expect(reader.read(['0x Divine Orb']), isEmpty);
    expect(reader.read(['1x Неогранённый камень умения']), isEmpty);
    expect(
      reader
          .read(['1x Неогранённый камень умения (уровень 20)'])
          .single
          .asset
          .id,
      'uncut-skill-gem-20',
    );
    expect(reader.read(['1x Aldurs Legaey']).single.asset.id, 'aldurs-legacy');
  });
  test(
    'quotes visible categories through the shared league cache, no partial prices',
    () async {
      final dir = Directory.systemTemp.createTempSync('expedition-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final calls = <String>[];
      var now = time;
      final ninja = Ninja(
        MarketCache(
          (uri, {body, etag}) async {
            expect(uri.host, 'poe.ninja');
            expect(body, isNull);
            final type = uri.queryParameters['type']!;
            calls.add(type);
            return Reply({
              'core': {
                'primary': 'divine',
                'rates': {'exalted': 300, 'chaos': 25},
              },
              'lines': [
                if (type == 'Currency')
                  {'id': 'greater-regal-orb', 'primaryValue': .05},
                if (type == 'Runes')
                  {'id': 'aldurs-legacy', 'primaryValue': 150},
                if (type == 'Runes')
                  {'id': 'katlas-gloom', 'primaryValue': .388},
              ],
            });
          },
          clock: () => now,
          directory: dir,
        ),
      );
      final rewards = reader.read(['2x Greater Regal Orb, 1x Divine Orb']);
      final katla = reader.read(['Мрачность Катлы (1)']);
      final items = [
        ...rewards.map((r) => r.asset),
        assets.byId('aldurs-legacy')!,
        katla.single.asset,
      ];
      await ninja.rates('Test');
      final quotes = await ninja.rewards(items, 'Test');
      expect(quotes['aldurs-legacy']!.value, 150);
      final rune = priceRewards(
        [(y: 224, rewards: katla)],
        quotes,
        fx,
        'chaos',
      );
      expect(overlayAmount(rune.single.total), '9,7');
      final lines = [(y: 250, rewards: rewards)];
      expect(priceRewards(lines, quotes, fx, 'exalted').single.total, 330);
      expect(priceRewards(lines, quotes, fx, 'chaos').single.total, 27.5);
      expect(priceRewards(lines, quotes, null, 'exalted'), isEmpty);
      quotes.remove('divine');
      expect(priceRewards(lines, quotes, fx, 'divine'), isEmpty);
      await ninja.rewards(items, 'Test');
      expect(calls, ['Currency', 'Runes']);
      now = now.add(const Duration(hours: 4));
      await ninja.rewards(items, 'Test');
      expect(calls, hasLength(4));
      await ninja.rewards(items, 'Another');
      expect(calls, hasLength(6));
    },
  );

  late Expedition exp;
  var scans = 0, lookups = 0, shown = 0, cleared = 0;
  num? lastPrice;
  Scan? frame;
  ReportCrop? crop;
  final buttons = <(int, String)>[];
  int? visibleId;
  final events = <String>[];
  bool noFrame = false, failDisplay = false;
  var languageMask = 3;
  late Completer<int> installer;
  final requests = <OcrLanguage>[];
  Completer<Map<String, Quote>>? pending;
  setUp(() {
    scans = lookups = shown = cleared = 0;
    pending = null;
    noFrame = false;
    failDisplay = false;
    languageMask = 3;
    requests.clear();
    events.clear();
    crop = null;
    visibleId = null;
    buttons.clear();
    frame = (window: 1, data: '55 541 1080\n243\t2x Divine Orb');
    exp = Expedition(
      assets: assets,
      ocr: OcrSetup(
        detect: () async => languageMask,
        install: (language) {
          requests.add(language);
          return installer.future;
        },
      ),
      league: () => 'Standard',
      log: events.add,
      scan: (prev) async {
        scans++;
        if (languageMask == 0) throw MissingOcr();
        if (noFrame) throw MissingFrame();
        if (frame?.data.startsWith('$prev ') == true) {
          return (scan: (window: frame!.window, data: 'same'), crop: null);
        }
        return frame == null ? null : (scan: frame!, crop: crop);
      },
      showReport: (page, width, id, status, current) async {
        if (!current()) return;
        visibleId = id;
        buttons.add((id, status));
      },
      hideReport: () async {
        visibleId = null;
      },
      quote: (items) async {
        lookups++;
        return pending?.future ?? {'divine': Quote(1, 'divine', time)};
      },
      rates: () async => fx,
      present: (page, tags, unit, current) async {
        if (failDisplay) throw StateError('overlay unavailable');
        lastPrice = tags.single.total;
        if (current()) shown++;
      },
      clear: () async {
        cleared++;
      },
    );
  });
  tearDown(() => exp.dispose());

  testWidgets('manual book button works even when all rewards have prices', (
    tester,
  ) async {
    exp.configure(true, 'divine');
    await tester.pump();
    expect(exp.status, ExpeditionStatus.priced);
    expect(buttons, [(visibleId, '')]);
    expect(exp.recognition!['prices'], [
      {'y': 243, 'total': 2, 'stale': false},
    ]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(buttons, hasLength(1));
    frame = null;
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleId, isNull);
    exp.configure(false, 'divine');
  });

  testWidgets(
    'manual report uses the OCR frame once and keeps unmatched positions',
    (tester) async {
      crop = ReportCrop(Uint8List.fromList([0, 24, 128, 255]), 1, 1, {
        'viewportWidth': 1920,
      });
      frame = (
        window: 1,
        data: '58 541 1080\n243\t2x Divine Orb\n300\tunknown words',
      );
      exp.configure(true, 'divine');
      await tester.pump();
      final id = visibleId!;
      expect(exp.partial, isTrue);
      final sent = <BugReport>[];
      final journal = Diagnostics(File('test/fixtures/missing-log-exile-test'));
      Future<ReportReceipt> deliver(BugReport report, bool en) async {
        sent.add(report);
        return (id: 'abcdef12-0000-4000-8000-0123456789ab', expiresAt: time);
      }

      Future<void> click(int page) =>
          exp.report(page, false, send: deliver, journal: journal);
      await tester.runAsync(() async {
        await click(id - 1);
        expect(sent, isEmpty);
        await Future.wait([click(id), click(id)]);
        await click(id);
      });
      final report = sent.single;
      expect(report.category, 'expedition');
      expect(report.error, 'partial');
      expect(report.png, startsWith('iVBOR'));
      expect(report.description, contains('screenshot=rewards'));
      expect(report.recognition!['rowY'], [243, 300]);
      expect(report.recognition!['displayed'], 1);
      expect(report.recognition!['unmatched'], 1);
      expect(
        report.payload(false).toString(),
        isNot(contains('unknown words')),
      );
      expect(buttons.last, (id, 'EC-abcdef12'));
      frame = (window: 1, data: '59 541 1080\n300\tunreadable');
      crop = null;
      await tester.pump(const Duration(milliseconds: 500));
      expect(exp.status, ExpeditionStatus.unknown);
      expect(visibleId, isNotNull);
      expect(visibleId, isNot(id));
      expect(exp.reportCrop, isNull);
      await tester.runAsync(() => click(id));
      expect(sent, hasLength(1));
      exp.configure(false, 'divine');
    },
  );

  testWidgets(
    'button survives missing OCR and no quotes but leaves a closed book',
    (tester) async {
      frame = (window: 1, data: 'missing 58 541 1080\n243\n300');
      exp.configure(true, 'divine');
      await tester.pump();
      expect(exp.status, ExpeditionStatus.noOcr);
      expect(visibleId, isNotNull);
      expect(exp.recognition!['unmatched'], 2);
      pending = Completer()..complete({});
      frame = (window: 1, data: '59 541 1080\n300\t2x Divine Orb');
      await tester.pump(const Duration(milliseconds: 500));
      expect(exp.status, ExpeditionStatus.noPrices);
      expect(visibleId, isNotNull);
      expect(exp.recognition!['quotes'], [
        {'id': 'divine', 'missing': true},
      ]);
      frame = (window: 1, data: '');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(visibleId, isNull);
      expect(exp.recognition, isNull);
      exp.configure(false, 'divine');
    },
  );

  testWidgets(
    'report overlay sits above the first price and ignores outdated paints',
    (tester) async {
      const channel = MethodChannel('exile_check/book_report');
      final messenger = tester.binding.defaultBinaryMessenger;
      final frames = <List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'paint');
        frames.add(call.arguments as List);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(() async {
        for (final height in [500, 720, 1080, 1440, 2160]) {
          final page = parsePage((
            window: 1,
            data: '56 420 $height\n170',
          ), reader);
          for (final current in [true, false]) {
            await PriceOverlay.paintReport(
              page,
              height * 16 ~/ 9,
              15,
              '',
              false,
              () => current,
            );
          }
        }
      });
      expect(frames, hasLength(5));
      for (final args in frames) {
        final h = args[7] as int;
        expect(args, hasLength(9));
        expect(args[8], 15);
        expect(args[1] + args[3], lessThanOrEqualTo(args[6]));
        expect(args[2], greaterThanOrEqualTo(0));
        expect(
          args[2] + args[4],
          lessThanOrEqualTo(h ~/ 9 - (17 * (h / 1080).clamp(.85, 2.5)).floor()),
        );
        expect((args[5] as Uint8List).length, args[3] * args[4] * 4);
      }
    },
  );

  testWidgets('price and display failures are distinct from capture errors', (
    tester,
  ) async {
    pending = Completer();
    exp.configure(true, 'divine');
    await tester.pump();
    pending!.completeError(StateError('quote unavailable'));
    await tester.pump();
    expect(exp.status, ExpeditionStatus.priceError);
    pending = null;
    failDisplay = true;
    exp.configure(true, 'chaos');
    await tester.pump();
    expect(exp.status, ExpeditionStatus.displayError);
    failDisplay = false;
    exp.configure(true, 'divine');
    await tester.pump();
    expect(exp.status, ExpeditionStatus.priced);
    expect(shown, 1);
    exp.configure(false, 'divine');
  });

  testWidgets(
    'OCR setup requires a click and retries the scan after verification',
    (tester) async {
      installer = Completer<int>();
      languageMask = 0;
      exp.configure(true, 'chaos');
      await tester.pumpWidget(
        MaterialApp(home: Material(child: OcrControls(exp))),
      );
      await tester.pump();
      expect(exp.status, ExpeditionStatus.noOcr);
      expect(requests, isEmpty);
      expect(find.text('Установить RU'), findsOneWidget);
      await tester.tap(find.text('Установить EN'));
      await tester.pump();
      expect(find.text('Установка OCR EN…'), findsOneWidget);
      await exp.installOcr(OcrLanguage.ru);
      expect(requests, [OcrLanguage.en]);
      languageMask = 2;
      installer.complete(0);
      await tester.pumpAndSettle();
      expect(exp.status, ExpeditionStatus.priced);
      expect(shown, 1);
      expect(find.text('Установить EN'), findsNothing);
      expect(find.text('Установить RU'), findsOneWidget);
      await exp.installOcr(OcrLanguage.en);
      expect(requests, hasLength(1));
      exp.configure(false, 'chaos');
    },
  );

  test(
    'OCR distinguishes cancellation, reboot, error and failed verification',
    () async {
      languageMask = 1;
      await exp.ocr.check();
      for (final (code, expected) in [
        (1223, OcrResult.cancelled),
        (5, OcrResult.failed),
        (0, OcrResult.failed),
        (3010, OcrResult.restart),
      ]) {
        installer = Completer<int>()..complete(code);
        expect(await exp.ocr.add(OcrLanguage.en), isFalse);
        expect(exp.ocr.result, expected);
      }
      expect(exp.ocr.missing(OcrLanguage.ru), isFalse);
    },
  );

  testWidgets('finishing OCR setup cannot re-enable a disabled scanner', (
    tester,
  ) async {
    installer = Completer<int>();
    languageMask = 0;
    exp.configure(true, 'chaos');
    await tester.pump();
    final pendingInstall = exp.installOcr(OcrLanguage.ru);
    exp.configure(false, 'chaos');
    languageMask = 1;
    installer.complete(0);
    await pendingInstall;
    await tester.pump(const Duration(seconds: 6));
    expect(exp.status, ExpeditionStatus.off);
    expect(scans, 1);
  });

  testWidgets(
    'scroll past priced rows into unquoted skills without an OCR error',
    (tester) async {
      exp.configure(true, 'chaos');
      await tester.pump();
      expect(shown, 1);
      frame = (
        window: 1,
        data: '56 541 1080\n190\t2x Divine Orb\n320\tУмение: Падение небес',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect([shown, cleared], [2, 1]);
      frame = (
        window: 1,
        data:
            '57 541 1080\n190\tУровень умения 20: Обмен анимой\n320\tПоддержка: Исцеляющие руны\n360\tSkill: Falling Sky',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(exp.status, ExpeditionStatus.noPrices);
      expect([shown, cleared, lookups, exp.priced], [2, 2, 2, 0]);
      frame = (window: 1, data: '58 541 1080\n340\t2x Divine Orb');
      await tester.pump(const Duration(milliseconds: 500));
      expect(exp.status, ExpeditionStatus.priced);
      expect(shown, 3);
      exp.configure(false, 'chaos');
    },
  );

  testWidgets('capture recovers, reopens on focus and logs only changes', (
    tester,
  ) async {
    final reward = frame;
    noFrame = true;
    exp.configure(true, 'chaos');
    await tester.pump();
    expect(exp.status, ExpeditionStatus.noFrame);
    noFrame = false;
    frame = (window: 1, data: '');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(exp.status, ExpeditionStatus.waiting);
    expect(events.where((e) => e.contains('without rows')), hasLength(1));
    frame = reward;
    await tester.pump(const Duration(milliseconds: 800));
    expect(shown, 1);
    frame = null;
    await tester.pump(const Duration(milliseconds: 500));
    expect(cleared, 1);
    frame = reward;
    await tester.pump(const Duration(milliseconds: 800));
    expect(shown, 2);
    expect(events.last, 'expedition displayed=1/1');
    expect(events.join(), isNot(contains('Divine Orb')));
    exp.configure(false, 'chaos');
  });

  testWidgets(
    'disabled means no scan or network, unchanged frames reuse prices',
    (tester) async {
      await tester.pump(const Duration(seconds: 5));
      expect([scans, lookups, shown], [0, 0, 0]);
      exp.configure(true, 'exalted');
      await tester.pump();
      expect(exp.status, ExpeditionStatus.priced);
      expect(lastPrice, 600);
      expect([scans, lookups, shown], [1, 1, 1]);
      await tester.pump(const Duration(milliseconds: 500));
      expect([scans, lookups, shown], [2, 1, 1]);
      frame = null;
      await tester.pump(const Duration(milliseconds: 500));
      expect(cleared, 1);
      exp.configure(false, 'exalted');
      await tester.pump(const Duration(seconds: 4));
      expect(scans, 3);
    },
  );
  testWidgets('a missed frame hides and disables the button but keeps prices', (
    tester,
  ) async {
    final reward = frame;
    exp.configure(true, 'exalted');
    await tester.pump();
    final id = visibleId!;
    frame = (window: 1, data: '');
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleId, isNull);
    await exp.report(
      id,
      false,
      send: (_, _) async => fail('stale button submitted a report'),
      journal: Diagnostics(File('test/fixtures/missing-log-exile-test')),
    );
    frame = reward;
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleId, id);
    expect(buttons.last, (id, ''));
    expect([shown, cleared], [1, 0]);
    frame = (window: 1, data: '');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(cleared, 1);
    exp.configure(false, 'exalted');
  });
  testWidgets('new rewards replace labels without clearing the same panel', (
    tester,
  ) async {
    exp.configure(true, 'exalted');
    await tester.pump();
    expect(lastPrice, 600);
    pending = Completer();
    frame = (window: 1, data: '56 541 1080\n243\t3x Divine Orb');
    await tester.pump(const Duration(milliseconds: 500));
    expect(cleared, 0);
    pending!.complete({'divine': Quote(1, 'divine', time)});
    await tester.pump();
    expect(lastPrice, 900);
    expect(shown, 2);
    expect(cleared, 0);
    frame = (window: 1, data: '57 570 1080\n243\t3x Divine Orb');
    await tester.pump(const Duration(milliseconds: 500));
    expect(cleared, 1);
    exp.configure(false, 'exalted');
  });
  testWidgets('late price response cannot resurrect a closed page', (
    tester,
  ) async {
    pending = Completer();
    exp.configure(true, 'exalted');
    await tester.pump();
    expect(lookups, 1);
    exp.configure(false, 'exalted');
    pending!.complete({'divine': Quote(1, 'divine', time)});
    await tester.pump();
    expect(shown, 0);
    expect(exp.status, ExpeditionStatus.off);
  });
  testWidgets(
    'settings shortcut, controls and update action at compact width',
    (tester) async {
      final hotkey = menuShortcut();
      expect(shortcutCode(hotkey), 32);
      expect(shortcutLabel(hotkey, false), 'Ctrl+Space');
      ShortcutTarget? rebinding;
      var closed = false;
      var ritual = false, vendor = false, inventory = true;
      num minimum = 10;
      var thresholdUnit = 'chaos';
      expect(shortcutLabel(scanShortcut(), true), 'Ctrl+Q');
      expect(shortcutCode(scanShortcut()), 81);
      final updates = UpdateController(() async {});
      await tester.binding.setSurfaceSize(const Size(450, 466));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ExileUi(
          en: false,
          assets: assets,
          switchLanguage: () {},
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: SettingsPanel(
              expedition: exp,
              updates: updates,
              onClose: () => closed = true,
              onDrag: () {},
              onChat: () {},
              onStash: () {},
              onBind: (v) => rebinding = v,
              menuKey: 'Ctrl+Space',
              scanKey: 'Ctrl+Q',
              itemKey: 'Ctrl+D',
              league: 'League',
              onConfigure: exp.configure,
              ritual: ritual,
              vendor: vendor,
              inventory: inventory,
              onInventory: (value) => inventory = value,
              onRitual: (value) => ritual = value,
              onVendor: (value) => vendor = value,
              minimum: minimum,
              minimumCurrency: thresholdUnit,
              onMinimum: (value, currency) {
                minimum = value;
                thresholdUnit = currency;
              },
            ),
          ),
        ),
      );
      expect(find.text('Проверить'), findsOneWidget);
      final report = tester.widget<ReportBar>(find.byType(ReportBar)).report();
      expect(report.category, 'other');
      expect(report.description, contains('expedition=off'));
      expect(report.description, isNot(contains('Ctrl')));
      expect(scans, 0);
      await tester.tap(find.text('Ctrl+Space'));
      expect(rebinding, ShortcutTarget.menu);
      expect(find.text('Сканирование'), findsOneWidget);
      await tester.ensureVisible(find.text('Ctrl+Q'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ctrl+Q'));
      expect(rebinding, ShortcutTarget.scan);
      final toggle = find.byKey(const ValueKey('auto-expedition'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      expect(exp.enabled, isTrue);
      await tester.tap(toggle);
      await tester.pump();
      expect(exp.enabled, isFalse);
      final backpack = find.byKey(const ValueKey('auto-inventory'));
      await tester.ensureVisible(backpack);
      await tester.tap(backpack);
      await tester.pump();
      expect(inventory, isFalse);
      expect(ritual || vendor || exp.enabled, isFalse);
      for (final id in ['auto-ritual', 'auto-vendor']) {
        final button = find.byKey(ValueKey(id));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        expect(ritual, isTrue);
        expect(vendor, id == 'auto-vendor');
        expect(exp.enabled, isFalse);
      }
      for (final id in ['divine', 'chaos', 'exalted']) {
        final button = find.byKey(ValueKey('auto-$id'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        expect(exp.currency, id);
        expect(exp.enabled, isFalse);
      }
      final threshold = find.byKey(const ValueKey('offer-minimum'));
      await tester.ensureVisible(threshold);
      expect(find.byType(ListView), findsNothing);
      await tester.tap(find.byKey(const ValueKey('threshold-exalted')));
      expect(thresholdUnit, 'exalted');
      expect(exp.currency, 'exalted');
      await tester.enterText(threshold, '0,05');
      expect(minimum, .05);
      await tester.enterText(threshold, '35');
      expect(minimum, 35);
      await tester.enterText(threshold, '0');
      expect(minimum, 0);
      await tester.tap(find.byIcon(Icons.close));
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
