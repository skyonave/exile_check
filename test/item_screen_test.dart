import 'package:exile_check/screens/overlay_layout.dart';
import 'package:exile_check/screens/desktop.dart';
import 'package:exile_check/screens/roll_slider.dart';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/screens/trade_filters.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:exile_check/screens/item_screen.dart';
import 'package:exile_check/screens/report_bar.dart';
import 'package:exile_check/screens/listings.dart';
import 'package:exile_check/services/release_updates.dart';
import 'package:exile_check/services/update_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeMarket implements Market {
  @override
  String league = 'Conquerors of Wraeclast';
  int rateCalls = 0;
  List<String> names = [];
  String? lastUnique;
  List<Criterion> lastFilters = [];
  @override
  Future<List<String>> uniqueNames(PriceCheck check) async => names;
  Identification? lastIdentification;
  Corruption? lastCorruption;
  bool? lastExact;
  @override
  Future<DivineRates> rates() async {
    rateCalls++;
    return DivineRates({
      'divine': 1,
      'exalted': 292,
      'mirror': 1 / 1953,
      'chaos': 23.3,
    }, DateTime.now());
  }

  final requests = <List<String>>[];
  Completer<Results>? pending;
  Completer<List<String>>? leagueRequest;
  @override
  Future<List<String>> leagues() async =>
      leagueRequest?.future ??
      Future.value([
        'Conquerors of Wraeclast',
        'Standard',
      ]);
  @override
  void select(String name) => league = name;
  @override
  Future<Quote?> quote(PriceCheck c) async =>
      Quote(292, 'exalted', DateTime.now(), rateOnly: !c.exchange);
  @override
  Future<Results> search(
    PriceCheck c,
    List<Criterion> filters, {
    Corruption? corruption,
    Identification identification = Identification.any,
    bool exactBase = false,
  }) async {
    lastUnique = c.uniqueFilter;
    lastFilters = filters;
    lastIdentification = identification;
    lastCorruption = corruption;
    lastExact = exactBase;
    requests.add(
      filters.where((f) => f.enabled).map((f) => '${f.id} ${f.min}').toList(),
    );
    return pending?.future ??
        Results(
          73,
          List.generate(
            10,
            (i) => Listing(
              i + 1,
              'exalted',
              'Лавка#$i',
              DateTime.now().subtract(Duration(hours: i + 1)),
              {
                'name': 'Пробный лот $i',
                'typeLine': 'Доспех из шкур роа',
                'ilvl': 43 + i,
                'frameType': 2,
                'properties': [
                  {
                    'name': 'Уклонение',
                    'values': [
                      ['306', 1],
                    ],
                  },
                ],
                'explicitMods': ['+70 к максимуму здоровья', '+15 к ловкости'],
              },
              stock: c.exchange ? 27 : null,
              pay: c.exchange ? 292 : null,
              receive: c.exchange ? 1 : null,
            ),
          ),
          statIds: const {'explicit.stat_123', 'unrelated private text'},
        );
  }
}

PriceCheck sample(String name) => PriceCheck(
  const ItemParser().tryParse(
    name == 'currency'
        ? 'Класс предмета: Валюта\nРедкость: Валюта\nБожественная сфера\n--------\nРазмер стопки: 10/10'
        : File('test/fixtures/$name.ru.txt').readAsStringSync(),
  )!,
  null,
);

