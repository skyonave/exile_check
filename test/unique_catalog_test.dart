import 'dart:convert';
import 'dart:io';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/catalog/poe_artwork.dart';
import 'package:exile_check/catalog/artwork_store.dart';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final raw = File('assets/uniques.json').readAsStringSync();
  final catalog = ItemCatalog.fromJson(
    File('assets/catalog.json').readAsStringSync(),
    uniques: raw,
  );
  final exchange = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  late Directory dir;
  late PoeArtwork art;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('unique-check-');
    art = PoeArtwork.withPages(
      (url) async => fail('Unexpected $url'),
      store: ArtworkStore(dir, bundled: Directory('assets/artwork').absolute),
      images: (url) async => fail('Missing $url'),
    );
  });
  tearDown(() {
    art.close();
    dir.deleteSync(recursive: true);
  });

  PriceCheck check(
    String? name,
    String base, {
    bool en = true,
    String type = 'Gloves',
    bool corrupted = false,
  }) {
    final text = [
      if (en) ...[
        'Item Class: $type',
        'Rarity: Unique',
      ] else ...[
        'Класс предмета: $type',
        'Редкость: Уникальный',
      ],
      ?name,
      base,
      '--------',
      en ? 'Item Level: 80' : 'Уровень предмета: 80',
      if (name == null) ...['--------', en ? 'Unidentified' : 'Не опознано'],
      if (corrupted) ...['--------', en ? 'Corrupted' : 'Осквернено'],
    ].join('\n');
    final item = const ItemParser().tryParse(text)!;
    return PriceCheck.fromCatalog(item, catalog, asset: exchange.forItem(item));
  }

  test(
    'each EN/RU unique keeps its exact Trade pair, icon and overview through both search paths',
    () async {
      var now = DateTime.utc(2026);
      late String name, base;
      late bool en, hidden, corrupted;
      var posts = 0;
      final trade = Trade(
        MarketCache(
          (url, {body, etag}) async {
            expect(url.host, en ? 'www.pathofexile.com' : 'ru.pathofexile.com');
            if (body != null) {
              posts++;
              final q = body['query'];
              expect(q['name'], name);
              expect(q['type'], base);
              expect(
                q['filters']['misc_filters']['filters']['corrupted']['option'],
                corrupted.toString(),
              );
              expect(
                q['filters']['type_filters']['filters']['rarity']['option'],
                'unique',
              );
              expect(
                q['filters']['misc_filters']['filters']['identified']['option'],
                (!hidden).toString(),
              );
              expect(q['stats'].single['filters'], isEmpty);
              return const Reply({
                'id': 'found',
                'total': 1,
                'result': ['one'],
              });
            }
            expect(url.path, endsWith('/fetch/one'));
            return Reply({
              'result': [
                {
                  'id': 'one',
                  'item': {'name': name, 'typeLine': base},
                  'listing': {
                    'price': {'currency': 'divine', 'amount': 2},
                  },
                },
              ],
            });
          },
          directory: dir,
          clock: () => now,
        ),
      );
      final entries = jsonDecode(raw) as Json;
      final pairs = <(String, String)>{};
      for (final group in entries.entries) {
        for (final row in group.value) {
          expect(pairs.add((row[0], row[1])), isTrue);
          Uri? icon;
          for (en in [true, false]) {
            name = en ? row[0] : row[2];
            base = en ? row[1] : row[3];
            for (final state in [
              (false, false),
              (true, false),
              (false, true),
              (true, true),
            ]) {
              (hidden, corrupted) = state;
              final original = check(
                hidden ? null : name,
                base,
                en: en,
                type: en ? 'Equipment' : 'Снаряжение',
                corrupted: corrupted,
              );
              expect(original.item.needsUniqueChoice, hidden);
              if (hidden) expect(original.unique, isNull);
              final c = hidden ? original.selectUnique(name) : original;
              expect(c.asset, isNull);
              expect(c.ninjaOnly, isFalse);
              expect(c.category, group.key);
              expect(await art.englishName(c), row[0]);
              expect(await art.englishName(c, baseOnly: true), row[1]);
              if (!hidden) {
                final uri = await art.localIcon(c);
                expect(
                  uri?.scheme,
                  'file',
                  reason: '$name $base => ${await art.resolve(c)}',
                );
                icon ??= uri;
                expect(uri, icon);
              } else {
                expect(c.overview('Test'), isNull);
                expect(await art.resolve(c), isNotNull);
              }
              now = now.add(const Duration(seconds: 3));
              final result = await trade.search(
                c,
                'Test',
                Criterion.from(c.item),
                identification: hidden
                    ? Identification.unidentified
                    : Identification.identified,
              );
              expect(result.lots.single.name, name);
              expect(result.lots.single.base, base);
            }
          }
        }
      }
      expect(pairs.length, greaterThanOrEqualTo(850));
      expect(posts, pairs.length * 8);
    },
  );

  test(
    'both Russian Wings of Caelyn names select the current Trade variant',
    () {
      for (final name in ['Крылья Кейлин', 'Крылья Кейлина']) {
        for (final base in [
          'Ржавый большой шлем',
          'Рунномастерский ржавый большой шлем',
        ]) {
          final c = check(
            name,
            base,
            en: false,
            type: 'Шлемы',
            corrupted: true,
          );
          expect(c.unique!.en, 'Wings of Caelyn');
          expect(c.unique!.ru, 'Крылья Кейлина');
          expect(c.unique!.ruBase, base);
        }
      }
    },
  );

  test(
    'unidentified superior Morior Invictus keeps four sockets and the exact Trade base',
    () async {
      const text = '''Класс предмета: Нательные доспехи
Редкость: Уникальный
Образцовое Великолепное облачение
--------
Качество: +20% (augmented)
--------
Гнёзда: S S S S
--------
Уровень предмета: 84
--------
Не опознано''';
      const name = 'Мориор Инвиктус', base = 'Великолепное облачение';
      final item = const ItemParser().tryParse(text)!;
      final c = PriceCheck.fromCatalog(item, catalog);
      final trade = Trade(
        MarketCache((url, {body, etag}) async {
          expect(url.path, endsWith('/data/items'));
          return const Reply({
            'result': [
              {
                'entries': [
                  {
                    'name': name,
                    'type': base,
                    'flags': {'unique': true},
                  },
                ],
              },
            ],
          });
        }, directory: dir),
      );
      expect(item.needsUniqueChoice, isTrue);
      expect(await trade.uniqueNames(item), [name]);
      expect(c.variants.single.en, 'Morior Invictus');
      final chosen = c.selectUnique(name);
      expect(chosen.unique!.base, 'Grand Regalia');
      expect((await art.localIcon(chosen))?.scheme, 'file');
      final sockets = Criterion.from(item).singleWhere((f) => f.sockets)
        ..enabled = true;
      final query = buildQuery(
        item,
        item.baseType!,
        [sockets],
        null,
        identification: Identification.unidentified,
        uniqueName: chosen.uniqueFilter,
      )['query'];
      expect(query['name'], name);
      expect(query['type'], base);
      expect(
        query['filters']['misc_filters']['filters']['identified']['option'],
        'false',
      );
      expect(
        query['filters']['equipment_filters']['filters']['total_augment_sockets'],
        {'min': 4},
      );
    },
  );

  test(
    'unique quality prefixes keep the hidden name and Runemastered base distinct',
    () {
      final c = check(
        null,
        'Superior Runemastered Grand Regalia',
        type: 'Body Armours',
      );
      expect(c.item.needsUniqueChoice, isTrue);
      expect(c.variants.single.base, 'Runemastered Grand Regalia');
      final bare = const ItemParser().tryParse(
        'Item Class: Body Armours\nRarity: Unique\nSuperior Grand Regalia\n--------\nSockets: S S S S',
      )!;
      expect(bare.needsUniqueChoice, isTrue);
      expect(bare.baseType, 'Grand Regalia');
      final named = check(
        'Morior Invictus',
        'Superior Grand Regalia',
        type: 'Body Armours',
      );
      expect(named.item.needsUniqueChoice, isFalse);
      expect(named.unique!.en, 'Morior Invictus');
      expect(named.unique!.base, 'Grand Regalia');
    },
  );

  test(
    'same name and art do not mix normal, Runemastered and Runeforged prices',
    () async {
      final ninja = Ninja(
        MarketCache(
          (url, {body, etag}) async => const Reply({
            'core': {'primary': 'divine'},
            'lines': [
              {
                'name': 'Temporalis',
                'baseType': 'Silk Robe',
                'primaryValue': 10,
              },
              {
                'name': 'Temporalis',
                'baseType': 'Runemastered Silk Robe',
                'primaryValue': 500,
              },
              {
                'name': 'Temporalis',
                'baseType': 'Runemastered Silk Robe',
                'primaryValue': 50,
                'corrupted': true,
              },
              {
                'name': 'Blackbraid',
                'baseType': 'Fur Plate',
                'primaryValue': 15,
              },
              {
                'name': 'Blackbraid',
                'baseType': 'Runeforged Fur Plate',
                'primaryValue': 19,
              },
            ],
          }),
          directory: dir,
        ),
      );
      Future<num?> price(PriceCheck c) async => (await ninja.quote(
        c,
        'Test',
        () => art.englishName(c),
        translateBase: () => art.englishName(c, baseOnly: true),
      ))?.value;
      expect(
        await price(check('Темпоралис', 'Шелковое платье', en: false)),
        10,
      );
      expect(
        await price(
          check('Темпоралис', 'Рунномастерское шёлковое платье', en: false),
        ),
        500,
      );
      expect(
        await price(
          check(
            'Темпоралис',
            'Рунномастерское шёлковое платье',
            en: false,
            corrupted: true,
          ),
        ),
        50,
      );
      expect(
        await price(
          check('Чёрное плетение', 'Руннокованый меховой доспех', en: false),
        ),
        19,
      );
      expect(await price(check('Temporalis', 'Unknown Robe')), isNull);
      expect(uniqueCategory('Quivers'), 'UniqueArmours');
      expect(
        check('Клич искателя рун', 'Руническая вилка', en: false).unique!.base,
        'Runic Fork',
      );
      expect(
        check('Громовой кулак', 'Практичные обмотки', en: false).unique!.ru,
        'Кулаки грома',
      );
    },
  );

  test('plain copy exposes only known unique stats and keeps them opt-in', () {
    final item = const ItemParser().tryParse(
      'Класс предмета: Перчатки\nРедкость: Уникальный\nЯрнгрейпр\nКольчужные перчатки\n--------\n'
      'Уровень предмета: 80\n--------\n+38 к максимуму здоровья\n5% повышение скорости атаки\n--------\n'
      'Шёпот старых богов гудит в железе. Они требуют героя.\nПримечание: ~b/o 5 divine',
    )!;
    final filters = Criterion.from(item);
    final stats = filters.where((f) => f.line != null);
    expect(stats.map((f) => f.label), [
      '+38 к максимуму здоровья',
      '5% повышение скорости атаки',
    ]);
    expect(filters.where((f) => f.enabled), isEmpty);
    stats.first.enabled = true;
    final index = StatIndex([
      {'id': 'explicit.stat_3299347043', 'text': '+# к максимуму здоровья'},
    ]);
    final query = buildQuery(item, item.baseType!, filters, index)['query'];
    expect(query['stats'].single['filters'].single['value']['min'], 38);
  });

  test(
    'unique filters distinguish divisors, item domains and negative rolls',
    () {
      final index = StatIndex([
        for (final n in [10, 20, 25])
          {
            'id': 'explicit.stat_$n',
            'text': '#% increased Attack Speed per $n Dexterity',
          },
        {'id': 'explicit.stat_2582079000', 'text': 'Has # Charm Slot'},
        {'id': 'explicit.stat_1416292992', 'text': 'Has # Charm Slot'},
        {'id': 'explicit.stat_554899692', 'text': '# Charm Slot (Global)'},
        {
          'id': 'explicit.stat_644456512',
          'text': '#% reduced Flask Charges used',
        },
        {
          'id': 'explicit.stat_1256719186',
          'text': '#% increased Duration (Flask)',
        },
        {
          'id': 'explicit.stat_2541588185',
          'text': '#% increased Duration (Charm)',
        },
        {'id': 'explicit.stat_1416406066', 'text': '#% increased Spirit'},
        {'id': 'explicit.stat_3984865854', 'text': '#% increased Spirit'},
        {
          'id': 'explicit.stat_57434274',
          'text': '#% increased Experience gain',
        },
        {
          'id': 'explicit.stat_57434274',
          'text': '#% increased Experience gain in Map',
        },
        {
          'id': 'explicit.stat_3666934677',
          'text': '#% increased Experience gain',
        },
        {'id': 'explicit.stat_412462523', 'text': '#% more Attack Damage'},
        {
          'id': 'explicit.stat_3612464552',
          'text': 'You cannot be Frozen for # second after being Frozen',
        },
      ]);
      List stats(String type, String text) {
        final item = const ItemParser().tryParse(
          'Item Class: $type\nRarity: Unique\nName\nBase\n--------\n{ Unique Modifier }\n$text',
        )!;
        final filters = Criterion.from(item);
        filters.singleWhere((f) => f.line != null).enabled = true;
        return buildQuery(
          item,
          item.baseType!,
          filters,
          index,
        )['query']['stats'];
      }

      Json stat(String type, String text) =>
          stats(type, text).single['filters'].single;
      for (final n in [10, 20, 25]) {
        final s = stat('Gloves', '3% increased Attack Speed per $n Dexterity');
        expect(s['id'], 'explicit.stat_$n');
        expect(s['value'], {'min': 3});
      }
      expect(
        stat('Life Flasks', '15% increased Duration')['id'],
        'explicit.stat_1256719186',
      );
      expect(
        stat('Charms', '15% increased Duration')['id'],
        'explicit.stat_2541588185',
      );
      expect(
        stat('Body Armours', '20% increased Experience gain')['id'],
        'explicit.stat_3666934677',
      );
      expect(stat('Bows', '30% less Attack Damage')['value'], {'max': -30});
      expect(
        stat('Belts', 'Has +2 Charm Slots')['id'],
        'explicit.stat_2582079000',
      );
      expect(
        stat('Belts', 'Has 1 Charm Slot')['id'],
        'explicit.stat_1416292992',
      );
      expect(
        stat('Body Armours', '+1 Charm Slots')['id'],
        'explicit.stat_554899692',
      );
      expect(stat('Belts', '20% increased Flask Charges used')['value'], {
        'max': -20,
      });
      expect(
        stat(
          'Gloves',
          'You cannot be Frozen for 4 seconds after being Frozen',
        )['value'],
        {'min': 4},
      );
      final group = stats('Sceptres', '50% reduced Spirit').last;
      expect(group['type'], 'count');
      expect(group['filters'], hasLength(2));
      for (final filter in group['filters']) {
        expect(filter['value'], {'max': -50});
      }
    },
  );

  test('offline choices stay scoped to the exact base', () async {
    final c = check(null, 'Utility Belt');
    final trade = Trade(
      MarketCache(
        (url, {body, etag}) async => throw const SocketException('offline'),
        directory: dir,
      ),
    );
    final names = await trade.uniqueNames(c.item, variants: c.variants);
    expect(names, contains('Mageblood'));
    expect(names, isNot(contains('Headhunter')));
    expect(c.selectUnique('Headhunter').unique, isNull);
  });
}
