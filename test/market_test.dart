import 'dart:convert';
import 'package:exile_check/catalog/trade_assets.dart';
import 'dart:io';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = ItemCatalog.fromJson(
    File('assets/catalog.json').readAsStringSync(),
  );
  PriceCheck parse(String text) {
    final item = const ItemParser().tryParse(text)!;
    return PriceCheck(item, catalog.lookup(item));
  }

  PriceCheck fixture(String name) =>
      parse(File('test/fixtures/$name.ru.txt').readAsStringSync());
  test(
    'T15 uses map totals independently of ilvl, monster level and affixes',
    () {
      final check = fixture('waystone');
      expect(check.ninjaOnly, isFalse);
      final item = check.item;
      final fs = Criterion.from(item);
      Json query() => buildQuery(item, item.baseType!, fs, null)['query'];
      expect(query().containsKey('type'), isFalse);
      expect(query()['filters']['type_filters']['filters'], {
        'category': {'option': 'map.waystone'},
        'rarity': {'option': 'rare'},
      });
      expect(query()['filters']['map_filters']['filters'], {
        'map_tier': {'min': 15, 'max': 15},
        'map_magic_monsters': {'min': 13},
        'map_rare_monsters': {'min': 19},
      });
      expect(query()['stats'][0]['filters'], isEmpty);
      expect(fs.where((f) => f.section == FilterSection.affixes), hasLength(4));
      for (final f in fs.where((f) => f.group == 'map_filters')) {
        f.enabled = true;
      }
      fs.firstWhere((f) => f.id == 'map_iir')
        ..min = '10'
        ..max = '25';
      fs.firstWhere((f) => f.id == 'map_magic_monsters').enabled = false;
      expect(query()['filters']['map_filters']['filters'], {
        'map_tier': {'min': 15, 'max': 15},
        'map_iir': {'min': 10, 'max': 25},
        'map_rare_monsters': {'min': 19},
        'map_packsize': {'min': 17},
        'map_bonus': {'min': 60},
        'map_revives': {'min': 2},
      });
      fs.firstWhere((f) => f.id == 'map_tier').min = '0';
      expect(query, throwsA(isA<MarketError>()));
    },
  );

  test(
    'magic waystone tier survives affixes and an explicit tier takes precedence',
    () {
      const raw = '''Item Class: Waystones
Rarity: Magic
Bitter Waystone (Tier 4) of Fire
--------
Monster Level: 68
Monster Rarity: +25% (augmented)
Monster Effectiveness: +28%
Item Rarity: +65%
Monster Pack Size: +10%
Revives Available: 0
Waystone Drop Chance: +95%
--------
Item Level: 82''';
      final item = parse(raw).item;
      final fs = Criterion.from(item);
      expect(fs.first.range, {'min': 4, 'max': 4});
      expect(fs.where((f) => f.enabled).map((f) => f.id), [
        'map_tier',
        'map_magic_monsters',
        'map_rare_monsters',
      ]);
      for (final f in fs.where((f) => f.group == 'map_filters')) {
        f.enabled = true;
      }
      final query = buildQuery(item, item.title, fs, null)['query'];
      expect(query['filters']['map_filters']['filters'], {
        'map_tier': {'min': 4, 'max': 4},
        'map_magic_monsters': {'min': 28},
        'map_rare_monsters': {'min': 25},
        'map_packsize': {'min': 10},
        'map_iir': {'min': 65},
        'map_bonus': {'min': 95},
        'map_revives': {'min': 0, 'max': 0},
      });
      final other = parse('$raw\nWaystone Tier: 5').item;
      expect(
        Criterion.from(other).singleWhere((f) => f.id == 'map_tier').value,
        5,
      );
      final tablet = parse(raw.replaceFirst('Waystones', 'Tablets')).item;
      expect(
        Criterion.from(tablet).where((f) => f.group == 'map_filters'),
        isEmpty,
      );
    },
  );

  test('missing or zero monster rarity never selects item rarity', () {
    for (final line in ['', 'Monster Rarity: +0%']) {
      final item = parse('''Item Class: Waystones
Rarity: Normal
Waystone (Tier 15)
--------
Item Rarity: +15%
Monster Effectiveness: +13%
$line''').item;
      final filters = Criterion.forSearch(item);
      final query = buildQuery(item, item.title, filters, null)['query'];
      expect(query['filters']['map_filters']['filters'], {
        'map_tier': {'min': 15, 'max': 15},
        'map_magic_monsters': {'min': 13},
      });
    }
  });

  PriceCheck cur(String name) => parse(
    'Item Class: Stackable Currency\nRarity: Currency\n$name Orb\n--------\nStack Size: 4/10',
  );
  late Directory dir;
  late DateTime time;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('market-test-');
    time = DateTime.utc(2026, 12, 24);
  });
  tearDown(() => dir.deleteSync(recursive: true));
  MarketCache cache(Send send) =>
      MarketCache(send, directory: dir, clock: () => time);
  test(
    'Overseer Tablet uses the rolled spirit hash and only selected bounds',
    () async {
      final check = fixture('tablet');
      final filters = Criterion.from(check.item);
      expect(filters.where((f) => f.enabled), isEmpty);
      expect(filters.where((f) => f.id == 'explicit'), hasLength(4));
      final uses = filters.singleWhere((f) => f.pseudo);
      expect(uses.min, '10');
      expect(filters.where((f) => f.id == 'implicit'), isEmpty);
      final requests = <Json>[];
      final trade = Trade(
        cache((uri, {body, etag}) async {
          if (body == null) {
            expect(uri.path, endsWith('/data/stats'));
            return const Reply({
              'result': [
                {
                  'entries': [
                    {
                      'id': 'explicit.stat_358129101',
                      'text':
                          'На карте можно встретить дополнительных духов азмири: #',
                    },
                    {
                      'id': 'explicit.stat_775597083',
                      'text':
                          'На карте можно встретить дополнительного духа азмири',
                    },
                    {
                      'id': 'explicit.stat_57434274',
                      'text':
                          '#% увеличение количества получаемого опыта на карте',
                    },
                    {
                      'id': 'explicit.stat_2065500219',
                      'text': '#% увеличение эффективности монстров',
                    },
                    {
                      'id': 'explicit.stat_4279535856',
                      'text':
                          'На карте с увеличенным на #% шансом можно встретить ларцы',
                    },
                  ],
                },
              ],
            });
          }
          requests.add(body['query']);
          return const Reply({'id': 'query', 'total': 0, 'result': []});
        }),
      );
      filters.last.enabled = true;
      await trade.search(
        check,
        'League',
        filters,
        identification: Identification.identified,
        exactBase: true,
      );
      final query = requests.single;
      expect(query['type'], 'Плитка Смотрителя');
      expect(query.containsKey('name'), isFalse);
      expect(query['filters']['type_filters']['filters'], {
        'rarity': {'option': 'rare'},
      });
      expect(query['stats'], [
        {
          'type': 'and',
          'filters': [
            {
              'id': 'explicit.stat_775597083',
              'value': {'min': 2},
            },
          ],
        },
      ]);
      time = time.add(const Duration(seconds: 5));
      for (final f in filters) {
        f.enabled = f.id != 'ilvl';
      }
      await trade.search(check, 'League', filters, exactBase: true);
      final stats = requests.last['stats'].single['filters'] as List;
      expect(
        {for (final s in stats) s['id']: s['value']['min']},
        {
          'pseudo.pseudo_number_of_uses_remaining': 10,
          'explicit.stat_57434274': 18,
          'explicit.stat_2065500219': 11,
          'explicit.stat_4279535856': 74,
          'explicit.stat_775597083': 2,
        },
      );
      uses.min = '1.5';
      expect(() => uses.range, throwsA(isA<MarketError>()));
    },
  );

  test('tablet count ranges select the rolled stat even at one encounter', () {
    for (final (plural, fixedText, rolledText, fixed, rolled) in [
      (
        'Azmeri Spirits',
        '# additional Azmeri Spirit',
        'an additional Azmeri Spirit',
        '358129101',
        '775597083',
      ),
      (
        'Strongboxes',
        '# additional Strongboxes',
        'an additional Strongbox',
        '3240183538',
        '3040603554',
      ),
      (
        'Essences',
        'an additional Essence',
        'an additional Essence',
        '395808938',
        '2162684861',
      ),
      (
        'Shrines',
        'an additional Shrine',
        'an additional Shrine',
        '1468737867',
        '3042527515',
      ),
    ]) {
      final index = StatIndex([
        {'id': 'explicit.stat_$fixed', 'text': 'Map contains $fixedText'},
        {'id': 'explicit.stat_$rolled', 'text': 'Map contains $rolledText'},
      ]);
      for (final count in ['1(1-2)', '2(1-2)', '2']) {
        final item = parse(
          'Item Class: Tablets\nRarity: Rare\nSample\nOverseer Tablet\n--------\n{ Suffix Modifier }\nMap contains $count additional $plural',
        ).item;
        final filter = Criterion.from(
          item,
        ).singleWhere((f) => f.id == 'explicit')..enabled = true;
        final q = buildQuery(item, item.baseType!, [filter], index)['query'];
        expect(
          q['filters']['type_filters']['filters']['category']['option'],
          'map.tablet',
        );
        expect(q['stats'].single['filters'].single, {
          'id': 'explicit.stat_$rolled',
          'value': {'min': int.parse(count[0])},
        });
      }
    }
  });

  test(
    'plain RU tablet copy keeps colon counts, ignores note and supports both single variants',
    () {
      final item = parse(
        'Класс предмета: Плитки\nРедкость: Редкий\nПример\nПлитка Смотрителя\n--------\nОсталось зарядов - 8\n--------\nНа карте можно встретить дополнительных духов азмири: 1\n--------\nПримечание: ~b/o 6 divine',
      ).item;
      final filters = Criterion.from(item);
      expect(filters, hasLength(2));
      expect(filters.first.min, '8');
      filters.last.enabled = true;
      final q = buildQuery(
        item,
        item.baseType!,
        filters,
        StatIndex([
          {
            'id': 'explicit.stat_358129101',
            'text': 'На карте можно встретить дополнительных духов азмири: #',
          },
          {
            'id': 'explicit.stat_775597083',
            'text': 'На карте можно встретить дополнительного духа азмири',
          },
        ]),
      );
      final or = q['query']['stats'].last;
      expect(or['type'], 'count');
      expect(or['value'], {'min': 1});
      expect(or['filters'], hasLength(2));
    },
  );

  test('tablet plurals retain counts and slower fog inverts the bound', () {
    final item = parse(
      'Item Class: Tablets\nRarity: Rare\nSample\nDelirium Tablet\n--------\n{ Prefix Modifier }\nMap contains 3(2-3) additional Rare Chests\n{ Suffix Modifier }\nDelirium Fog in Map dissipates 25(20-30)% slower',
    ).item;
    final filters = Criterion.from(item);
    for (final f in filters) {
      f.enabled = f.id == 'explicit';
    }
    final q = buildQuery(
      item,
      item.baseType!,
      filters,
      StatIndex([
        {
          'id': 'explicit.stat_231864447',
          'text': 'Map contains an additional Rare Chest',
        },
        {
          'id': 'explicit.stat_3350944114',
          'text': 'Delirium Fog in Map dissipates #% faster',
        },
      ]),
    );
    expect(q['query']['stats'].single['filters'], [
      {
        'id': 'explicit.stat_231864447',
        'value': {'min': 3},
      },
      {
        'id': 'explicit.stat_3350944114',
        'value': {'max': -25},
      },
    ]);
  });

  const currency = {
    'core': {
      'primary': 'divine',
      'rates': {'exalted': 292},
    },
    'items': [
      {'name': 'Exalted Orb', 'id': 'exalted'},
      {'name': 'Divine Orb', 'id': 'divine'},
    ],
    'lines': [
      {'id': 'exalted', 'primaryValue': 0.003425},
    ],
  };
  test(
    'one overview shared across items, parallel checks, restart, exact 4h TTL, 304 and stale fallback',
    () async {
      int calls = 0;
      Future<Reply> fetch(Uri uri, {Json? body, String? etag}) async {
        calls++;
        expect(uri.host, 'poe.ninja');
        expect(uri.queryParameters['type'], 'Currency');
        if (calls == 1) return const Reply(currency, etag: 'v1');
        expect(etag, 'v1');
        if (calls == 2) return const Reply(null, etag: 'v1', notModified: true);
        throw const SocketException('offline');
      }

      final service = Ninja(cache(fetch));
      Future<Quote?> quote(Ninja n, String name) =>
          n.quote(cur(name), 'League', () async => '$name Orb');
      final quotes = await Future.wait([
        quote(service, 'Divine'),
        quote(service, 'Exalted'),
      ]);
      expect(quotes.first!.label, '292 ex');
      expect(quotes.last!.currency, 'divine');
      expect(calls, 1);
      time = time.add(const Duration(hours: 3, minutes: 59, seconds: 59));
      final restart = Ninja(cache(fetch));
      expect((await quote(restart, 'Divine'))!.stale, isFalse);
      expect(calls, 1);
      time = time.add(const Duration(seconds: 1));
      expect((await quote(restart, 'Divine'))!.updated, time);
      expect(calls, 2);
      time = time.add(const Duration(hours: 5));
      expect(calls, 2);
      expect((await quote(restart, 'Divine'))!.stale, isTrue);
      expect((await quote(Ninja(cache(fetch)), 'Divine'))!.stale, isTrue);
      expect(calls, 3);
    },
  );
  test(
    'leagues are separate and only the exact unique and corruption match',
    () async {
      int calls = 0;
      final n = Ninja(
        cache((uri, {body, etag}) async {
          calls++;
          expect(uri.queryParameters['type'], 'UniqueArmours');
          return const Reply({
            'core': {'primary': 'divine'},
            'lines': [
              {
                'name': 'Jarngreipr',
                'baseType': 'Ringmail Gauntlets',
                'primaryValue': 120,
              },
              {
                'name': 'Jarngreipr',
                'baseType': 'Ringmail Gauntlets',
                'primaryValue': 2,
                'corrupted': true,
                'listingCount': 28,
              },
            ],
          });
        }),
      );
      for (final league in ['Standard', 'Temp', 'Temp']) {
        final q = await n.quote(
          fixture('gloves'),
          league,
          () async => 'Jarngreipr',
        );
        expect(q!.label, '2 div');
        expect(q.count, 28);
      }
      expect(calls, 2);
    },
  );
  test(
    'rare item never gets a generic price and a missed fetch has a cooldown',
    () async {
      int calls = 0;
      final n = Ninja(
        cache((uri, {body, etag}) async {
          if (++calls == 1) throw const SocketException('offline');
          return const Reply(currency);
        }),
      );
      Future<Quote?> check() =>
          n.quote(fixture('body'), 'League', () async => fail('translation'));
      await expectLater(check(), throwsA(isA<SocketException>()));
      await expectLater(check(), throwsA(isA<SocketException>()));
      expect(calls, 1);
      time = time.add(const Duration(minutes: 3));
      expect((await check())!.rateOnly, isTrue);
    },
  );
  test(
    'only selected stat and property sent, min/max and no clipboard text; fetch, dedup and link',
    () async {
      final check = fixture('body');
      final filters = Criterion.from(check.item);
      filters.firstWhere((f) => f.id == 'ev').enabled = true;
      filters.firstWhere((f) => f.label.contains('здоровья'))
        ..enabled = true
        ..min = '42,5'
        ..max = '60';
      int calls = 0;
      final t = Trade(
        cache((url, {body, etag}) async {
          calls++;
          expect(url.host, 'ru.pathofexile.com');
          if (url.path.endsWith('stats')) {
            return const Reply({
              'result': [
                {
                  'entries': [
                    {
                      'id': 'implicit.stat_10',
                      'text': '+# к максимуму здоровья',
                    },
                    {
                      'id': 'explicit.stat_20',
                      'text': '# к максимуму здоровья',
                    },
                  ],
                },
              ],
            });
          }
          if (body != null) {
            expect(url.pathSegments.last, 'League Name');
            final query = body['query'];
            expect(query['type'], isNull);
            expect(
              query['filters']['type_filters']['filters']['category']['option'],
              'armour.chest',
            );
            expect(query.containsKey('name'), isFalse);
            expect(query['stats'].single['filters'], [
              {
                'id': 'explicit.stat_20',
                'value': {'min': 42.5, 'max': 60},
              },
            ]);
            expect(query['filters']['equipment_filters']['filters'], {
              'ev': {'min': 257},
            });
            expect(body.toString(), isNot(contains('Демоническое отражение')));
            return Reply({
              'id': 'abc',
              'total': 49,
              'result': List.generate(11, (i) => 'id$i'),
            });
          }
          if (url.pathSegments.last == 'id10') {
            return const Reply({'result': []});
          }
          expect(url.pathSegments.last.split(',').length, 10);
          expect(url.queryParameters['query'], 'abc');
          return const Reply({
            'result': [
              null,
              {
                'item': {
                  'name': 'Чужой',
                  'ilvl': 42,
                  'explicitMods': ['+48 к силе'],
                },
                'listing': {
                  'account': {'name': 'abc#1234'},
                  'price': {'currency': 'exalted', 'amount': 2},
                },
              },
            ],
          });
        }),
      );
      final result = await t.search(check, 'League Name', filters);
      await t.search(check, 'League Name', filters);
      expect(
        calls,
        3,
      ); // Stats, search and one page. The repeat uses the cache.
      expect(result.more!.available, isTrue);
      await result.more!.next();
      expect(calls, 4);
      expect(result.more!.available, isFalse);
      expect(result.total, 49);
      expect(result.link?.pathSegments, [
        'ru',
        'trade',
        'search',
        'poe2',
        'League Name',
        'abc',
      ]);
      expect(result.lots.single.details, contains('+48 к силе'));
      expect(result.lots.single.seller, 'abc#1234');
    },
  );
  test('PoE 2 lot descriptions keep real rolls, tiers and legacy strings', () {
    const lot = Listing(1, 'exalted', 'seller', null, {
      'ilvl': 48,
      'corrupted': true,
      'properties': [
        {
          'name': '[Evasion|Уклонение]',
          'values': [
            ['240', 1],
          ],
        },
      ],
      'explicitMods': [
        '+90 к максимуму здоровья',
        {
          'description': '+27 к [Evasion|уклонению]',
          'mods': [
            {
              'tier': 'P4',
              'magnitudes': [
                {'min': '27', 'max': '38'},
              ],
            },
          ],
        },
      ],
    });
    expect(lot.details, [
      'Уровень предмета 48',
      'Уклонение 240',
      '+90 к максимуму здоровья',
      '+27 к уклонению  ·  P4 27–38',
      'Осквернено',
    ]);
  });
  test(
    'local weapon and defence stats are distinguished from global modifiers',
    () {
      final trap = fixture('trap').item, armour = fixture('body').item;
      final index = StatIndex([
        {'id': 'explicit.stat_53045048', 'text': '# к уклонению (На предмете)'},
        {'id': 'explicit.stat_2144192055', 'text': '# к уклонению'},
        for (final id in ['587431675', '2375316951'])
          {
            'id': 'explicit.stat_$id',
            'text': '#% повышение шанса критического удара',
          },
      ]);
      final crit = Criterion.from(
        trap,
      ).firstWhere((f) => f.label.contains('повышение шанса'));
      final ev = Criterion.from(
        armour,
      ).firstWhere((f) => f.label.contains('к уклонению'));
      expect(index.resolve(crit, item: trap), 'explicit.stat_2375316951');
      expect(index.resolve(ev, item: armour), 'explicit.stat_53045048');
      expect(index.resolve(ev, item: trap), 'explicit.stat_2144192055');
    },
  );

  test(
    'EN and RU instant flasks use one prefix with both trade conditions and inverted bounds',
    () {
      for (final lang in ['en', 'ru']) {
        final c = parse(
          File('test/fixtures/flask.$lang.txt').readAsStringSync(),
        );
        final en = lang == 'en';
        expect(c.item.english, en);
        final f = Criterion.from(c.item).singleWhere((r) => r.mod != null)
          ..enabled = true;
        final index = StatIndex([
          {
            'id': 'explicit.stat_700317374',
            'text': en
                ? '#% increased Amount Recovered'
                : '#% увеличение объёма восстановления',
          },
          {
            'id': 'explicit.stat_1526933524',
            'text': en ? 'Instant Recovery' : 'Мгновенное восстановление',
          },
        ]);
        final result = buildQuery(c.item, 'Base', [f.selectedCopy()], index);
        expect(result['query']['stats'].single['filters'], [
          {
            'id': 'explicit.stat_700317374',
            'value': {'max': -50},
          },
          {'id': 'explicit.stat_1526933524'},
        ]);
      }
    },
  );
  test('jewellery quality is an opt-in Trade minimum in both locales', () async {
    for (final (header, label, quality) in [
      (
        'Класс предмета: Кольца\nРедкость: Редкий\nГипнотический кастет\nРадужное кольцо',
        'Качество (свойства урона хаосом)',
        40,
      ),
      (
        'Класс предмета: Амулеты\nРедкость: Редкий\nРунное сердце\nЛунный амулет',
        'Качество (свойства урона от холода)',
        20,
      ),
      (
        'Item Class: Amulets\nRarity: Unique\nAstramentis\nStellar Amulet',
        'Quality (Attribute Modifiers)',
        16,
      ),
      ('Item Class: Belts\nRarity: Rare\nTest\nLeather Belt', 'Quality', 9),
    ]) {
      final check = parse(
        '$header\n--------\n$label: +$quality% (augmented)\n--------\nItem Level: 80',
      );
      expect(check.item.quality, quality);
      final filters = Criterion.from(check.item);
      final filter = filters.singleWhere((f) => f.id == 'quality');
      expect(filter.label, label);
      expect(filter.enabled, isFalse);
      expect(filter.section, FilterSection.base);
      filter.enabled = true;
      var sent = false;
      final trade = Trade(
        cache((uri, {body, etag}) async {
          sent = true;
          expect(
            body!['query']['filters']['type_filters']['filters']['quality'],
            {'min': quality},
          );
          return const Reply({'id': 'test', 'total': 0, 'result': []});
        }),
      );
      await trade.search(check, 'Standard', [filter]);
      expect(sent, isTrue);
      filter.enabled = false;
      final query = buildQuery(
        check.item,
        check.item.baseType!,
        filters,
        null,
      )['query'];
      expect(
        query['filters']['type_filters']['filters'],
        isNot(contains('quality')),
      );
    }
  });

  test(
    'catalyst quality stays separate from maximum quality and boosted rolls',
    () {
      final item = parse('''Класс предмета: Кольца
Редкость: Редкий
Нежелающая кайма
Кольцо с аметистом
--------
Качество (свойства урона хаосом): +40% (augmented)
--------
Уровень предмета: 80
--------
{ Собственное свойство — Хаос, Сопротивление — 40% увеличение }
+10(7-13)% к сопротивлению хаосу
--------
{ Расколотое Ремесленное Префикс "Повелевающая" (Уровень: 1) }
+20% к максимальному качеству — Неизменяемое значение
{ Очернённое Префикс "Пагубная" (Уровень: 2) — Урон, Хаос — 40% увеличение }
33(29-34)% увеличение урона хаосом''').item;
      final filters = Criterion.from(item);
      final cap = filters.singleWhere(
        (f) => f.label.contains('к максимальному качеству'),
      );
      expect(cap.enabled, isFalse);
      expect(cap.value, 20);
      final damage = filters.singleWhere(
        (f) => f.label.contains('увеличение урона хаосом'),
      );
      expect(damage.value, 33);
      expect(filters.singleWhere((f) => f.id == 'quality').range, {'min': 40});
      expect(
        filters.singleWhere((f) => f.mod?.kind == AffixKind.implicit).value,
        10,
      );
    },
  );

  test('catalyst labels in listings use the displayed quality', () {
    for (final name in [
      '[Quality|Качество] (свойства защиты)',
      'Quality (Life Modifiers)',
    ]) {
      final lot = Listing(1, 'chaos', 'Seller', null, {
        'properties': [
          {
            'name': name,
            'values': [
              ['+18%', 1],
            ],
          },
        ],
      });
      expect(lot.displayed['quality'], 18);
    }
  });

  test('trade comparison uses displayed values with current quality', () {
    const lot = Listing(1, 'chaos', 'Seller', null, {
      'extended': {'ev': 293, 'dps': 165.38},
      'properties': [
        {
          'name': '[Evasion|Уклонение]',
          'values': [
            ['244', 1],
          ],
        },
        {
          'name': 'Physical Damage',
          'values': [
            ['40-101', 1],
          ],
        },
        {
          'name': 'Lightning Damage',
          'values': [
            ['5-14', 6],
          ],
        },
        {
          'name': 'Attacks per Second',
          'values': [
            ['1.75', 0],
          ],
        },
      ],
    });
    expect(lot.indexedValue('ev'), 293);
    expect(lot.displayed['ev'], 244);
    expect(lot.displayed['dps'], 140);
    expect(lot.displayed['pdps'], 123.38);
    expect(lot.displayed['edps'], 16.63);
  });
  test('large currency stacks in both locales', () {
    for (final stack in ['1 234/5 000', '1,234/5,000']) {
      final c = parse(
        'Item Class: Stackable Currency\nRarity: Currency\nDivine Orb\n--------\nStack Size: $stack',
      );
      expect(c.item.properties.single.values, [1234, 5000]);
    }
  });
  test(
    'Exceptional is display-only on three-socket normal armour',
    () async {
      final check = parse(File('test/fixtures/coat.en.txt').readAsStringSync());
      expect(check.item.title, 'Exceptional Hardleather Coat');
      expect(check.item.baseType, 'Hardleather Coat');
      expect(check.item.sockets, ['S', 'S', 'S']);
      expect(check.item.itemLevel, 80);
      expect(check.item.quality, 15);
      final sockets = Criterion.from(
        check.item,
      ).singleWhere((f) => f.id == 'rune_sockets')..enabled = true;
      var calls = 0;
      final trade = Trade(
        cache((uri, {body, etag}) async {
          calls++;
          expect(uri.host, 'www.pathofexile.com');
          expect(body!['query']['type'], 'Hardleather Coat');
          expect(body['query']['filters']['equipment_filters']['filters'], {
            'total_augment_sockets': {'min': 3},
          });
          return const Reply({'id': 'test', 'total': 0, 'result': []});
        }),
      );
      await trade.search(check, 'Standard', [sockets], exactBase: true);
      expect(calls, 1);
      final plain = parse(
        'Item Class: Misc\nRarity: Normal\nExceptional Verisium\n--------\nItem Level: 1',
      );
      expect(plain.item.baseType, 'Exceptional Verisium');
    },
  );
  test(
    'Exceptional boots without Quality use the ordinary Trade type',
    () async {
      final check = parse(
        File('test/fixtures/boots.en.txt').readAsStringSync(),
      );
      expect(check.item.title, 'Exceptional Wanderer Shoes');
      expect(check.item.baseType, 'Wanderer Shoes');
      expect(check.item.quality, isNull);
      final filters = Criterion.from(check.item);
      for (final f in filters) {
        f.enabled = f.id == 'rune_sockets' || f.id == 'ilvl';
      }
      final trade = Trade(
        cache((uri, {body, etag}) async {
          expect(uri.host, 'www.pathofexile.com');
          final query = body!['query'];
          expect(query['type'], 'Wanderer Shoes');
          expect(query['filters']['type_filters']['filters'], {
            'rarity': {'option': 'normal'},
            'ilvl': {'min': 82},
          });
          expect(query['filters']['equipment_filters']['filters'], {
            'total_augment_sockets': {'min': 2},
          });
          return const Reply({'id': 'test', 'total': 0, 'result': []});
        }),
      );
      await trade.search(check, 'Standard', filters, exactBase: true);
    },
  );
  test(
    'magic exact base resolves the type without the affix and keeps ilvl',
    () async {
      final check = parse(
        File('test/fixtures/flask.en.txt').readAsStringSync(),
      );
      final level = Criterion.from(
        check.item,
      ).singleWhere((f) => f.id == 'ilvl')..enabled = true;
      final trade = Trade(
        cache((uri, {body, etag}) async {
          if (body == null) {
            expect(uri.path, '/api/trade2/data/items');
            return const Reply({
              'result': [
                {
                  'entries': [
                    {'type': 'Life Flask'},
                    {'type': 'Ultimate Life Flask'},
                  ],
                },
              ],
            });
          }
          final query = body['query'];
          expect(query['type'], 'Ultimate Life Flask');
          expect(query['filters']['type_filters']['filters'], {
            'rarity': {'option': 'magic'},
            'ilvl': {'min': 80},
          });
          return const Reply({'id': 'test', 'total': 0, 'result': []});
        }),
      );
      final result = await trade.search(check, 'Standard', [
        level,
      ], exactBase: true);
      expect(result.request!['query']['type'], 'Ultimate Life Flask');
    },
  );
  for (final phase in ['search', 'fetch', 'blocked']) {
    test('429 retains countdown and only a sent query at $phase', () async {
      Json? sent;
      final until = DateTime.now().add(const Duration(minutes: 2));
      final trade = Trade(
        cache((url, {body, etag}) async {
          if (body != null && phase != 'blocked') sent = body;
          if (body != null && phase == 'fetch') {
            return const Reply({
              'id': 'abc',
              'total': 1,
              'result': ['a'],
            });
          }
          throw MarketPause(
            'Trade',
            until,
            status: 429,
            blocked: phase == 'blocked',
          );
        }),
      );
      try {
        await trade.search(fixture('body'), 'Standard', [], exactBase: true);
        fail('Expected rate limit');
      } on TradePause catch (e) {
        expect(e.until, until);
        expect(e.status, 429);
        expect(e.phase, phase == 'fetch' ? 'fetch' : 'search');
        expect(e.request, sent);
        expect(e.request == null, phase == 'blocked');
      }
    });
  }
  test('400 retains the actual rejected Trade body and phase', () async {
    Json? sent;
    final trade = Trade(
      cache((url, {body, etag}) async {
        sent = body;
        throw MarketError.tooComplex;
      }),
    );
    try {
      await trade.search(fixture('body'), 'Standard', [], exactBase: true);
      fail('Expected rejection');
    } on TradeFailure catch (error) {
      expect(sent, isNotNull);
      expect(error.request, sent);
      expect(error.status, 400);
      expect(error.reason, 'query_too_complex');
      expect(error.phase, 'search');
    }
  });
  test(
    'Trade rejection distinguishes unknown bases without echoing response text',
    () async {
      final error = await MarketError.tradeRejection(
        Stream.fromIterable([
          '{"error":{"code":2,"message":"Unknown item '.codeUnits,
          'base type"}}'.codeUnits,
        ]),
      );
      expect(error, same(MarketError.unknownBase));
      expect(error.status, 400);
      for (final message in [
        'Запрос слишком сложный.',
        'Query is too complex.',
      ]) {
        final complex = await MarketError.tradeRejection(
          Stream.value(
            utf8.encode('{"error":{"code":2,"message":"$message private"}}'),
          ),
        );
        expect(complex.status, 400);
        expect(complex.message, contains('слишком сложный'));
        expect(complex.english, contains('too complex'));
        expect(complex.message, isNot(contains('private')));
      }
      for (final body in [
        '<html>private',
        '{"error":{"message":"private"}}',
        'x' * 8193,
      ]) {
        final other = await MarketError.tradeRejection(
          Stream.value(body.codeUnits),
        );
        expect(other.status, 400);
        expect(other, isNot(same(error)));
        expect(other.message, isNot(contains('private')));
      }
    },
  );
  test('Megalomaniac sends only the selected enchant to Trade', () async {
    const heavy = 'Allocates Heavy Drinker';
    const flesh = 'Allocates Necrotised Flesh';
    final check = parse('''Item Class: Jewels
Rarity: Unique
Megalomaniac
Diamond
--------
{ Unique Modifier }
$flesh()
$heavy(...)
--------
Corrupted''');
    final filters = Criterion.from(
      check.item,
    ).where((f) => f.line != null).toList();
    expect(filters.map((f) => f.label), [flesh, heavy]);
    final chosen = filters.last..enabled = true;
    expect(chosen.sourceChoices, isEmpty);
    chosen.setSource(ModSource.enchant, false);
    final requests = <Json>[];
    final trade = Trade(
      cache((uri, {body, etag}) async {
        if (body != null) {
          requests.add(body);
          return const Reply({'id': 'query', 'total': 0, 'result': []});
        }
        expect(uri.path, endsWith('/data/stats'));
        return Reply({
          'result': [
            {
              'entries': [
                for (final source in [
                  'explicit',
                  'crafted',
                  'fractured',
                  'enchant',
                ])
                  {'id': '$source.stat_2954116742|15617', 'text': heavy},
              ],
            },
          ],
        });
      }),
    );
    await trade.search(check, 'Conquerors of Wraeclast', filters);
    final query = requests.single['query'];
    expect(query['name'], 'Megalomaniac');
    expect(query['type'], 'Diamond');
    expect(query['stats'].single['filters'], [
      {'id': 'enchant.stat_2954116742|15617'},
    ]);
  });

  test(
    'plain jewel copy retains both passive choices without changing other stats',
    () {
      final item = parse('''Класс предмета: Самоцветы
Редкость: Уникальный
Мания величия
Алмаз
--------
Активирует Омертвевшая плоть
Активирует Выпивоха(…)
--------
Осквернено''').item;
      final filters = Criterion.from(
        item,
      ).where((f) => f.line != null).toList();
      expect(filters.map((f) => f.label), [
        'Активирует Омертвевшая плоть',
        'Активирует Выпивоха',
      ]);
      expect(filters.map((f) => f.id), ['enchant', 'enchant']);
      final other = parse('''Item Class: Jewels
Rarity: Unique
From Nothing
Diamond
--------
{ Unique Modifier }
Giant's Blood()
{ Unique Modifier }
Allocates 2 Sinister Jewel sockets''').item;
      expect(
        Criterion.from(other).where((f) => f.line != null).map((f) => f.id),
        ['explicit', 'explicit'],
      );
    },
  );

  test(
    'Megalomaniac passives are separate enchant filters in RU and EN',
    () async {
      for (final en in [false, true]) {
        final check = en
            ? parse('''Item Class: Jewels
Rarity: Unique
Megalomaniac
Diamond
--------
Limited to: 1
--------
Item Level: 81
--------
{ Enchant Modifier }
Allocates Flashy Parrying()
{ Enchant Modifier }
Allocates Piercing Ice(...)
--------
Corrupted''')
            : fixture('megalomaniac');
        final names = {
          '64851': en
              ? 'Allocates Flashy Parrying'
              : 'Активирует Эффектное парирование',
          '9421': en ? 'Allocates Piercing Ice' : 'Активирует Пронзающий лёд',
        };
        final filters = Criterion.from(
          check.item,
        ).where((f) => f.line != null).toList();
        expect(filters.map((f) => f.label), names.values);
        expect(filters.map((f) => f.id), ['enchant', 'enchant']);
        expect(check.item.itemLevel, 81);
        expect(check.item.flags, contains(ItemFlag.corrupted));
        final index = StatIndex([
          for (final entry in names.entries)
            for (final source in [
              'explicit',
              'crafted',
              'enchant',
              'fractured',
            ])
              {
                'id': '$source.stat_2954116742|${entry.key}',
                'text': entry.value,
              },
        ]);
        for (final selected in [0, 1, 2, 3]) {
          for (final (i, f) in filters.indexed) {
            f.enabled = (selected & (1 << i)) != 0;
          }
          final q = buildQuery(
            check.item,
            check.item.baseType!,
            filters,
            index,
          )['query'];
          expect(q['name'], en ? 'Megalomaniac' : 'Мания величия');
          expect(q['type'], en ? 'Diamond' : 'Алмаз');
          expect(q['filters']['misc_filters']['filters']['corrupted'], {
            'option': 'true',
          });
          expect(q['stats'].single['filters'], [
            if (selected.isOdd) {'id': 'enchant.stat_2954116742|64851'},
            if (selected >= 2) {'id': 'enchant.stat_2954116742|9421'},
          ]);
        }
      }
    },
  );
  test('Russian Trade duplicates Life and Mana damage on non-channelling skills', () {
    const damage =
        '#% увеличение урона от чар неподдерживаемыми умениями за каждые 100 максимума здоровья';
    const lifeCrit =
        '#% увеличение шанса критического удара чарами неподдерживаемыми умениями за каждые 100 максимума здоровья';
    const manaCrit =
        'Не-поддерживаемые умения имеют #% увеличение шанса критического удара чарами за каждые 100 максимума маны';
    final index = StatIndex([
      {'id': 'explicit.stat_3843734793', 'text': damage},
      {'id': 'explicit.stat_1027889455', 'text': damage},
      {'id': 'explicit.stat_170426423', 'text': lifeCrit},
      {'id': 'explicit.stat_1367999357', 'text': manaCrit},
    ]);
    for (final (name, crit, stat, critStat) in [
      ('Сфера мёртвых', lifeCrit, 1027889455, 170426423),
      ('Другой фокус', manaCrit, 3843734793, 1367999357),
    ]) {
      final item = parse('''Класс предмета: Фокусы
Редкость: Уникальный
$name
Священный фокус
--------
{ Уникальное свойство — Чары }
${crit.replaceFirst('#', '1')}
${damage.replaceFirst('#', '7')}''').item;
      final f = Criterion.from(item).singleWhere((f) => f.id == 'explicit')
        ..enabled = true;
      final query = buildQuery(item, item.baseType!, [f], index)['query'];
      final filters = query['stats'].single['filters'] as List;
      expect(filters.map((f) => f['id']), [
        'explicit.stat_$critStat',
        'explicit.stat_$stat',
      ]);
      expect(filters.last['value'], {'min': 7});
    }
  });
  test(
    'Spirit matches either identical Trade ID with the selected bounds and source',
    () {
      for (final (raw, template) in [
        (
          'Класс предмета: Амулеты\nРедкость: Редкий\nЛёд\nАмулет\n--------\n{ Префикс "Духа" }\n+51 к духу',
          '# к духу',
        ),
        (
          'Item Class: Amulets\nRarity: Rare\nEye\nGold Amulet\n--------\n{ Prefix Modifier "Pure" }\n+51 to Spirit',
          '# to Spirit',
        ),
      ]) {
        final item = parse(raw).item;
        final f = Criterion.from(item).singleWhere((f) => f.id == 'explicit')
          ..enabled = true
          ..max = '60';
        final index = StatIndex([
          for (final source in ['explicit', 'fractured', 'rune', 'implicit'])
            for (final id in [3981240776, 2704225257])
              {'id': '$source.stat_$id', 'text': template},
        ]);
        final groups =
            buildQuery(item, item.baseType!, [f], index)['query']['stats']
                as List;
        expect(groups.last, {
          'type': 'count',
          'value': {'min': 1},
          'filters': [
            for (final id in [3981240776, 2704225257])
              {
                'id': 'explicit.stat_$id',
                'value': {'min': 51, 'max': 60},
              },
          ],
        });
      }
    },
  );
  test('all attributes keeps both bounds within the selected source', () {
    for (final (raw, template) in [
      (
        'Класс предмета: Амулеты\nРедкость: Редкий\nЛёд\nАмулет\n--------\n{ Расколотое Суффикс }\n+10(8-12) ко всем характеристикам',
        '# ко всем характеристикам',
      ),
      (
        'Item Class: Amulets\nRarity: Rare\nEye\nGold Amulet\n--------\n{ Fractured Suffix Modifier }\n+10 to all Attributes',
        '# to all Attributes',
      ),
    ]) {
      final item = parse(raw).item;
      final f =
          Criterion.from(item).singleWhere((f) => f.line != null && !f.pseudo)
            ..enabled = true
            ..max = '12';
      final index = StatIndex([
        for (final domain in ['explicit', 'fractured', 'rune'])
          for (final id in [1379411836, 2897413282])
            {'id': '$domain.stat_$id', 'text': template},
      ]);
      for (final domain in ['explicit', 'fractured']) {
        if (domain == 'fractured') f.setFractured(true);
        final groups =
            buildQuery(item, item.baseType!, [f], index)['query']['stats']
                as List;
        expect(groups.first['filters'], isEmpty);
        expect(groups.last, {
          'type': 'count',
          'value': {'min': 1},
          'filters': [
            for (final id in [1379411836, 2897413282])
              {
                'id': '$domain.stat_$id',
                'value': {'min': 10, 'max': 12},
              },
          ],
        });
      }
    }
  });
  test('inline and wrapped links preserve meaningful parentheses and rolls', () {
    final item = parse(
      'Item Class: Jewels\nRarity: Unique\nFrom Nothing\nDiamond\n--------\n{ Unique Modifier }\nPassives in Radius of Giant\'s Blood(…)\ncan be Allocated without being connected to your tree\n{ Unique Modifier }\n+42(35-45) to Armour (Local)',
    ).item;
    final stats = Criterion.from(
      item,
    ).where((f) => f.line != null && !f.pseudo).toList();
    expect(stats.first.additional, isEmpty);
    expect(
      stats.first.label,
      "Passives in Radius of Giant's Blood can be Allocated without being connected to your tree",
    );
    expect(stats.last.line!.text, '+42(35-45) to Armour (Local)');
    expect(stats.last.value, 42);
  });
  test('passive homonyms require a choice before posting a search', () async {
    final check = parse(
      'Класс предмета: Амулеты\nРедкость: Редкий\nЛёд\nАмулет\n--------\n{ Улучшение }\nАктивирует Разрушение()',
    );
    final f = Criterion.from(
      check.item,
    ).singleWhere((f) => f.line != null && !f.pseudo)..enabled = true;
    expect(f.id, 'enchant');
    const options = {
      'enchant.stat_2954116742|8483': 'Allocates Ruin',
      'enchant.stat_2954116742|35220': 'Allocates Ruination',
    };
    var posts = 0;
    final trade = Trade(
      cache((uri, {body, etag}) async {
        if (body != null) {
          posts++;
          expect(body['query']['stats'].single['filters'], [
            {'id': options.keys.last},
          ]);
          return const Reply({'id': 'query', 'total': 0, 'result': []});
        }
        expect(uri.path, endsWith('/data/stats'));
        return Reply({
          'result': [
            {
              'entries': [
                for (final e in options.entries)
                  {
                    'id': e.key,
                    'text': uri.host.startsWith('ru.')
                        ? 'Активирует Разрушение'
                        : e.value,
                  },
              ],
            },
          ],
        });
      }),
    );
    await expectLater(
      trade.search(check, 'League', [f]),
      throwsA(
        isA<AmbiguousPassive>().having((e) => e.names, 'translations', options),
      ),
    );
    expect(posts, 0);
    f.passiveChoice = options.entries.last;
    await trade.search(check, 'League', [f]);
    expect(posts, 1);
    f.enabled = false;
    expect(f.passiveChoice, isNull);
  });
  test('unidentified unique uses the selected name and matching base', () {
    final item = parse(
      'Класс предмета: Пояса\nРедкость: Уникальный\nСкрытое имя\nПрактичный ремень\n--------\nНе опознано',
    ).item;
    expect(item.needsUniqueChoice, isTrue);
    expect(
      () => buildQuery(item, 'Практичный ремень', [], null),
      throwsA(isA<MarketError>()),
    );
    final query = buildQuery(
      item,
      'Практичный ремень',
      [],
      null,
      identification: Identification.unidentified,
      uniqueName: 'Волшебная кровь',
    )['query'];
    expect(query['name'], 'Волшебная кровь');
    expect(query['type'], 'Практичный ремень');
    expect(query['filters']['misc_filters']['filters']['identified'], {
      'option': 'false',
    });
  });
  test('invalid or ambiguous selection cannot issue a broad search', () {
    final c = fixture('body');
    final f = Criterion.from(c.item).firstWhere((f) => f.line != null)
      ..enabled = true;
    final index = StatIndex([
      for (final id in [1, 2])
        {'id': 'explicit.stat_$id', 'text': f.line!.template},
    ]);
    expect(
      () => buildQuery(c.item, 'Base', [f], index),
      throwsA(isA<MarketError>()),
    );
    expect(
      () => buildQuery(c.item, 'Base', [f], StatIndex([])),
      throwsA(isA<MarketError>()),
    );
    f.max = '2';
    expect(() => f.range, throwsA(isA<MarketError>()));
  });
  test(
    'DPS computed from final displayed damage and hybrid lines share one checkbox',
    () {
      final f = Criterion.from(fixture('trap').item);
      expect(f.firstWhere((x) => x.id == 'pdps').value, 84);
      expect(f.firstWhere((x) => x.id == 'edps').value, 89.25);
      expect(f.firstWhere((x) => x.id == 'dps').value, 173.25);
      final hybrid = f.singleWhere((x) => x.mod?.name == 'Деканский');
      expect(hybrid.parts.map((x) => x.value), [42, 82]);
      expect(f.firstWhere((x) => x.id == 'rune_sockets').value, 2);
    },
  );
  test(
    'all five Wombgifts support exact Trade searches and Breach quotes in RU and EN',
    () async {
      final assets = TradeAssets.fromJson(
        File('assets/artwork/trade.json').readAsStringSync(),
      );
      final gifts = assets.all.where((a) => a.id.endsWith('-wombgift'));
      expect(gifts, hasLength(5));
      for (final gift in gifts) {
        for (final ru in [false, true]) {
          final name = ru ? gift.ru : gift.en;
          final item = parse(
            ru
                ? 'Класс предмета: Дары утробы\nРедкость: Валюта\n$name\n--------\nУровень предмета: 82'
                : 'Item Class: Wombgifts\nRarity: Normal\n$name\n--------\nItem Level: 82',
          ).item;
          final check = PriceCheck(item, null, asset: assets.forItem(item));
          expect(check.asset?.id, gift.id);
          expect(check.overview('Test')?.queryParameters['type'], 'Breach');
          expect(check.ninjaOnly, isFalse);
          final requests = <Json>[];
          final trade = Trade(
            cache((uri, {body, etag}) async {
              expect(
                uri.host,
                ru ? 'ru.pathofexile.com' : 'www.pathofexile.com',
              );
              expect(uri.path, endsWith('/search/poe2/Test'));
              requests.add(body!);
              return const Reply({'id': 'query', 'total': 0, 'result': []});
            }),
          );
          final filters = Criterion.from(item);
          await trade.search(
            check,
            'Test',
            filters,
            identification: Identification.identified,
          );
          final query = requests.single['query'];
          expect(query['type'], name);
          expect(query['filters'], {
            'type_filters': {
              'filters': {
                'ilvl': {'min': 82},
              },
            },
          });
          expect(query['stats'].single['filters'], isEmpty);
          filters.single.enabled = false;
          expect(
            buildQuery(item, name, filters, null)['query']['filters'],
            isEmpty,
          );
        }
      }
    },
  );

  test('Wombgift without a level searches its type without a made-up level', () {
    final check = parse(
      'Item Class: Stackable Currency\nRarity: Currency\nLavish Wombgift\n--------\nStack Size: 1/10',
    );
    expect(check.ninjaOnly, isFalse);
    final filters = Criterion.from(check.item);
    expect(filters, isEmpty);
    final query = buildQuery(
      check.item,
      check.item.baseType!,
      filters,
      null,
    )['query'];
    expect(query['type'], 'Lavish Wombgift');
    expect(query['filters'], isEmpty);
  });

  test('ordinary currency cannot call Trade', () async {
    final t = Trade(cache((url, {body, etag}) async => fail('Trade called')));
    expect((await t.search(cur('Divine'), 'Test', [])).lots, isEmpty);
  });

  test('same cached rates give chaos and inverse mirror per divine', () async {
    int calls = 0;
    final n = Ninja(
      cache((uri, {body, etag}) async {
        calls++;
        return const Reply({
          'core': {
            'primary': 'divine',
            'rates': {'chaos': 23.3, 'exalted': 292},
          },
          'lines': [
            {'id': 'mirror', 'primaryValue': 1953},
          ],
        });
      }),
    );
    final rates = await n.rates('Test');
    expect(rates.perDiv['mirror'], 1 / 1953);
    expect(rates.perDiv['chaos'], 23.3);
    expect(
      rates.convert(Quote(292, 'exalted', time), 'chaos'),
      closeTo(23.3, .001),
    );
    await n.rates('Test');
    expect(calls, 1);
  });

  test('fractured hybrids change both IDs, corruption is independent', () {
    final c = parse(
      File(
        'test/fixtures/trap.ru.txt',
      ).readAsStringSync().replaceFirst('{ Префикс', '{ Расколотое Префикс'),
    );
    final f = Criterion.from(c.item).singleWhere(
      (f) => f.mod?.sources.contains(ModSource.fractured) == true,
    )..enabled = true;
    expect(f.canSwitchFracture, isTrue);
    final index = StatIndex([
      for (final id in ['fractured', 'explicit'])
        for (final (i, p) in f.parts.indexed)
          {'id': '$id.stat_$i', 'text': p.line!.template},
    ]);
    for (final option in Corruption.values) {
      for (final fractured in [true, false]) {
        f.setFractured(fractured);
        final copy = f.selectedCopy();
        f.setFractured(!fractured);
        final q = buildQuery(
          c.item,
          'Base',
          [copy],
          index,
          corruption: option,
        )['query'];
        expect(rows(q['stats'][0]['filters']).map((r) => r['id']), [
          for (var i = 0; i < 2; i++)
            '${fractured ? 'fractured' : 'explicit'}.stat_$i',
        ]);
        expect(
          q['filters']['misc_filters']?['filters']['corrupted']['option'],
          option == Corruption.any
              ? null
              : (option == Corruption.corrupted).toString(),
        );
      }
    }
  });

  test('Trade may include fractured properties inside explicitMods', () {
    final lot = Listing(1, 'exalted', 'Test', null, {
      'explicitMods': [
        {
          'hash': 'stat.fractured.stat_3299347043',
          'description': '+65 to maximum Life',
        },
      ],
    });
    expect(lot.modifiers.single.source, 'fractured');
    expect(lot.modifiers.single.id, 'fractured.stat_3299347043');
  });
  test(
    'exchange items bypass Trade including essences',
    () async {
      final trade = Trade(
        cache((url, {body, etag}) async => fail('Unexpected Trade request')),
      );
      final result = await trade.search(
        PriceCheck(
          parse(
            'Item Class: Stackable Currency\nRarity: Currency\nLesser Essence of the Body\n--------\nStack Size: 4/10',
          ).item,
          null,
          asset: const TradeAsset(
            'lesser-essence-of-the-body',
            'Lesser Essence of the Body',
            'Малая сущность тела',
            '',
            'Essences',
          ),
        ),
        'Test',
        [],
      );
      expect(result.lots, isEmpty);
    },
  );

  test(
    'identified unique can use its name alone and unid keeps the name but hides affixes',
    () {
      final unique = fixture('gloves').item;
      final named = buildQuery(
        unique,
        unique.baseType!,
        [],
        null,
        identification: Identification.identified,
      )['query'];
      expect(named['name'], 'Ярнгрейпр');
      expect(named['type'], unique.baseType);
      expect(
        named['filters']['misc_filters']['filters']['identified']['option'],
        'true',
      );
      final affix = Criterion.from(unique).firstWhere((f) => f.line != null)
        ..enabled = true;
      final hidden = buildQuery(
        unique,
        unique.baseType!,
        [affix],
        null,
        identification: Identification.unidentified,
      )['query'];
      expect(hidden['name'], 'Ярнгрейпр');
      expect(hidden['type'], unique.baseType);
      expect(hidden['stats'].single['filters'], isEmpty);
      expect(
        hidden['filters']['misc_filters']['filters']['identified']['option'],
        'false',
      );
      expect(affix.enabled, isTrue);
    },
  );

  test('no recovery prose in Trade, including legacy RU and EN flasks', () {
    for (final text in [
      'Восстанавливает 552 (augmented) здоровья за 3 сек.',
      'Recovers 552 (augmented) Life over 3 Seconds',
    ]) {
      final raw =
          'Item Class: Life Flasks\nRarity: Magic\nBubbling Flask\n--------\n$text\n--------\nItem Level: 80';
      expect(Criterion.from(parse(raw).item).map((f) => f.id), ['ilvl']);
    }
  });

  test(
    'only fetch the first ten until requested and keep their mean',
    () async {
      var fetches = 0;
      final trade = Trade(
        cache((url, {body, etag}) async {
          if (body != null) {
            return Reply({
              'id': 'test',
              'total': 60,
              'result': List.generate(60, (i) => '$i'),
            });
          }
          final ids = url.pathSegments.last.split(',');
          expect(ids, List.generate(10, (i) => '${10 * fetches + i}'));
          fetches++;
          return Reply({
            'result': [
              for (final id in ids.reversed)
                {
                  'id': id,
                  'item': {'name': 'item$id'},
                  'listing': {
                    'price': {
                      'currency': 'exalted',
                      'amount': int.parse(id) + 1,
                    },
                  },
                },
            ],
          });
        }),
      );
      final results = await trade.search(fixture('gloves'), 'Standard', []);
      expect(fetches, 1);
      expect(results.total, 60);
      expect(results.lots.map((l) => l.price), List.generate(10, (i) => i + 1));
      const mean = (value: 5.5, count: 10, currency: 'exalted');
      expect(results.average(null), mean);
      final pages = results.more!;
      await pages.next();
      expect(fetches, 2);
      expect(pages.extra.map((l) => l.price), List.generate(10, (i) => i + 11));
      expect(results.average(null), mean);
    },
  );

  test(
    'converts only comparable lots and never changes the original prices',
    () {
      final rates = DivineRates({
        'divine': 1,
        'chaos': 20,
        'exalted': 300,
      }, time);
      const results = Results(4, [
        Listing(1, 'divine', 'a', null, {}),
        Listing(40, 'chaos', 'b', null, {}),
        Listing(900, 'exalted', 'c', null, {}),
        Listing(500, 'unknown', 'd', null, {}),
      ]);
      expect(results.average(rates), (value: 2, count: 3, currency: 'divine'));
      expect(results.average(rates, 'exalted'), (
        value: 600,
        count: 3,
        currency: 'exalted',
      ));
      expect(results.average(rates, 'chaos'), (
        value: 40,
        count: 3,
        currency: 'chaos',
      ));
      expect(results.lots.first.price, 1);
      expect(results.lots.last.converted(rates, 'chaos'), isNull);
    },
  );
  test(
    'unknown affix blocks the whole query instead of silently dropping selected stats',
    () async {
      var posts = 0;
      final trade = Trade(
        cache((url, {body, etag}) async {
          if (body == null) {
            return const Reply({
              'result': [
                {
                  'entries': [
                    {'id': 'explicit.life', 'text': '# к максимуму здоровья'},
                  ],
                },
              ],
            });
          }
          posts++;
          expect(
            body['query']['stats'].single['filters'].single['id'],
            'explicit.life',
          );
          return const Reply({'id': 'abc', 'total': 0, 'result': []});
        }),
      );
      final item = fixture('body');
      final fs = Criterion.from(
        item.item,
      ).where((f) => f.id == 'explicit').toList();
      for (final f in fs) {
        f.enabled = true;
      }
      await expectLater(
        trade.search(item, 'Standard', fs),
        throwsA(isA<MarketError>()),
      );
      expect(posts, 0);
      await trade.search(item, 'Standard', [fs.first]);
      await expectLater(
        trade.search(item, 'Standard', fs.skip(1).toList()),
        throwsA(isA<MarketError>()),
      );
      expect(posts, 1);
    },
  );
  test(
    'Ritual Dagger and Bloodletting Dagger share a numeric implicit despite a short Trade label',
    () {
      final ru = fixture('ritual_dagger').item;
      final en = parse("""Item Class: Daggers
Rarity: Rare
Spirit Etcher
Bloodletting Dagger
--------
{ Implicit Modifier }
Ambushing Hits with this Weapon inflict Corrupted Blood on
Hit equal to 23(21-37)% of Damage dealt""").item;
      const id = 'implicit.stat_435806025';
      for (final item in [
        ru,
        en,
        parse(ru.raw.replaceFirst(RegExp(r'кровь\r?\nпри'), 'кровь при')).item,
      ]) {
        final stat = Criterion.from(item).singleWhere((f) => f.id == 'implicit')
          ..enabled = true;
        final index = StatIndex([
          {
            'id': id,
            'text': item.english
                ? 'Ambushing Hits with this Weapon are Corrupting'
                : 'Удары этим оружием из засады оскверняют',
          },
        ]);
        expect(stat.parts, hasLength(1));
        expect(stat.value, 23);
        expect(stat.min, '23');
        stat.min = '25';
        stat.max = '36';
        final query = buildQuery(item, item.baseType!, [
          stat.selectedCopy(),
        ], index)['query'];
        expect(query['stats'].single['filters'], [
          {
            'id': id,
            'value': {'min': 25, 'max': 36},
          },
        ]);
        expect(
          query['filters']['type_filters']['filters']['category']['option'],
          'weapon.dagger',
        );
        expect(() => StatIndex([]).resolve(stat), throwsA(isA<MarketError>()));
      }
      final craft = Criterion.from(
        ru,
      ).singleWhere((f) => f.sourceChoices.contains(ModSource.crafted));
      final skillIndex = StatIndex([
        for (final domain in ['explicit', 'crafted'])
          {
            'id': '$domain.stat_3035140377',
            'text': '# к уровню всех умений атак',
          },
      ]);
      expect(skillIndex.resolve(craft), 'explicit.stat_3035140377');
      craft.setSource(ModSource.crafted, true);
      expect(
        skillIndex.resolve(craft.selectedCopy()),
        'crafted.stat_3035140377',
      );
      craft.setSource(ModSource.crafted, false);
      expect(
        skillIndex.resolve(craft.selectedCopy()),
        'explicit.stat_3035140377',
      );
    },
  );

  test(
    'one crafted toggle updates the full hybrid without losing edited bounds',
    () {
      final item = parse('''Item Class: Gloves
Rarity: Rare
Test
Iron Gauntlets
--------
{ Crafted Prefix Modifier "Sample" (Tier: 1) }
+45 to maximum Life
+12 to maximum Mana''').item;
      final f = Criterion.from(
        item,
      ).singleWhere((f) => f.sourceChoices.contains(ModSource.crafted));
      f.min = '39';
      f.additional.single.max = '20';
      final index = StatIndex([
        for (final domain in ['explicit', 'crafted']) ...[
          {'id': '$domain.life', 'text': '# to maximum Life'},
          {'id': '$domain.mana', 'text': '# to maximum Mana'},
        ],
      ]);
      for (final exact in [true, false]) {
        f.setSource(ModSource.crafted, exact);
        expect(f.enabled, isTrue);
        final domain = exact ? 'crafted' : 'explicit';
        final query = buildQuery(item, item.baseType!, [
          f.selectedCopy(),
        ], index)['query'];
        expect(query['stats'].single['filters'], [
          {
            'id': '$domain.life',
            'value': {'min': 39},
          },
          {
            'id': '$domain.mana',
            'value': {'min': 12, 'max': 20},
          },
        ]);
      }
    },
  );

  test(
    'a single dictionary entry spanning lines keeps the range of its numeric part',
    () {
      final item = parse("""Item Class: Gloves
Rarity: Unique
Test
Gloves
--------
{ Unique Modifier }
An effect
Grants 12(10-15)% increased Speed""").item;
      final stat = Criterion.from(item).single..enabled = true;
      stat.additional.single.min = '11';
      final index = StatIndex([
        {'id': 'explicit.test', 'text': 'An effect\nGrants #% increased Speed'},
      ]);
      final query = buildQuery(item, item.baseType!, [
        stat.selectedCopy(),
      ], index)['query'];
      expect(query['stats'].single['filters'], [
        {
          'id': 'explicit.test',
          'value': {'min': 11},
        },
      ]);
    },
  );

  test(
    'Mageblood sends copy minima without enumerating unrelated legacy IDs',
    () {
      final item = fixture('mageblood').item;
      final index = StatIndex([
        {'id': 'explicit.stat_264262054|5', 'text': 'Наследие - Золото'},
        {'id': 'explicit.stat_264262054|8', 'text': 'Наследие - Ртуть'},
        {
          'id': 'implicit.stat_1416292992',
          'text': 'Имеет # ячейку для оберегов',
        },
        {
          'id': 'implicit.stat_462041840',
          'text': '#% восстановления от флакона применяется мгновенно',
        },
        {
          'id': 'explicit.stat_3874491706',
          'text':
              '#% усиление эффекта всех Наследий волшебника за каждый имеющийся у вас дубликат Наследий волшебника',
        },
      ]);
      final filters = Criterion.from(item);
      final types = filters.where((f) => f.legacy);
      expect(types.map((f) => f.copies), [3, 1]);
      expect(types.first.line!.raw, contains('(...)'));
      for (final f in filters) {
        f.enabled = f.line != null;
      }
      List<List> groups() => [
        for (final selected in legacySearches(
          filters.where((f) => f.enabled).toList(),
        ))
          buildQuery(item, item.baseType!, selected, index)['query']['stats']
              as List,
      ];
      final stats = groups().first;
      expect(stats[0]['filters'], [
        {
          'id': 'implicit.stat_462041840',
          'value': {'min': 20},
        },
        {
          'id': 'implicit.stat_1416292992',
          'value': {'min': 2},
        },
        {
          'id': 'explicit.stat_264262054|5',
          'value': {'min': 3},
        },
        {'id': 'explicit.stat_264262054|8'},
        {
          'id': 'explicit.stat_3874491706',
          'value': {'min': 48},
        },
      ]);
      expect(stats, hasLength(1));
      for (final f in filters) {
        f.enabled = f.legacy || f.legacyEffect;
      }
      expect(
        groups().first.single['filters'],
        (stats.single['filters'] as List).skip(2),
      );
      types.last.enabled = false;
      expect(groups().single.single['filters'], [
        {'id': 'explicit.stat_264262054|5'},
        {
          'id': 'explicit.stat_3874491706',
          'value': {'min': 48},
        },
      ]);
    },
  );
  test(
    'English Mageblood accepts every distribution of the same legacy types',
    () {
      final index = StatIndex([
        {'id': 'explicit.stat_264262054|5', 'text': 'Legacy of Gold'},
        {'id': 'explicit.stat_264262054|8', 'text': 'Legacy of Quicksilver'},
      ]);
      for (final gold in [2, 3, 4]) {
        final mods = List.generate(
          4,
          (i) =>
              '{ Unique Modifier }\nLegacy of ${i < gold ? "Gold" : "Quicksilver"} — Unscalable Value',
        );
        final item = parse(
          'Item Class: Belts\nRarity: Unique\nMageblood\nUtility Belt\n--------\n${mods.join("\n")}',
        ).item;
        final filters = Criterion.from(
          item,
        ).where((f) => f.legacy).map((f) => f.selectedCopy()).toList();
        final distributions = <List<int>>[];
        for (final selection in legacySearches(filters)) {
          final stats =
              buildQuery(
                    item,
                    item.baseType!,
                    selection,
                    index,
                  )['query']['stats']
                  as List;
          final conditions = rows(stats.single['filters']);
          expect(conditions.map((e) => e['id']), [
            'explicit.stat_264262054|5',
            if (gold < 4) 'explicit.stat_264262054|8',
          ]);
          distributions.add([
            for (final c in conditions) object(c['value'])['min'] as int? ?? 1,
          ]);
        }
        expect(
          distributions,
          gold == 4
              ? [
                  [4],
                ]
              : [
                  [3, 1],
                  [2, 2],
                  [1, 3],
                ],
        );
      }
    },
  );
  test(
    'Mageblood merges disjoint Trade results, shares ten slots and pages on demand',
    () async {
      final check = fixture('mageblood');
      final filters = Criterion.from(check.item);
      for (final f in filters) {
        f.enabled = f.legacy || f.legacyEffect;
      }
      final requests = <List<int>>[];
      final batches = <int>[];
      final trade = Trade(
        cache((url, {body, etag}) async {
          if (url.path.endsWith('/stats')) {
            return const Reply({
              'result': [
                {
                  'entries': [
                    {
                      'id': 'explicit.stat_264262054|5',
                      'text': 'Наследие - Золото',
                    },
                    {
                      'id': 'explicit.stat_264262054|8',
                      'text': 'Наследие - Ртуть',
                    },
                    {
                      'id': 'explicit.stat_3874491706',
                      'text':
                          '#% усиление эффекта всех Наследий волшебника за каждый имеющийся у вас дубликат Наследий волшебника',
                    },
                  ],
                },
              ],
            });
          }
          if (body != null) {
            final conditions = rows(body['query']['stats'].single['filters']);
            requests.add([
              for (final c in conditions)
                object(c['value'])['min'] as int? ?? 1,
            ]);
            final id = requests.length;
            time = time.add(const Duration(seconds: 3));
            return Reply({
              'id': 'q$id',
              'total': 5,
              'result': List.generate(5, (i) => '${id}_$i'),
            });
          }
          final ids = url.pathSegments.last.split(',');
          batches.add(ids.length);
          expect(
            ids.every((id) => url.queryParameters['query'] == 'q${id[0]}'),
            isTrue,
          );
          return Reply({
            'result': [
              for (final id in ids)
                {
                  'id': id,
                  'item': {'name': id},
                  'listing': {
                    'price': {'currency': 'divine', 'amount': 10},
                  },
                },
            ],
          });
        }),
      );
      final result = await trade.search(check, 'Standard', filters);
      expect(requests, [
        [3, 1, 48],
        [2, 2, 48],
        [1, 3, 48],
      ]);
      expect(batches, [4, 3, 3]);
      expect(result.total, 15);
      expect(result.lots, hasLength(10));
      expect(result.legacyLinks, hasLength(3));
      expect(
        result.legacyLinks['Золото ×2 · Ртуть ×2']!.pathSegments.last,
        'q2',
      );
      expect(await trade.search(check, 'Standard', filters), same(result));
      expect(requests, hasLength(3));
      final pages = result.more!;
      for (var i = 0; i < 3; i++) {
        await pages.next();
      }
      expect(pages.available, isFalse);
      expect({
        ...result.lots.map((l) => l.title),
        ...pages.extra.map((l) => l.title),
      }, hasLength(15));
      expect(result.average(null)?.count, 10);
    },
  );
  test(
    'English Legacy clipboard omits tooltip markers, recognises plural charm slots',
    () {
      final item = parse("""Item Class: Belts
Rarity: Unique
Mageblood
Utility Belt
--------
{ Implicit Modifier }
Has 2(1-2) Charm Slots
--------
{ Unique Modifier }
Legacy of Quicksilver(...) — Unscalable Value""").item;
      final index = StatIndex([
        {'id': 'explicit.stat_264262054|8', 'text': 'Legacy of Quicksilver'},
        {'id': 'implicit.stat_1416292992', 'text': 'Has # Charm Slot'},
      ]);
      final filters = Criterion.from(item);
      expect(filters.last.legacy, isTrue);
      expect(index.resolve(filters.last), 'explicit.stat_264262054|8');
      expect(index.resolve(filters.first), 'implicit.stat_1416292992');
    },
  );
  test('Ancient Infuser uses Currency and can match on its id alone', () async {
    final assets = TradeAssets.fromJson(
      File('assets/artwork/trade.json').readAsStringSync(),
    );
    final asset = assets.named('Древний нагнетатель')!;
    final item = PriceCheck(cur('Divine').item, null, asset: asset);
    final ninja = Ninja(
      cache((url, {body, etag}) async {
        expect(url.queryParameters['type'], 'Currency');
        return const Reply({
          'core': {
            'primary': 'divine',
            'rates': {'exalted': 300},
          },
          'lines': [
            {'id': 'ancient-infuser', 'primaryValue': .1},
          ],
        });
      }),
    );
    expect((await ninja.quote(item, 'Test', () async => asset.en))!.value, 30);
  });

  test('RU/EN exchange catalog names including colons survive parsing', () {
    final assets = TradeAssets.fromJson(
      File('assets/artwork/trade.json').readAsStringSync(),
    );
    for (final asset in assets.all) {
      for (final name in [asset.ru, asset.en]) {
        final raw =
            'Item Class: Stackable Currency\nRarity: Currency\n$name\n--------\nStack Size: 1/10';
        final parsed = const ItemParser().tryParse(raw);
        expect(parsed, isNotNull, reason: name);
        expect(assets.forItem(parsed!)?.id, asset.id, reason: name);
      }
    }
    expect(
      assets.byId('hayoxis-soul-core-of-heatproofing')?.ninjaGroup,
      'SoulCores',
    );
    final gem = parse(
      'Item Class: Uncut Gems\nRarity: Currency\nUncut Support Gem\n--------\nLevel: 1',
    ).item;
    expect(assets.forItem(gem)?.id, 'uncut-support-gem-1');
  });
}