void main() {
  late FakeMarket market;
  setUp(() => market = FakeMarket());
  testWidgets(
    'update banner fits above both compact currency and equipment checks',
    (tester) async {
      final updates = UpdateController(() async => fail('unexpected restart'))
        ..available = Release.newer({
          'draft': false,
          'prerelease': false,
          'tag_name': 'v0.4.7',
          'assets': [
            {
              'name': 'exile-check-win64.zip',
              'state': 'uploaded',
              'size': 1,
              'digest': 'sha256:${'0' * 64}',
            },
          ],
        }, current: '0.4.6');
      addTearDown(updates.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final assets = TradeAssets.fromJson(
        File('assets/artwork/trade.json').readAsStringSync(),
      );
      for (final (fixture, en, size) in [
        ('currency', false, const Size(420, 306)),
        ('gloves', true, const Size(500, 652)),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          ExileUi(
            en: en,
            assets: assets,
            switchLanguage: () {},
            child: MaterialApp(
              home: ItemScreen(
                check: sample(fixture),
                updates: updates,
                market: market,
                onMenu: () {},
                onBind: () {},
                onChat: () {},
                error: null,
                onClose: () {},
                onPaste: () {},
                onDrag: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.text(
          en ? 'Update available · v0.4.7' : 'Доступно обновление v0.4.7',
        );
        expect(tester.getCenter(title).dy, inInclusiveRange(39, 79));
        expect(find.text(en ? 'Update' : 'Обновить'), findsOneWidget);
        expect(find.byIcon(Icons.tune), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(market.requests, isEmpty);
    },
  );

  testWidgets('settings action fits the RU and EN checker headers', (
    tester,
  ) async {
    var opens = 0;
    final assets = TradeAssets.fromJson(
      File('assets/artwork/trade.json').readAsStringSync(),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (width, en) in [(420.0, false), (636.0, true)]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpWidget(
        ExileUi(
          en: en,
          assets: assets,
          switchLanguage: () {},
          child: MaterialApp(
            home: ItemScreen(
              onMenu: () => opens++,
              market: market,
              check: sample('currency'),
              error: null,
              onClose: () {},
              onBind: () {},
              onChat: () {},
              onPaste: () {},
              onDrag: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = tester.getCenter(find.byIcon(Icons.tune));
      await tester.tap(find.byIcon(Icons.tune));
      expect(opens, en ? 2 : 1);
      expect(action.dy, lessThan(39));
      expect(
        action.dx,
        lessThan(tester.getCenter(find.text(market.league)).dx),
      );
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
    'restart restores the item and socket filters without a Trade request',
    (tester) async {
      final key = GlobalKey<ItemScreenState>();
      Future<void> render(Map<String, dynamic>? resume) async {
        await tester.pumpWidget(
          MaterialApp(
            home: ItemScreen(
              key: key,
              check: sample('base'),
              resume: resume,
              market: market,
              error: null,
              onClose: () {},
              onPaste: () {},
              onDrag: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await render(null);
      final state = key.currentState!.snapshot()!;
      final sockets = (state['filters'] as List).singleWhere(
        (f) => f['id'] == 'rune_sockets',
      );
      sockets['enabled'] = true;
      sockets['bounds'] = [
        ['2', '3'],
      ];
      state['exactBase'] = false;
      await tester.pumpWidget(const SizedBox());
      await render(state);
      expect(key.currentState!.snapshot(), equals(state));
      expect(market.requests, isEmpty);
    },
  );
  Future<void> show(
    WidgetTester tester,
    String? name, {
    VoidCallback? paste,
  }) async {
    await tester.binding.setSurfaceSize(const Size(500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: ItemScreen(
          check: name == null ? null : sample(name),
          market: market,
          error: name == null ? 'Ошибка' : null,
          onClose: () {},
          onPaste: paste ?? () {},
          onDrag: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('a failed copy never reports the previous item', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ItemScreen(
          check: sample('gloves'),
          copyFailed: true,
          market: market,
          error: null,
          onClose: () {},
          onPaste: () {},
          onDrag: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = tester.widget<ReportBar>(find.byType(ReportBar));
    expect(bar.report().error, 'copy_failed');
    expect(bar.report().itemText, isNull);
    expect(bar.panel, isFalse);
    expect(bar.report().description, isNot(contains('rarity')));
    await show(tester, null);
    final empty = tester.widget<ReportBar>(find.byType(ReportBar));
    expect(empty.report().error, 'parse_failed');
  });

  testWidgets('waystone defaults to T15 and both monster bonuses', (
    tester,
  ) async {
    await show(tester, 'waystone');
    expect(find.text('Параметры карты'), findsOneWidget);
    expect(find.text('Точная база'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.lastExact, isFalse);
    expect(market.requests.single, [
      'map_tier 15',
      'map_magic_monsters 13',
      'map_rare_monsters 19',
    ]);
    await tester.tap(find.text('Редкость предметов'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Размер групп монстров'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(
      market.requests.last,
      containsAll(['map_iir 12', 'map_packsize 17']),
    );
  });

  testWidgets(
    'waystone table compares actual Trade totals and does not substitute ilvl',
    (tester) async {
      const lot = Listing(2, 'exalted', 'Seller', null, {
        'typeLine': 'Waystone (Tier 15)',
        'ilvl': 83,
        'properties': [
          {
            'name': '[ItemRarity|Item Rarity]',
            'values': [
              ['+30%', 1],
            ],
          },
          {
            'name': '[MonsterEffectiveness|Эффективность монстров]',
            'values': [
              ['+13%', 1],
            ],
          },
          {
            'name': '[Pack|Размер групп монстров]',
            'values': [
              ['+17%', 1],
            ],
          },
        ],
      });
      for (final width in [245.0, 516.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Center(
                child: SizedBox(
                  width: width,
                  child: const LotTable(
                    [lot],
                    'Путевой камень',
                    selected: {'map_iir', 'map_magic_monsters'},
                    original: {
                      'map_tier': 15,
                      'map_iir': 12,
                      'map_magic_monsters': 13,
                      'map_packsize': 17,
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('15'), findsOneWidget);
        expect(find.text('83'), findsNothing);
        expect(find.text('30%'), findsOneWidget);
        expect(find.text('13%'), findsOneWidget);
        expect(find.text('17%'), width > 400 ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('tablet starts with its base and no hidden stat restrictions', (
    tester,
  ) async {
    await show(tester, 'tablet');
    expect(find.text('Префиксы 2  ·  Суффиксы 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.requests.single, isEmpty);
    expect(market.lastExact, isTrue);
    await tester.tap(find.text('Точная база'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Осталось зарядов: 10'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.lastExact, isFalse);
    expect(market.requests.last, ['pseudo.pseudo_number_of_uses_remaining 10']);
  });

  testWidgets('hybrid prefix counts once and desecrated prefix uses a slot', (
    tester,
  ) async {
    await show(tester, 'trap');
    final counts = find.text('Префиксы 3  ·  Суффиксы 3');
    expect(counts, findsOneWidget);
    await tester.ensureVisible(find.text('Свойства'));
    await tester.tap(find.text('Свойства'));
    await tester.pumpAndSettle();
    expect(counts, findsOneWidget);
  });

  testWidgets(
    'Wombgift keeps the quote and can search with or without item level',
    (tester) async {
      await show(tester, 'wombgift');
      expect(find.textContaining('poe.ninja'), findsOneWidget);
      expect(find.text('Не опознано'), findsNothing);
      expect(find.text('Осквернено'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests.single, ['ilvl 80']);
      await tester.tap(find.text('Уровень предмета'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests, hasLength(2));
      expect(market.requests.last, isEmpty);
      expect(market.lastExact, isTrue);
    },
  );

  testWidgets('lineage has a price without a Trade panel', (tester) async {
    await show(tester, 'lineage');
    expect(find.textContaining('poe.ninja'), findsOneWidget);
    expect(find.byKey(const ValueKey('submit')), findsNothing);
    expect(market.requests, isEmpty);
  });

  testWidgets('quality stays visible and only filters on request', (
    tester,
  ) async {
    for (final (fixture, value) in [
      ('body', 0),
      ('trap', 15),
      ('skill_gem', 0),
    ]) {
      await show(tester, fixture);
      final row = find.ancestor(
        of: find.text('Качество'),
        matching: find.byType(FilterRow),
      );
      final filter = tester.widget<FilterRow>(row).filter;
      expect(filter.value, value);
      expect(filter.enabled, isFalse);
      if (value == 0) {
        expect(
          find.descendant(of: row, matching: find.text('0%')),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('Качество'));
      await tester.pumpAndSettle();
      final bounds = find.descendant(of: row, matching: find.byType(TextField));
      await tester.enterText(bounds.first, '20');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests.last, contains('quality 20'));
      expect(filter.value, value);
    }
  });

  testWidgets('skill gems search the selected level and gem sockets', (
    tester,
  ) async {
    await show(tester, 'skill_gem');
    expect(find.text('Уровень камня'), findsOneWidget);
    expect(find.text('Не опознано'), findsNothing);
    expect(find.text('Гнёзда · 4'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('socket-plus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.requests.single, ['gem_level 10', 'gem_sockets 5']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '500x800 starts with rates only, retains source marks, no debug toolbar',
    (tester) async {
      await show(tester, 'gloves');
      expect(find.text('Осквернено'), findsOneWidget);
      expect(find.byIcon(Icons.bloodtype_outlined), findsOneWidget);
      await show(tester, 'dagger');

      expect(find.textContaining('(fire)'), findsNothing);
      expect(
        tester.widget<Text>(find.text('11-18')).style!.color,
        isNot(tester.widget<Text>(find.text('7-14')).style!.color),
      );
      await show(tester, 'trap');

      expect(find.text('Колючий снаряд'), findsOneWidget);
      expect(find.textContaining('(augmented)'), findsNothing);
      expect(find.text('Руна'), findsOneWidget);
      expect(find.text('Очернённое'), findsOneWidget);
      expect(find.byTooltip('Исходный текст'), findsNothing);
      expect(find.byIcon(Icons.download_outlined), findsNothing);
      expect(find.text('1 ex'), findsNothing);
      expect(find.text('292 ex'), findsOneWidget);
      expect(market.requests, isEmpty);
      expect(find.text('Найти'), findsOneWidget);
      expect(find.text('Гнёзда · 2'), findsOneWidget);
      await tester.tap(find.text('Свойства'));
      await tester.pump();
      expect(find.text('Найти · 5'), findsOneWidget);
      await tester.ensureVisible(find.text('Очернения'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Очернения'));
      await tester.pump();
      expect(find.text('Найти · 6'), findsOneWidget);
      await tester.tap(find.text('Снять · 6'));
      await tester.pump();
      expect(
        tester.widget<DeskButton>(find.byKey(const ValueKey('submit'))).action,
        isNull,
      );
      var pasted = false;
      await show(tester, null, paste: () => pasted = true);
      expect(find.text('Ошибка'), findsOneWidget);
      expect(find.byType(LotTable), findsNothing);
      await tester.tap(find.text('Вставить из буфера'));
      expect(pasted, isTrue);
    },
  );

  testWidgets('a 429 keeps the query visible until manual retry', (
    tester,
  ) async {
    await show(tester, 'body');
    await tester.tap(find.text('+53 к максимуму здоровья'));
    await tester.pumpAndSettle();
    final pending = market.pending = Completer<Results>();
    final submit = find.byKey(const ValueKey('submit'));
    await tester.tap(submit);
    await tester.pump();
    const body = {
      'query': {'type': 'Example'},
    };
    pending.completeError(
      TradePause(
        MarketPause(
          'Trade',
          DateTime.now().add(const Duration(seconds: 15)),
          status: 429,
        ),
        body,
        'search',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<DeskButton>(submit).action, isNull);
    expect(find.byType(TradeCountdown), findsOneWidget);
    final report = tester.widget<ReportBar>(find.byType(ReportBar)).report();
    expect(report.error, 'trade_429');
    expect(report.tradeRequest, body);
    expect(report.description, contains('phase=search'));
    await tester.pump(const Duration(seconds: 16));
    expect(tester.widget<DeskButton>(submit).action, isNotNull);
  });
  testWidgets(
    '400 report shows the checked item and failed POST until filters change',
    (tester) async {
      await show(tester, 'body');
      await tester.tap(find.text('+53 к максимуму здоровья'));
      await tester.pumpAndSettle();
      final pending = market.pending = Completer<Results>();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pump();
      const body = {
        'query': {'type': 'Test Armour'},
      };
      pending.completeError(
        TradeFailure(MarketError.unknownBase, body, 'search'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Отправить отчёт об ошибке'), findsOneWidget);
      final bar = tester.widget<ReportBar>(find.byType(ReportBar));
      final report = bar.report();
      expect(report.error, 'trade_400');
      expect(report.description, contains('reason=unknown_base'));
      expect(report.payload(false)['attachments'], {
        'itemText': sample('body').item.raw.trim(),
        'tradeRequest': body,
      });
      expect(
        tester
            .getRect(find.byType(ReportBar))
            .overlaps(tester.getRect(find.byKey(const ValueKey('editor')))),
        isFalse,
      );
      await tester.tap(find.text('+53 к максимуму здоровья'));
      await tester.pumpAndSettle();
      final edited = tester.widget<ReportBar>(find.byType(ReportBar)).report();
      expect(edited.tradeRequest, isNull);
      expect(edited.error, isNull);
    },
  );
  testWidgets('choosing a passive retries the same search with its exact ID', (
    tester,
  ) async {
    await show(tester, 'megalomaniac');
    await tester.tap(find.text('Активирует Пронзающий лёд'));
    await tester.pumpAndSettle();
    final pending = market.pending = Completer<Results>();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pump();
    final chosen = market.lastFilters.singleWhere((f) => f.enabled);
    final options = {'first': 'First passive', 'second': 'Second passive'};
    market.pending = null;
    pending.completeError(
      AmbiguousPassive(
        chosen.selectedCopy(),
        options.keys.toList(),
        names: options,
      ),
    );
    await tester.pumpAndSettle();
    expect(market.requests, hasLength(1));
    await tester.tap(find.text('Second passive'));
    await tester.pumpAndSettle();
    expect(market.requests, hasLength(2));
    expect(
      market.lastFilters.singleWhere((f) => f.enabled).passiveChoice?.key,
      'second',
    );
    expect(find.byType(LotTable), findsOneWidget);
  });
  testWidgets('checkbox, edited bounds, submit and listing hover', (
    tester,
  ) async {
    await show(tester, 'body');
    expect(market.requests, isEmpty);
    await tester.tap(find.text('+53 к максимуму здоровья'));
    await tester.pumpAndSettle();
    expect(find.byType(LotTable), findsNothing);
    expect(find.text('Найти · 1'), findsOneWidget);
    final hover = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await hover.addPointer();
    await hover.moveTo(tester.getCenter(find.byType(FilterRow).first));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '150');
    await hover.removePointer();
    await tester.pumpAndSettle();
    expect(market.requests, isEmpty);
    await tester.tap(find.text('Найти · 2'));
    await tester.pumpAndSettle();
    expect(market.requests.last, ['ev 150', 'explicit 53']);
    final report = tester.widget<ReportBar>(find.byType(ReportBar)).report();
    expect(report.category, 'trade');
    expect(report.description, contains('total=73'));
    expect(report.description, contains('explicit.stat_123'));
    expect(report.description, isNot(contains('unrelated private text')));
    expect(report.description, contains('filters=2/'));
    expect(report.itemText, contains('+53(40-59) к максимуму здоровья'));
    expect(report.itemText, startsWith('Класс предмета'));
    for (final sensitive in [
      'Лавка',
      'Пробный лот',
    ]) {
      expect(report.payload(false).toString(), isNot(contains(sensitive)));
    }

    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text('Лавка#1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Пробный лот 1'), findsOneWidget);
    expect(find.text('+70 к максимуму здоровья'), findsOneWidget);
    await mouse.moveTo(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.byType(LotCard), findsNothing);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('currency stack and league switch', (tester) async {
    await show(tester, 'currency');
    expect(find.text('2920'), findsOneWidget);
    expect(find.text('Стопка × 10'), findsOneWidget);
    expect(find.byKey(const ValueKey('submit')), findsNothing);
    expect(find.byType(LotTable), findsNothing);
    expect(market.requests, isEmpty);
    expect(find.byType(Checkbox), findsNothing);
    await tester.tap(find.byTooltip('Лига'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Standard').last);
    await tester.pumpAndSettle();
    expect(market.league, 'Standard');
    expect(market.requests, isEmpty);
    expect(market.rateCalls, 2);
  });

  testWidgets('Trade does not wait for the league directory', (tester) async {
    market.leagueRequest = Completer<List<String>>();
    await show(tester, 'body');
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.text('Найти · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Лавка#0'), findsOneWidget);
    market.leagueRequest!.complete([market.league, 'Standard']);
    await tester.pumpAndSettle();
    expect(market.requests, hasLength(1));
  });

  testWidgets('a normal prefix and free suffix can be priced together', (
    tester,
  ) async {
    await show(tester, 'body');
    expect(find.text('Свободные места'), findsOneWidget);
    expect(find.text('Расколотое'), findsNothing);
    await tester.tap(find.byIcon(Icons.broken_image_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('Расколотое'), findsOneWidget);
    await tester.tap(find.text('Суффиксы  1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.requests.single, [
      'fractured 53',
      'pseudo.pseudo_number_of_empty_suffix_mods 1',
    ]);
    expect(tester.takeException(), isNull);
  });

  Finder hybridCheckbox() => find.descendant(
    of: find.ancestor(
      of: find.text('Мгновенное восстановление'),
      matching: find.byType(FilterRow),
    ),
    matching: find.byType(Checkbox),
  );

  testWidgets('one checkbox per hybrid, including number plus presence', (
    tester,
  ) async {
    await show(tester, 'flask');
    expect(
      find.byType(Checkbox),
      findsNWidgets(5),
    ); // ilvl, quality, hybrid, empty suffix and total
    expect(hybridCheckbox(), findsOneWidget);
    expect(find.text('Наличие'), findsNothing);
    expect(find.text('Найти · 1'), findsOneWidget);
    expect(tester.widget<Checkbox>(hybridCheckbox()).value, isFalse);
    await tester.tap(find.text('Мгновенное восстановление'));
    await tester.pumpAndSettle();
    expect(find.text('Найти · 2'), findsOneWidget);
    expect(tester.widget<Checkbox>(hybridCheckbox()).value, isTrue);
  });

  testWidgets(
    'long english item fits on short and tall screens without scrolling filters',
    (tester) async {
      final assets = TradeAssets.fromJson(
        File('assets/artwork/trade.json').readAsStringSync(),
      );
      final item = const ItemParser().tryParse(
        File('test/fixtures/trap.en.txt').readAsStringSync(),
      )!;
      final check = PriceCheck(item, null);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final size in [
        const Size(564, 910),
        const Size(990, 680),
        const Size(990, 610),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          ExileUi(
            en: true,
            assets: assets,
            switchLanguage: () {},
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: ItemScreen(
                check: check,
                market: market,
                error: null,
                onClose: () {},
                onPaste: () {},
                onDrag: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(Checkbox),
          findsNWidgets(
            Criterion.from(
              item,
            ).where((f) => f.id != 'rune_sockets' && !f.informational).length,
          ),
          reason: '$size',
        );
        expect(
          find.byType(FilterRow),
          findsNWidgets(
            Criterion.from(item).where((f) => f.id != 'rune_sockets').length,
          ),
        );
        expect(find.text('Base stats'), findsOneWidget);
        expect(find.text('Modifiers'), findsOneWidget);
        expect(find.text('Desecrations'), findsOneWidget);
        expect(find.text('1 div'), findsNothing);
        expect(find.text('292 ex'), findsNothing);
        expect(market.requests, isEmpty);
        await tester.tap(find.byType(Checkbox).first);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('submit')));
        await tester.pumpAndSettle();
        expect(find.text('Price'), findsOneWidget);
        await tester.tap(find.byType(Checkbox).first);
        await tester.pumpAndSettle();
        market.requests.clear();
        expect(find.text('Physical DPS'), findsOneWidget);
        expect(find.text('Desecrated'), findsOneWidget);
        expect(find.text('32% increased Critical Hit Chance'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'hover skips empty or unchanged filters, cancels on exit and click',
    (tester) async {
      await show(tester, 'body');
      expect(find.text('Снять · 4'), findsNothing);
      await tester.pump();
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      final area = tester.getCenter(find.byKey(const ValueKey('search-area')));
      const outside = Offset(8, 10);
      await mouse.moveTo(area);
      await tester.pump(const Duration(seconds: 1));
      expect(market.requests, isEmpty);
      await mouse.moveTo(outside);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      await mouse.moveTo(area);
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.moveTo(outside);
      await tester.pump(const Duration(milliseconds: 400));
      expect(market.requests, isEmpty);
      await mouse.moveTo(area);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(market.requests, hasLength(1));
      expect(market.lastCorruption, Corruption.clean);
      expect(market.lastIdentification, Identification.identified);
      await mouse.moveTo(outside);
      await mouse.moveTo(area);
      await tester.pump(const Duration(seconds: 1));
      expect(market.requests, hasLength(1));
      await mouse.moveTo(outside);
      await tester.tap(find.byTooltip('Осквернение'));
      await tester.pumpAndSettle();
      expect(find.text('Любые'), findsNothing);
      await tester.pump();
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('submit'))),
      );
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pump(const Duration(seconds: 1));
      expect(market.requests, hasLength(2));
      expect(market.lastCorruption, Corruption.corrupted);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'currency pair updates locally and a fractured affix can be searched as explicit',
    (tester) async {
      final assets = TradeAssets.fromJson(
        File('assets/artwork/trade.json').readAsStringSync(),
      );
      final check = PriceCheck(
        const ItemParser().tryParse(
          File('test/fixtures/body.ru.txt').readAsStringSync().replaceFirst(
            '{ Префикс',
            '{ Расколотое Префикс',
          ),
        )!,
        null,
      );
      var currency = 'exalted';
      await tester.binding.setSurfaceSize(const Size(564, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ExileUi(
          en: false,
          assets: assets,
          switchLanguage: () {},
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: StatefulBuilder(
              builder: (context, update) => ItemScreen(
                check: check,
                market: market,
                error: null,
                onClose: () {},
                onPaste: () {},
                onDrag: () {},
                currency: currency,
                onCurrency: (id) => update(() => currency = id),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Расколотое'), findsOneWidget);
      expect(find.text('292'), findsOneWidget);
      await tester.tap(find.byTooltip('Валюта сравнения'));
      await tester.pumpAndSettle();
      expect(find.text('0,0005120'), findsNothing);
      await tester.tap(find.text('23,3'));
      await tester.pumpAndSettle();
      expect(currency, 'chaos');
      expect(find.text('23,3'), findsOneWidget);
      expect(market.rateCalls, 1);
      expect(market.requests, isEmpty);
      await tester.tap(find.text('Расколотое'));
      await tester.pumpAndSettle();
      expect(find.text('Расколотое'), findsOneWidget);
      expect(find.byIcon(Icons.lock), findsOneWidget);
      expect(find.text('Найти · 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Осквернение'));
      await tester.pumpAndSettle();
      expect(find.text('Осквернены'), findsNothing);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests.single.first, 'fractured 53');
      expect(market.lastCorruption, Corruption.corrupted);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'slider handles update both fields and the search follows the exact base toggle',
    (tester) async {
      await show(tester, 'shield');
      expect(find.byType(RollSlider), findsNothing);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      await mouse.moveTo(
        tester.getCenter(
          find.textContaining(
            'Сумма сопротивлений',
          ),
        ),
      );
      await tester.pump();
      final stat = find.byWidgetPredicate(
        (w) =>
            w is RollSlider &&
            w.part.id == 'pseudo.pseudo_total_elemental_resistance',
      );
      final slider = tester.widget<RollSlider>(stat);
      final box = tester.getRect(stat);
      await tester.dragFrom(box.center, Offset(-box.width * .6, 0));
      await tester.pumpAndSettle();
      expect(slider.part.min, '59,25');
      expect(slider.part.max, isEmpty);
      expect(find.text('Найти · 1'), findsOneWidget);
      await tester.dragFrom(
        box.centerRight - const Offset(36, 0),
        Offset(-box.width * .35, 0),
      );
      await tester.pumpAndSettle();
      expect(slider.part.max, isNotEmpty);
      expect(slider.part.range['max'], greaterThan(slider.part.range['min']));
      final row = find.ancestor(of: stat, matching: find.byType(FilterRow));
      final fields = find.descendant(
        of: row,
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(fields.first).controller.text,
        slider.part.min,
      );
      expect(
        tester.widget<EditableText>(fields.last).controller.text,
        slider.part.max,
      );
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.lastExact, isFalse);
      expect(
        market.requests.last,
        contains('pseudo.pseudo_total_elemental_resistance 59,25'),
      );
      await tester.tap(find.byTooltip('Точная база'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.lastExact, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unique exact slider reports item roll and updates only the filter',
    (tester) async {
      await show(tester, 'gloves');
      expect(find.text('Точная база'), findsNothing);
      expect(find.byType(RollSlider), findsNothing);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      await mouse.moveTo(
        tester.getCenter(
          find.textContaining(
            '+38 к максимуму здоровья',
          ),
        ),
      );
      await tester.pump();
      final stat = find.byWidgetPredicate(
        (w) => w is RollSlider && w.part.value == 38 && w.part.mod != null,
      );
      final part = tester.widget<RollSlider>(stat).part;
      final box = tester.getRect(stat);
      await tester.dragFrom(
        Offset(box.left + 36 + (box.width - 72) * .4, box.center.dy),
        Offset(-box.width * .5, 0),
      );
      await tester.pumpAndSettle();
      expect(part.min, '30');
      expect(part.scale!.current, 38);
      expect(find.text('40%'), findsWidgets);
      expect(find.text('+38 к максимуму здоровья'), findsOneWidget);
      expect(market.requests, isEmpty);
    },
  );

  testWidgets('late response for previous item is ignored', (tester) async {
    final old = Completer<Results>();
    market.pending = old;
    await tester.binding.setSurfaceSize(const Size(500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ItemScreen(
          check: sample('trap'),
          market: market,
          error: null,
          onClose: () {},
          onPaste: () {},
          onDrag: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pump();
    expect(market.requests, hasLength(1));
    market.pending = null;
    await show(tester, 'body');
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit')));
    old.complete(const Results(999, []));
    await tester.pumpAndSettle();
    expect(find.textContaining('999'), findsNothing);
    expect(find.text('Лавка#0'), findsOneWidget);
  });

  testWidgets(
    'unique hover accepts no stats and offer currency changes locally',
    (tester) async {
      await show(tester, 'gloves');
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('search-area'))),
      );
      await tester.pump(const Duration(milliseconds: 355));
      await tester.pumpAndSettle();
      expect(market.requests.single, isEmpty);
      expect(find.text('5,5 ex'), findsOneWidget);
      await mouse.removePointer();
      await tester.tap(find.byTooltip('Валюта лотов'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Диваны'));
      await tester.pumpAndSettle();
      expect(find.text('0,0188 div'), findsOneWidget);
      expect(find.text('0,0034 div'), findsOneWidget);
      expect(market.requests, hasLength(1));
      expect(market.rateCalls, 1);
    },
  );
  testWidgets('identification keeps previous selection and hides affixes', (
    tester,
  ) async {
    await show(tester, 'body');
    await tester.tap(find.text('Свойства'));
    await tester.pump();
    for (final name in ['Не опознаны', 'Опознаны']) {
      await tester.tap(find.byTooltip('Опознание'));
      await tester.pumpAndSettle();
      expect(find.text('Опознание · все'), findsNothing);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(
        market.lastIdentification,
        name == 'Опознаны'
            ? Identification.identified
            : Identification.unidentified,
      );
      expect(market.requests.last, hasLength(name == 'Опознаны' ? 4 : 0));
    }
  });

  test(
    'scaled displays keep the item centered and reserve space for Trade',
    () {
      for (final width in [1100.0, 1280.0, 1366.0, 1440.0, 1920.0, 2560.0]) {
        final work = Rect.fromLTWH(-width, 25, width, 816);
        final layout = OverlayLayout.fit(work, equipment: true, lines: 13);
        expect(layout.editor.center, work.center);
        expect(layout.bounds(true).topLeft, layout.bounds(false).topLeft);
        expect(layout.bounds(true).right, lessThanOrEqualTo(work.right));
        expect(
          layout.bounds(false).width - layout.editor.width - OverlayLayout.gap,
          closeTo(layout.tradeWidth / 3, .01),
        );
      }
    },
  );

  testWidgets(
    'ritual dagger implicit is one selectable row with a visible percentage',
    (tester) async {
      await show(tester, 'ritual_dagger');
      final description = find.textContaining('Удары этим оружием');
      expect(description, findsOneWidget);
      expect(
        find.textContaining('23%').evaluate().length,
        greaterThanOrEqualTo(2),
      );
      await tester.tap(description);
      await tester.pumpAndSettle();
      expect(find.text('Найти · 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests.single, ['implicit 23']);
    },
  );

  testWidgets('Mageblood merges duplicate types and starts unchecked', (
    tester,
  ) async {
    await show(tester, 'mageblood');
    expect(find.text('Дубликаты ×2  ·  +96% к эффекту'), findsOneWidget);
    expect(find.text('Наследие - Золото ×3'), findsOneWidget);
    expect(find.text('Найти'), findsOneWidget);
    await tester.tap(find.text('Свойства'));
    await tester.pumpAndSettle();
    expect(find.text('Найти · 3'), findsOneWidget);
  });
  testWidgets('normal and magic items start with exact base and minimum ilvl', (
    tester,
  ) async {
    for (final (fixture, expected) in [
      ('base', ['rune_sockets 3', 'ilvl 82']),
      ('flask', ['ilvl 80']),
    ]) {
      await show(tester, fixture);
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.lastExact, isTrue);
      expect(market.requests.last, unorderedEquals(expected));
    }
    await tester.tap(find.byTooltip('Точная база'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.lastExact, isFalse);
    expect(market.requests.last, ['ilvl 80']);
  });

  testWidgets('white base, adjustable socket chip and persistent ilvl fields', (
    tester,
  ) async {
    await show(tester, 'base');
    expect(find.text('Гнёзда · 3'), findsOneWidget);
    expect(find.text('Найти · 2'), findsOneWidget);
    expect(
      tester
          .widget<FilterToggle>(
            find.ancestor(
              of: find.text('Точная база'),
              matching: find.byType(FilterToggle),
            ),
          )
          .active,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('socket-minus')));
    await tester.pumpAndSettle();
    expect(find.text('Гнёзда · 2'), findsOneWidget);
    final level = find.ancestor(
      of: find.text('Уровень предмета'),
      matching: find.byType(FilterRow),
    );
    final fields = find.descendant(of: level, matching: find.byType(TextField));
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.first, '80');
    await tester.enterText(fields.last, '84');
    await tester.pumpAndSettle();
    expect(tester.widget<FilterRow>(level).filter.range, {
      'min': 80,
      'max': 84,
    });
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.lastExact, isTrue);
    expect(market.requests.single, containsAll(['rune_sockets 2', 'ilvl 80']));
    await tester.tap(find.text('Снять · 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.requests.last, isEmpty);
    expect(market.requests, hasLength(2));
  });

  testWidgets('craft badge selects crafted then returns to ordinary search', (
    tester,
  ) async {
    await show(tester, 'ritual_dagger');
    final chip = find.text('Крафт');
    expect(chip, findsOneWidget);
    final row = find.ancestor(of: chip, matching: find.byType(FilterRow));
    final filter = tester.widget<FilterRow>(row).filter;
    expect(filter.id, 'explicit');
    expect(filter.enabled, isFalse);
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    for (final domain in ['crafted', 'explicit']) {
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(filter.id, domain);
      expect(filter.enabled, isTrue);
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pumpAndSettle();
      expect(market.requests.last, ['$domain 2']);
    }
  });

  testWidgets('quality estimates in parentheses preserve the actual values', (
    tester,
  ) async {
    await show(tester, 'trap');
    expect(find.text('(≈25–75 при 20%)'), findsOneWidget);
    expect(find.text('(≈87,5 при 20%)'), findsOneWidget);
    expect(find.text('(≈176,75 при 20%)'), findsOneWidget);
    expect(find.textContaining('при 20%)'), findsNWidgets(3));
    await show(tester, 'body');
    expect(find.text('(≈308 при 20%)'), findsOneWidget);
    expect(find.text('257'), findsOneWidget);
    await show(tester, 'shield');
    expect(find.textContaining('при 20%)'), findsNothing);
  });

  testWidgets('rune badge stays in its own section when switched', (
    tester,
  ) async {
    await show(tester, 'trap');
    final chip = find.text('Руна');
    final row = find.ancestor(of: chip, matching: find.byType(FilterRow));
    final f = tester.widget<FilterRow>(row).filter;
    expect(f.id, 'explicit');
    for (final id in ['rune', 'explicit']) {
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(f.id, id);
      expect(f.section, FilterSection.other);
      expect(f.enabled, isTrue);
    }
  });

  testWidgets('desecration token switches the source in place', (tester) async {
    await show(tester, 'trap');
    final chip = find.text('Очернённое');
    final row = find.ancestor(of: chip, matching: find.byType(FilterRow));
    final filter = tester.widget<FilterRow>(row).filter;
    expect(filter.id, 'explicit');
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(filter.id, 'desecrated');
    expect(filter.enabled, isTrue);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(filter.id, 'explicit');
  });

  testWidgets('one slider updates both hybrid ranges, sockets stay separate', (
    tester,
  ) async {
    await show(tester, 'shield');
    expect(find.text('T1'), findsNWidgets(4));
    expect(find.text('S1'), findsNothing);
    expect(find.text('Расколотое'), findsNWidgets(3));
    await tester.tap(find.text('Гнёзда · 1'));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(
      tester.getCenter(find.textContaining('+28 к максимуму')),
    );
    await tester.pumpAndSettle();
    final slider = find.byType(RollSlider);
    expect(slider, findsOneWidget);
    final widget = tester.widget<RollSlider>(slider);
    expect(widget.linked.single.value, 41);
    final box = tester.getRect(slider);
    await tester.dragFrom(box.center, Offset(-box.width * .60, 0));
    await tester.pumpAndSettle();
    expect(widget.part.min, '21');
    expect(widget.linked.single.min, '30,75');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.requests.single, contains('rune_sockets 1'));
    await mouse.removePointer();
  });
  testWidgets('unnamed unique requires selection on a shared base', (
    tester,
  ) async {
    market.names = ['Волшебная кровь', 'Находчивость'];
    final item = const ItemParser().tryParse(
      'Класс предмета: Пояса\nРедкость: Уникальный\nПрактичный ремень\n--------\nНеопознано',
    )!;
    await tester.binding.setSurfaceSize(const Size(920, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ItemScreen(
          check: PriceCheck(item, null),
          market: market,
          error: null,
          onClose: () {},
          onPaste: () {},
          onDrag: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final submit = find.byKey(const ValueKey('submit'));
    expect(tester.widget<DeskButton>(submit).action, isNull);
    expect(find.text('Находчивость'), findsOneWidget);
    await tester.tap(find.text('Волшебная кровь'));
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(market.lastUnique, 'Волшебная кровь');
    expect(market.lastIdentification, Identification.unidentified);
    await tester.tap(find.text('Волшебная кровь').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Находчивость'));
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(market.lastUnique, 'Находчивость');
  });
  testWidgets('unique with one name on its base is selected automatically', (
    tester,
  ) async {
    market.names = ['Один вариант'];
    final item = const ItemParser().tryParse(
      'Класс предмета: Пояса\nРедкость: Уникальный\nПрактичный ремень\n--------\nНеопознано',
    )!;
    await tester.binding.setSurfaceSize(const Size(920, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ItemScreen(
          check: PriceCheck(item, null),
          market: market,
          error: null,
          onClose: () {},
          onPaste: () {},
          onDrag: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Один вариант'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(market.lastUnique, 'Один вариант');
  });

  testWidgets('small monitor keeps both panels usable with larger text', (
    tester,
  ) async {
    final layout = OverlayLayout.fit(
      const Rect.fromLTWH(0, 0, 1024, 720),
      equipment: true,
      lines: 6,
    );
    await tester.binding.setSurfaceSize(layout.bounds(false).size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: ItemScreen(
          check: sample('gloves'),
          market: market,
          error: null,
          onClose: () {},
          onPaste: () {},
          onDrag: () {},
          layout: layout,
          onTradeOpen: (v) =>
              tester.binding.setSurfaceSize(layout.bounds(v).size),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilterToggle>(find.byType(FilterToggle).first).active,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('search-area')));
    await tester.pumpAndSettle();
    expect(find.text('Средняя'), findsOneWidget);
    expect(market.lastCorruption, Corruption.corrupted);
    expect(market.lastIdentification, Identification.identified);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'hover expands Trade to the right, shrinks to prices, keeps results and editor position',
    (tester) async {
      final layout = OverlayLayout.fit(
        const Rect.fromLTWH(0, 0, 1920, 1040),
        equipment: true,
        lines: 6,
      );
      await tester.binding.setSurfaceSize(layout.bounds(false).size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ItemScreen(
            check: sample('body'),
            market: market,
            error: null,
            onClose: () {},
            onPaste: () {},
            onDrag: () {},
            layout: layout,
            onTradeOpen: (v) =>
                tester.binding.setSurfaceSize(layout.bounds(v).size),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      final editor = find.byKey(const ValueKey('editor'));
      final area = find.byKey(const ValueKey('search-area'));
      final rect = tester.getRect(editor);
      final narrow = tester.getSize(area).width;
      expect(tester.getRect(area).left - rect.right, OverlayLayout.gap);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(area));
      await tester.pump();
      expect(tester.getSize(area).width, narrow * 3);
      expect(tester.getRect(editor), rect);
      expect(market.requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 360));
      await tester.pumpAndSettle();
      expect(find.text('Лавка#1'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(find.byType(Checkbox).first));
      await tester.pumpAndSettle();
      expect(tester.getSize(area).width, narrow);
      expect(find.text('Средняя'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(area));
      await tester.pump(const Duration(seconds: 1));
      expect(market.requests, hasLength(1));
      await mouse.removePointer();
    },
  );

  testWidgets(
    'hovering over a hybrid checkbox highlights the full row without moving its text',
    (tester) async {
      await show(tester, 'flask');
      final label = find.text('Мгновенное восстановление');
      final rect = tester.getRect(label);
      final check = hybridCheckbox();
      final old = tester.widget<Checkbox>(check).side;
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(check));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(check).side, isNot(old));
      expect(tester.widget<Checkbox>(check).splashRadius, 0);
      expect(tester.getRect(label), rect);
      await mouse.moveTo(tester.getCenter(label));
      await tester.pumpAndSettle();
      expect(tester.getRect(label), rect);
      expect(tester.widget<Checkbox>(check).side, isNot(old));
      await mouse.removePointer();
    },
  );
}
