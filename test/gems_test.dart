import 'dart:io';
import 'package:exile_check/catalog/artwork_store.dart';
import 'package:exile_check/catalog/poe_artwork.dart';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/ninja.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final assets = TradeAssets.fromJson(
    File('assets/artwork/trade.json').readAsStringSync(),
  );
  PoeItem parse(String text) => const ItemParser().tryParse(text)!;
  PoeItem fixture(String name) =>
      parse(File('test/fixtures/$name.ru.txt').readAsStringSync());
  PriceCheck check(PoeItem item) =>
      PriceCheck(item, null, asset: assets.forItem(item));
  Json query(PoeItem item) => buildQuery(
    item,
    item.baseType!,
    Criterion.from(item),
    null,
    identification: Identification.identified,
  )['query'];

  test('lineage exchange matches both locales and caches by league', () async {
    final ru = fixture('lineage');
    final en = parse(
      "Item Class: Support Gems\nRarity: Gem\nDominus' Grasp\n--------\nSupport, Lineage, Projectile, Chaining\n--------\nRequires: Level 65",
    );
    final dir = Directory.systemTemp.createTempSync('gem-quote-');
    addTearDown(() => dir.deleteSync(recursive: true));
    var calls = 0;
    final ninja = Ninja(
      MarketCache((uri, {etag, body}) async {
        calls++;
        expect(uri.path, endsWith('/exchange/current/overview'));
        expect(uri.queryParameters['type'], 'LineageSupportGems');
        return Reply({
          'core': {
            'primary': 'divine',
            'rates': {'exalted': 300},
          },
          'lines': [
            {'id': 'dominus-grasp', 'primaryValue': .1},
          ],
        });
      }, directory: dir),
    );
    for (final item in [ru, en]) {
      final c = check(item);
      expect(item.isLineage, isTrue);
      expect(c.ninjaOnly, isTrue);
      expect(c.asset!.id, 'dominus-grasp');
      final q = await ninja.quote(c, 'Test', () async => c.asset!.en);
      expect(q!.value, 30);
      expect(q.rateOnly, isFalse);
    }
    expect(calls, 1);
    for (final a in assets.all.where((a) => a.group == 'LineageSupportGems')) {
      expect(assets.named(a.ru), a);
      expect(assets.named(a.en), a);
    }
  });

  test(
    'Glacial Cascade uses level 10, not required level 36, and 4 support sockets',
    () async {
      final item = fixture('skill_gem');
      expect(check(item).exchange, isFalse);
      final q = query(item);
      expect(q['type'], 'Ледяной каскад');
      expect(q['filters'], {
        'misc_filters': {
          'filters': {
            'gem_level': {'min': 10},
            'gem_sockets': {'min': 4},
            'corrupted': {'option': 'false'},
          },
        },
      });
      final art = PoeArtwork.withPages(
        (_) async => throw StateError('offline'),
        store: ArtworkStore(Directory('assets/artwork').absolute),
      );
      addTearDown(art.close);
      expect((await art.localIcon(check(item)))?.scheme, 'file');
    },
  );

  test('equipped gem bonuses are excluded from Trade in both languages', () {
    for (final item in [
      parse(
        'Класс предмета: Камни умений\nРедкость: Камень\nШквал клинков\n--------\nУровень: 22 (augmented)\n+2 к уровню от глобальных свойств (augmented)\nКачество: +20% (augmented)\n--------\nГнезда: G G G G G\n--------\nОсквернено',
      ),
      parse(
        'Item Class: Skill Gems\nRarity: Gem\nWhirling Blades\n--------\nLevel: 22 (augmented)\n+2 Levels from Global Modifiers (augmented)\nQuality: +25% (augmented)\n+5% Quality from Global Modifiers\n--------\nSockets: G G G G G\n--------\nCorrupted',
      ),
    ]) {
      expect(item.modifiers, isEmpty);
      final groups = query(item)['filters'];
      expect(groups['misc_filters']['filters'], {
        'gem_level': {'min': 20},
        'gem_sockets': {'min': 5},
        'corrupted': {'option': 'true'},
      });
      expect(groups, isNot(contains('type_filters')));
      final filters = Criterion.forSearch(item);
      final quality = filters.singleWhere((f) => f.id == 'quality');
      expect(quality.enabled, isFalse);
      quality.enabled = true;
      final selected = buildQuery(item, item.baseType!, filters, null)['query'];
      expect(selected['filters']['type_filters']['filters'], {
        'quality': {'min': 20},
      });
    }
  });

  test('ordinary support searches by full name, uncut uses exchange', () {
    final item = parse(
      'Item Class: Support Gems\nRarity: Gem\nMagnified Effect II\n--------\nSupport, AoE\n--------\nRequires: Level 36',
    );
    expect(check(item).exchange, isFalse);
    expect(query(item)['type'], 'Magnified Effect II');
    expect(Criterion.from(item), isEmpty);
    final uncut = parse(
      'Item Class: Uncut Skill Gems\nRarity: Gem\nUncut Skill Gem\n--------\nLevel: 20',
    );
    expect(check(uncut).category, 'UncutGems');
  });

  test('lot level comes from the gem property', () {
    const lot = Listing(1, 'divine', 'seller', null, {
      'ilvl': 0,
      'properties': [
        {
          'name': 'Уровень',
          'values': [
            ['20 (макс.)', 0],
          ],
        },
      ],
    });
    expect(lot.gemLevel, 20);
  });
}
