import 'dart:async';
import 'dart:io';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/expedition/expedition.dart';
import 'package:exile_check/expedition/ocr.dart';
import 'package:exile_check/expedition/rewards.dart';
import 'package:exile_check/expedition/scanner.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/screens/settings_panel.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/services/shortcut.dart';
import 'package:exile_check/services/update_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  final reader = RewardReader(assets);
  final time = DateTime.utc(2026, 12, 26);
  final fx = DivineRates({'divine': 1, 'exalted': 300, 'chaos': 25}, time);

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
              ],
            });
          },
          clock: () => now,
          directory: dir,
        ),
      );
      final rewards = reader.read(['2x Greater Regal Orb, 1x Divine Orb']);
      final items = [
        ...rewards.map((r) => r.asset),
        assets.byId('aldurs-legacy')!,
      ];
      await ninja.rates('Test');
      final quotes = await ninja.rewards(items, 'Test');
      expect(quotes['aldurs-legacy']!.value, 150);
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
  final events = <String>[];
  bool noFrame = false;
  var languageMask = 3;
  late Completer<int> installer;
  final requests = <OcrLanguage>[];
  Completer<Map<String, Quote>>? pending;
  setUp(() {
    scans = lookups = shown = cleared = 0;
    pending = null;
    noFrame = false;
    languageMask = 3;
    requests.clear();
    events.clear();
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
          return (window: frame!.window, data: 'same');
        }
        return frame;
      },
      quote: (items) async {
        lookups++;
        return pending?.future ?? {'divine': Quote(1, 'divine', time)};
      },
      rates: () async => fx,
      present: (page, tags, unit, current) async {
        lastPrice = tags.single.total;
        if (current()) shown++;
      },
      clear: () async {
        cleared++;
      },
    );
  });
  tearDown(() => exp.dispose());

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
  testWidgets('a single empty OCR frame does not blink the labels', (
    tester,
  ) async {
    final reward = frame;
    exp.configure(true, 'exalted');
    await tester.pump();
    frame = (window: 1, data: '');
    await tester.pump(const Duration(milliseconds: 500));
    frame = reward;
    await tester.pump(const Duration(milliseconds: 500));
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
      var ritual = false, vendor = false;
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
