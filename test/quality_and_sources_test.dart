import 'dart:io';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/quality.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ItemParser();
  test(
    'missing quality is editable without changing the item or default query',
    () {
      for (final header in [
        'Item Class: Rings\nRarity: Unique\nSample\nGold Ring',
        'Класс предмета: Сапоги\nРедкость: Обычный\nСапоги',
        'Item Class: Bows\nRarity: Rare\nSample\nBow',
      ]) {
        final item = parser.tryParse('$header\n--------\nItem Level: 80')!;
        final filters = Criterion.forSearch(item);
        final quality = filters.singleWhere((f) => f.id == 'quality');
        expect(item.quality, isNull);
        expect(quality.value, 0);
        expect(quality.label, item.english ? 'Quality' : 'Качество');
        expect(quality.enabled, isFalse);
        dynamic range() => buildQuery(
          item,
          item.baseType!,
          filters,
          null,
          identification: Identification.unidentified,
        )['query']['filters']['type_filters']['filters']['quality'];
        expect(range(), isNull);
        quality
          ..enabled = true
          ..min = '20'
          ..max = '30';
        expect(range(), {'min': 20, 'max': 30});
        quality
          ..min = '0'
          ..max = '0';
        expect(range(), {'min': 0, 'max': 0});
        quality.enabled = false;
        expect(range(), isNull);
      }
    },
  );
  test('maps, tablets and jewels do not get an equipment quality row', () {
    for (final fixture in ['waystone', 'tablet', 'megalomaniac']) {
      final item = parser.tryParse(
        File('test/fixtures/$fixture.ru.txt').readAsStringSync(),
      )!;
      expect(Criterion.forSearch(item).any((f) => f.id == 'quality'), isFalse);
    }
  });

  test(
    'quality replaces the current multiplier for all four defences, preserving the Trade range',
    () {
      final item = parser.tryParse('''Item Class: Body Armours
Rarity: Normal
Superior Plate
--------
Quality: +10% (augmented)
Armour: 110
Evasion Rating: 220
Energy Shield: 330
Runic Ward: 44
Item Level: 80''')!;
      final stats = Criterion.from(item);
      expect(
        {
          for (final f in stats)
            if (f.at20 != null) f.id: f.at20,
        },
        {'ar': 120, 'ev': 240, 'es': 360, 'ward': 48},
      );
      final es = stats.singleWhere((f) => f.id == 'es')..enabled = true;
      final query = buildQuery(item, item.baseType!, stats, null)['query'];
      expect(es.range, {'min': 330});
      expect(query['filters']['equipment_filters']['filters'], {
        'es': {'min': 330},
      });
    },
  );
  test('only physical damage is scaled including on a mixed weapon', () {
    final item = parser.tryParse(
      File('test/fixtures/trap.en.txt').readAsStringSync(),
    )!;
    final stats = Criterion.from(item);
    final preview = QualityPreview(item);
    expect(preview.at20(item.damage.first), (
      type: DamageType.physical,
      min: 25,
      max: 75,
    ));
    expect(preview.at20(item.damage.last), item.damage.last);
    expect(stats.singleWhere((f) => f.id == 'pdps').value, 84);
    expect(stats.singleWhere((f) => f.id == 'pdps').at20, 87.5);
    expect(stats.singleWhere((f) => f.id == 'dps').at20, 176.75);
    expect(stats.singleWhere((f) => f.id == 'edps').at20, isNull);
    expect(stats.singleWhere((f) => f.id == 'aps').at20, isNull);
    expect(
      QualityPreview(
        parser.tryParse(item.raw.replaceFirst('+15%', '+25%'))!,
      ).available,
      isFalse,
    );
  });
  test(
    'explicit equivalents are only offered for matching source templates',
    () {
      final item = parser.tryParse('''Item Class: Rings
Rarity: Rare
Test
Gold Ring
--------
+10% to all Elemental Resistances (implicit)
--------
+15% to all Elemental Resistances (enchant)
--------
Bonded: 20% increased Lightning Damage (rune)''')!;
      final filters = Criterion.from(item).where((f) => f.mod != null).toList();
      for (final (i, source) in [
        ModSource.implicit,
        ModSource.enchant,
      ].indexed) {
        final f = filters[i];
        expect(f.id, 'explicit');
        f.setSource(source, true);
        expect(f.id, source.name);
        f.setSource(source, false);
        expect(f.id, 'explicit');
        expect(f.section, FilterSection.other);
      }
      expect(filters.last.id, 'rune');
      expect(filters.last.sourceChoices, isEmpty);
      filters.last.setSource(ModSource.rune, false);
      expect(filters.last.id, 'rune');
    },
  );
  test(
    'source and explicit IDs can share a stat but have different wording',
    () {
      final item = parser.tryParse('''Item Class: Waystones
Rarity: Rare
Test
Waystone
--------
{ Desecrated Prefix Modifier }
Area contains 2 additional Abysses''')!;
      final f = Criterion.from(item).singleWhere((f) => f.canSwitchDesecration);
      final index = StatIndex([
        {
          'id': 'desecrated.stat_3490187949',
          'text': 'Area contains # additional Abysses',
        },
        {
          'id': 'explicit.stat_3490187949',
          'text': 'Map contains # additional Abysses',
        },
      ]);
      expect(index.resolve(f), 'explicit.stat_3490187949');
      f.setSource(ModSource.desecrated, true);
      expect(index.resolve(f), 'desecrated.stat_3490187949');
    },
  );
}
