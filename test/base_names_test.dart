import 'dart:io';

import 'package:exile_check/catalog/artwork_store.dart';
import 'package:exile_check/catalog/base_names.dart';
import 'package:exile_check/catalog/poe_artwork.dart';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ItemParser();
  late Directory root;
  late PoeArtwork artwork;
  setUp(() {
    root = Directory.systemTemp.createTempSync('base-names-');
    artwork = PoeArtwork.withPages(
      (_) async => fail('Unexpected page request'),
      store: ArtworkStore(root, bundled: Directory('assets/artwork')),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'equipment prefixes are independent of class, order and quality',
    () async {
      for (final (category, name) in [
        ('Boots', 'Runeforged Wanderer Shoes'),
        ('Body Armours', 'Hardleather Coat'),
        ('Daggers', 'Ritual Dagger'),
        ('Traps', 'Mechanised Trap'),
        ('Boots', 'Runemastered Iron Greaves'),
      ]) {
        for (final prefix in [
          'Exceptional',
          'Superior Exceptional',
          'Exceptional Superior',
        ]) {
          final item = parser.tryParse(
            'Item Class: $category\nRarity: Normal\n$prefix $name\n--------\nSockets: S S\n--------\nItem Level: 82',
          )!;
          expect(item.baseType, name);
          final bases = await artwork.localBases(item);
          expect(matchBase(item, bases), name.toLowerCase());
          expect(bases, isNot(contains('wind dancer')));
          expect(bases, isNot(contains('lesser essence of abrasion')));
        }
      }
    },
  );

  test(
    'unknown prefix and magic suffix resolve using the class and Trade dictionaries',
    () async {
      var dictionaryReads = 0;
      final requests = <String>[];
      final cache = MarketCache((uri, {body, etag}) async {
        if (body == null) {
          dictionaryReads++;
          return const Reply({
            'result': [
              {
                'id': 'gem',
                'entries': [
                  {'type': 'Swift Runeforged Wanderer Shoes'},
                ],
              },
              {
                'id': 'armour',
                'entries': [
                  {'type': 'Wanderer Shoes'},
                  {'type': 'Runeforged Wanderer Shoes'},
                  {'type': 'Доспех из шкур роа'},
                  {'type': 'Руннокованый доспех из шкур роа'},
                ],
              },
            ],
          });
        }
        requests.add(body['query']['type'] as String);
        return const Reply({'id': 'test', 'total': 0, 'result': []});
      }, directory: root);
      for (final header in [
        'Item Class: Boots\nRarity: Normal\nSwift Runeforged Wanderer Shoes',
        'Item Class: Boots\nRarity: Magic\nSwift Runeforged Wanderer Shoes of Speed',
        'Класс предмета: Нательные доспехи\nРедкость: Волшебный\nЛёгкий руннокованый доспех из шкур роа ловкости',
      ]) {
        final item = parser.tryParse('$header\n--------\nItem Level: 82')!;
        final check = PriceCheck(item, null);
        expect(await artwork.resolve(check), isNotNull);
        await Trade(
          cache,
          localBases: artwork.localBases,
        ).search(check, 'Standard', const [], exactBase: true);
      }
      expect(requests, [
        'Runeforged Wanderer Shoes',
        'Runeforged Wanderer Shoes',
        'Руннокованый доспех из шкур роа',
      ]);
      expect(dictionaryReads, 2);
    },
  );

  test('ambiguous and partial names cannot silently widen a search', () async {
    final item = parser.tryParse(
      'Item Class: Boots\nRarity: Magic\nIron Greaves of Wanderer Shoes\n--------\nItem Level: 82',
    )!;
    expect(matchBase(item, ['Iron Greaves', 'Wanderer Shoes']), isNull);
    expect(matchBase(item, ['Iron Grea', 'Sho']), isNull);
    final cache = MarketCache((uri, {body, etag}) async {
      expect(body, isNull);
      return const Reply({
        'result': [
          {
            'id': 'armour',
            'entries': [
              {'type': 'Wanderer Shoes'},
            ],
          },
        ],
      });
    }, directory: root);
    final trade = Trade(cache, localBases: artwork.localBases);
    final variant = parser.tryParse(
      'Item Class: Boots\nRarity: Magic\nSwift Runeforged Wanderer Shoes\n--------\nItem Level: 82',
    )!;
    await expectLater(
      trade.search(
        PriceCheck(variant, null),
        'Standard',
        const <Criterion>[],
        exactBase: true,
      ),
      throwsA(isA<MarketError>()),
    );
  });
}
