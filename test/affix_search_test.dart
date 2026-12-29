import 'dart:io';

import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const head = 'Item Class: Rings\nRarity: Rare\nSample\nGold Ring\n--------\n';
  const prefix = '{ Prefix Modifier }\n+60 to maximum Life';
  const suffix = '{ Suffix Modifier }\n+30% to Fire Resistance';
  PoeItem parse(String text) => const ItemParser().tryParse(text)!;
  List<Criterion> slots(PoeItem item) => Criterion.from(
    item,
  ).where((f) => f.section == FilterSection.emptyAffixes).toList();
  List<Json> stats(PoeItem item, List<Criterion> filters, [StatIndex? index]) =>
      rows(
        buildQuery(
          item,
          'Base',
          filters,
          index,
        )['query']['stats'].single['filters'],
      );

  test(
    'ordinary hybrid switches both stats and preserves independent bounds',
    () {
      final item = parse(File('test/fixtures/trap.ru.txt').readAsStringSync());
      final fs = Criterion.from(item);
      final hybrid = fs.singleWhere((f) => f.additional.isNotEmpty);
      expect(hybrid.canSwitchFracture, isTrue);
      expect(hybrid.enabled, isFalse);
      expect(
        fs.where((f) => f.canSwitchDesecration).single.canSwitchFracture,
        isFalse,
      );
      expect(slots(item), isEmpty);
      final index = StatIndex([
        for (final domain in ['explicit', 'fractured']) ...[
          {
            'id': '$domain.stat_1509134228',
            'text': '#% увеличение физического урона',
          },
          {'id': '$domain.stat_803737631', 'text': '# к меткости'},
        ],
      ]);
      hybrid.additional.single.max = '95';
      hybrid.setFractured(true);
      final saved = hybrid.selectedCopy();
      hybrid.setFractured(false);
      for (final (domain, row) in [
        ('explicit', hybrid),
        ('fractured', saved),
      ]) {
        expect(stats(item, [row], index), [
          {
            'id': '$domain.stat_1509134228',
            'value': {'min': 42},
          },
          {
            'id': '$domain.stat_803737631',
            'value': {'min': 82, 'max': 95},
          },
        ]);
      }
    },
  );

  test(
    'local and global filters keep the selected source on identical labels',
    () {
      for (final (label, category, local, global) in [
        (
          '#% физического урона от атак похищается в виде здоровья',
          'Bows',
          '55876295',
          '2557965901',
        ),
        (
          '#% физического урона от атак похищается в виде маны',
          'Bows',
          '669069897',
          '707457662',
        ),
        ('#% increased Block chance', 'Shields', '2481353198', '4147897060'),
      ]) {
        final index = StatIndex([
          for (final source in ['explicit', 'fractured']) ...[
            {
              'id': '$source.stat_$local',
              'text': category == 'Shields' ? '$label (Local)' : label,
            },
            {'id': '$source.stat_$global', 'text': label},
          ],
        ]);
        for (final (type, id) in [(category, local), ('Rings', global)]) {
          final item = parse(
            "${head.replaceFirst('Rings', type)}{ Suffix Modifier }\n${label.replaceFirst('#', '5')}",
          );
          final f = Criterion.from(
            item,
          ).singleWhere((c) => c.canSwitchFracture);
          for (final source in ['fractured', 'explicit']) {
            f.setFractured(source == 'fractured');
            expect(stats(item, [f], index).single['id'], '$source.stat_$id');
          }
        }
      }
    },
  );

  test('only ordinary eligible groups get the new fracture choice', () {
    for (final text in [
      '$head$prefix',
      '$head+60 to maximum Life',
      '$head{ Suffix Modifier }\n12% reduced Attack Speed',
    ]) {
      expect(
        Criterion.from(parse(text)).where((f) => f.canSwitchFracture),
        hasLength(1),
      );
    }
    for (final text in [
      '${head.replaceFirst('Rare', 'Unique')}$prefix',
      '$head$prefix\nUnknown second stat',
      '$head+60 to maximum Life (rune)',
      '$head{ Implicit Modifier }\n+60 to maximum Life',
      '$head{ Crafted Prefix Modifier }\n+60 to maximum Life',
    ]) {
      expect(
        Criterion.from(parse(text)).where((f) => f.canSwitchFracture),
        isEmpty,
      );
    }
  });

  test(
    'empty prefix, suffix and total count groups, independent of sources and selections',
    () {
      final item = parse(
        '$head+20 to maximum Life (implicit)\n--------\n$prefix\n+15 to Armour\n$suffix\n{ Fractured Suffix Modifier }\n+25% to Cold Resistance',
      );
      final fs = slots(item);
      expect(fs.map((f) => f.value), [2, 1, 3]);
      expect(stats(item, fs), isEmpty);
      for (final f in fs) {
        expect(f.preferPseudo, isFalse);
        expect(f.visibleFor(Identification.unidentified), isFalse);
        expect(f.scale, isNull);
        f.enabled = true;
      }
      fs.last
        ..min = '2'
        ..max = '4';
      expect(stats(item, fs.map((f) => f.selectedCopy()).toList()), [
        {
          'id': 'pseudo.pseudo_number_of_empty_prefix_mods',
          'value': {'min': 2},
        },
        {
          'id': 'pseudo.pseudo_number_of_empty_suffix_mods',
          'value': {'min': 1},
        },
        {
          'id': 'pseudo.pseudo_number_of_empty_affix_mods',
          'value': {'min': 2, 'max': 4},
        },
      ]);
      for (final invalid in ['', '-1', '1.5', '4']) {
        fs.first.min = invalid;
        expect(() => fs.first.range, throwsA(isA<MarketError>()));
      }
    },
  );

  test('slot limits respect class, rarity, and incomplete clipboard data', () {
    for (final section in ['Jewels', 'Tablets']) {
      final item = parse(
        '${head.replaceFirst('Rings', section)}$prefix\n$suffix',
      );
      expect(slots(item).map((f) => f.value), [1, 1, 2]);
    }
    final magic = head.replaceFirst('Rare\nSample\n', 'Magic\n');
    expect(slots(parse('$magic$prefix')).map((f) => f.id), [
      'pseudo.pseudo_number_of_empty_suffix_mods',
      'pseudo.pseudo_number_of_empty_affix_mods',
    ]);
    for (final text in [
      '$magic$prefix\n$suffix',
      '${head.replaceFirst('Rare', 'Unique')}$prefix',
      '$head$prefix\n--------\nUnidentified',
      '$head+60 to maximum Life',
      '$head$prefix\n{ Unknown Modifier }\n+10 to Strength',
    ]) {
      expect(slots(parse(text)), isEmpty);
    }
  });
}
