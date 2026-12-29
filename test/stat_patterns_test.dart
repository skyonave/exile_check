import 'dart:io';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/stat_aliases.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:exile_check/parser/modifier_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ItemParser();
  const head = 'Item Class: Gloves\nRarity: Rare\nSample\nGloves\n--------\n';
  test('learned descriptions keep the official inverse bounds', () {
    final item = parser.tryParse(
      '$head{ Prefix Modifier }\n12% reduced Attack Speed',
    )!;
    final stat = Criterion.from(item).singleWhere((f) => f.line != null)
      ..enabled = true;
    final aliases = StatAliases(File('unused'), DateTime.now)
      ..observe('8% reduced Attack Speed', 'explicit.stat_123');
    final index = StatIndex([
      {'id': 'explicit.stat_123', 'text': '#% increased Attack Speed'},
    ], aliases: aliases);
    expect(index.resolve(stat), 'explicit.stat_123');
    expect(index.bounds(stat), {'max': -12});
  });
  test('folded text and markers do not split a wrapped stat', () {
    final stat = parseModifier(null, [
      '+35 to maximum',
      'Life(...) (implicit)',
    ]);
    expect(stat.lines.single.text, '+35 to maximum Life');
  });
  test('any wrap within a known sentence, including next to a real hybrid', () {
    const text =
        'Bolts fired by Crossbow Attacks have 35(30-40)% chance to not expend Ammunition if you\'ve Reloaded Recently';
    for (final m in RegExp(' ').allMatches(text)) {
      final mod = parseModifier('{ Prefix Modifier }', [
        text.substring(0, m.start),
        text.substring(m.end),
        '+24 to maximum Life',
      ]);
      expect(mod.lines.map((l) => l.text), [text, '+24 to maximum Life']);
      expect(mod.lines.first.rolls.single.value, 35);
    }
  });
  test('three lines form one stat without consuming the literal interval', () {
    final item = parser.tryParse(
      '$head{ Unique Modifier }\nAlternating every 5 seconds:\n12% increased Armour\n15% increased Evasion Rating',
    )!;
    expect(item.modifiers.single.lines, hasLength(1));
    final stat = Criterion.from(item).single;
    expect(stat.line!.rolls.map((r) => r.value), [12, 15]);
    expect(stat.value, isNull);
  });
  test('wrapped marker without brace headers', () {
    final item = parser.tryParse(
      '$headУдары этим оружием из засады накладывают оскверненную кровь\nпри нанесении удара в размере 29% от урона (implicit)',
    )!;
    expect(item.otherLines, isEmpty);
    expect(Criterion.from(item).single.value, 29);
  });
  test(
    'identical wrapped alternatives require at least one with the same bounds',
    () {
      const label =
          '#% increased Rarity of Items found\nYour other Modifiers to Rarity of Items found do not apply';
      final item = parser.tryParse(
        '$head{ Prefix Modifier }\n${label.replaceAll('#', '30')}',
      )!;
      final stat = Criterion.from(item).singleWhere((f) => f.line != null)
        ..enabled = true
        ..max = '37';
      final index = StatIndex([
        for (final id in ['explicit.a', 'explicit.b', 'crafted.c'])
          {'id': id, 'text': label},
      ]);
      final group = buildQuery(item, 'Gloves', [
        stat,
      ], index)['query']['stats'].last;
      expect(group['type'], 'count');
      expect(group['value'], {'min': 1});
      expect(group['filters'], [
        for (final id in ['explicit.a', 'explicit.b'])
          {
            'id': id,
            'value': {'min': 30, 'max': 37},
          },
      ]);
    },
  );
  test(
    'a previously unknown alias is learned by hash, only the strict result is priced and the mapping survives restart',
    () async {
      final dir = Directory.systemTemp.createTempSync('alias-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      var ref = false, probes = 0, searches = 0;
      final item = parser.tryParse(
        '$head{ Implicit Modifier }\nApplies a new effect\nworth 25(20-40)% of maximum Life',
      )!;
      final stat = Criterion.from(item).single..enabled = true;
      Future<Reply> fetch(Uri uri, {Json? body, String? etag}) async {
        if (uri.path.endsWith('/stats')) {
          return const Reply({
            'result': [
              {
                'entries': [
                  {'id': 'implicit.stat_123', 'text': 'New effect'},
                ],
              },
            ],
          });
        }
        if (body != null) {
          final filters = body['query']['stats'].single['filters'] as List;
          ref = filters.isEmpty;
          if (ref) {
            probes++;
            expect(body['query']['type'], 'Gloves');
          } else {
            searches++;
            expect(filters.single, {
              'id': 'implicit.stat_123',
              'value': {'min': 25},
            });
          }
          return const Reply({
            'result': ['entry'],
            'total': 1,
            'id': 'search',
          });
        }
        return Reply({
          'result': [
            {
              'id': 'entry',
              'item': {
                'typeLine': 'Gloves',
                'implicitMods': [
                  {
                    'hash': 'stat.implicit.stat_123',
                    'description':
                        'Applies a new effect\nworth 31% of maximum [Life]',
                  },
                ],
              },
              'listing': {
                'price': {'amount': ref ? 1 : 120, 'currency': 'divine'},
                'account': {'name': 'ExampleSeller'},
              },
            },
          ],
        });
      }

      for (var i = 0; i < 2; i++) {
        final trade = Trade(MarketCache(fetch, directory: dir));
        final result = await trade.search(PriceCheck(item, null), 'Test', [
          stat,
        ]);
        expect(result.lots.single.price, 120);
        expect(result.statIds, {'implicit.stat_123'});
      }
      expect(probes, 1);
      expect(searches, 2);
      final stored = dir
          .listSync()
          .whereType<File>()
          .singleWhere((f) => f.path.contains('aliases-'))
          .readAsStringSync();
      expect(stored, isNot(contains('ExampleSeller')));
      expect(stored, isNot(contains('Applies a new effect')));
    },
  );
}
