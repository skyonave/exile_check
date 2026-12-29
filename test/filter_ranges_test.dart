import 'dart:io';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/market/roll_scale.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final item = const ItemParser().tryParse(
    File('test/fixtures/shield.ru.txt').readAsStringSync(),
  )!;
  final index = StatIndex([
    {
      'id': 'explicit.stat_4052037485',
      'text': '# к максимуму энергетического щита (На предмете)',
    },
    {
      'id': 'explicit.stat_3489782002',
      'text': '# к максимуму энергетического щита',
    },
    {
      'id': 'explicit.stat_4015621042',
      'text': '#% увеличение энергетического щита',
    },
    for (final source in ['explicit', 'fractured'])
      {'id': '$source.stat_4220027924', 'text': '#% к сопротивлению холоду'},
    {'id': 'explicit.stat_1671376347', 'text': '#% к сопротивлению молнии'},
    {
      'id': 'explicit.stat_3301100256',
      'text': '#% увеличение длительности отравления на вас',
    },
  ]);
  List<Criterion> selected() {
    final filters = Criterion.from(item);
    for (final f in filters) {
      f.enabled = f.section == FilterSection.affixes;
    }
    return filters;
  }

  Map<String, dynamic> stats(List<Criterion> filters) {
    final q = buildQuery(item, item.baseType!, filters, index)['query'];
    final list = rows(q['stats'].single['filters']);
    final map = {for (final f in list) f['id'] as String: f['value']};
    expect(map, hasLength(list.length));
    return map;
  }

  test(
    'hybrid ES adds to standalone ES once for each stat and preserves bounds',
    () {
      final fs = selected();
      final hybrid = fs.singleWhere((f) => f.additional.isNotEmpty);
      final flat = fs.singleWhere((f) => f.value == 90);
      final pct = fs.singleWhere((f) => f.value == 56);
      expect(stats(fs), {
        'explicit.stat_4052037485': {'min': 118},
        'explicit.stat_4015621042': {'min': 97},
        'explicit.stat_4220027924': {'min': 39},
        'explicit.stat_1671376347': {'min': 40},
        'explicit.stat_3301100256': {'max': -58},
      });
      hybrid.max = '32';
      flat.max = '94';
      expect(stats(fs)['explicit.stat_4052037485'], {'min': 118, 'max': 126});
      hybrid.enabled = false;
      expect(stats(fs)['explicit.stat_4052037485'], {'min': 90, 'max': 94});
      expect(stats(fs)['explicit.stat_4015621042'], {'min': 56});
      pct.enabled = false;
      expect(stats(fs).containsKey('explicit.stat_4015621042'), isFalse);
    },
  );
  test('elemental sum replaces selected specifics and remains optional', () {
    final fs = selected();
    final total = fs.singleWhere(
      (f) => f.id == 'pseudo.pseudo_total_elemental_resistance',
    );
    expect(total.value, 79);
    expect(total.enabled, isFalse);
    total.enabled = true;
    final result = stats(fs);
    expect(result['pseudo.pseudo_total_elemental_resistance'], {'min': 79});
    expect(result.containsKey('explicit.stat_4220027924'), isFalse);
    expect(result.containsKey('explicit.stat_1671376347'), isFalse);
    expect(result['explicit.stat_3301100256'], {'max': -58});
    fs.singleWhere((f) => f.value == 39).setFractured(true);
    expect(total.enabled, isFalse);
    expect(stats(fs)['fractured.stat_4220027924'], {'min': 39});
  });
  test('category by default, exact type optional, unique is pinned', () {
    final q = buildQuery(item, item.baseType!, [], null)['query'];
    expect(
      q['filters']['type_filters']['filters']['category']['option'],
      'armour.gloves',
    );
    expect(q['type'], isNull);
    final exact = buildQuery(
      item,
      item.baseType!,
      [],
      null,
      exactBase: true,
    )['query'];
    expect(exact['type'], item.baseType);
    expect(exact['filters']['type_filters']['filters']['category'], isNull);
    final unique = const ItemParser().tryParse(
      File('test/fixtures/gloves.ru.txt').readAsStringSync(),
    )!;
    final uq = buildQuery(unique, unique.baseType!, [], null)['query'];
    expect(uq['name'], unique.title);
    expect(uq['type'], unique.baseType);
  });

  test(
    'all elemental counts three times, paired twice, chaos excluded, conditional excluded',
    () {
      final i = const ItemParser().tryParse('''Item Class: Rings
Rarity: Rare
Trial
Gold Ring
--------
+10% to all Elemental Resistances (implicit)
--------
{ Suffix Modifier "Iron" (Tier: 1) }
+12% to Fire and Cold Resistances
{ Suffix Modifier "Ash" (Tier: 2) }
+11% to Lightning and Chaos Resistances
{ Prefix Modifier "Fire" (Tier: 1) }
+40% to Fire Resistance while on Low Life
{ Suffix Modifier "Great" (Tier: 1) }
+5 to all Attributes''')!;
      final fs = Criterion.from(i);
      num? total(String k) =>
          fs.singleWhere((f) => f.id == 'pseudo.pseudo_total_$k').value;
      expect(total('elemental_resistance'), 65);
      expect(fs.where((f) => f.section == FilterSection.pseudo), hasLength(2));
      expect(fs.where((f) => f.slotLimit != null).map((f) => f.id), [
        'pseudo.pseudo_number_of_empty_prefix_mods',
        'pseudo.pseudo_number_of_empty_affix_mods',
      ]);
      expect(total('attributes'), 15);
      expect(
        fs
            .singleWhere(
              (f) => f.sourceChoices.contains(ModSource.implicit),
            )
            .section,
        FilterSection.other,
      );
    },
  );

  test(
    'exact unique ranges, average on paired damage, fixed values have no slider',
    () {
      final i = const ItemParser().tryParse(
        File('test/fixtures/gloves.ru.txt').readAsStringSync(),
      )!;
      final fs = Criterion.from(i).where((f) => f.mod != null);
      final life = fs.singleWhere((f) => f.value == 38).scale!;
      expect([life.low, life.current, life.high], [30, 38, 50]);
      expect(life.percent(38), '40%');
      final pair = fs.singleWhere((f) => f.value == 4.5).scale!;
      expect([pair.low, pair.high, pair.step], [3.5, 4.5, .5]);
      expect(fs.first.scale, isNull);
      expect(fs.last.scale, isNull);
    },
  );
  test('signed ranges and negative unique rolls preserve their order', () {
    final s = RollScale.forValue(-40, unique: false)!;
    expect([s.low, s.high, s.at(.5)], [-50, -30, -40]);
    final i = const ItemParser().tryParse('''Item Class: Belts
Rarity: Unique
Trial
Chain Belt
--------
{ Unique Modifier }
-10(-20--10) to Strength''')!;
    final roll = Criterion.from(i).first.scale!;
    expect([roll.low, roll.high, roll.percent(-10)], [-20, -10, '100%']);
  });
}
