import 'dart:io';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const parser = ItemParser();
PoeItem fixture(String name) =>
    parser.tryParse(File('test/fixtures/$name.ru.txt').readAsStringSync())!;

void main() {
  test(
    'a hard-wrapped implicit has one roll and preserves its original text',
    () {
      final item = fixture('ritual_dagger');
      final stat = item.modifiers
          .singleWhere((m) => m.kind == AffixKind.implicit)
          .lines
          .single;
      expect(stat.raw, contains('кровь\nпри нанесении'));
      expect(stat.text, contains('кровь при нанесении'));
      expect(stat.rolls.single, (value: 23, min: 21, max: 37));
      expect(item.modifiers.last.sources, contains(ModSource.crafted));
      expect(item.modifiers.last.tier, 1);
    },
  );

  test('section order and item identity do not control the grammar', () {
    final original = fixture('trap');
    final blocks = original.raw.trim().split(RegExp(r'\r?\n--------\r?\n'));
    final sections = blocks.skip(1).toList();
    for (var i = 0; i < sections.length; i++) {
      final input = [
        'Класс предмета: Категория $i\nРедкость: Редкий\nИмя $i\nБаза $i',
        ...sections.skip(i),
        ...sections.take(i),
      ].join('\r\n--------\r\n');
      final parsed = parser.tryParse(input)!;
      expect(parsed.itemLevel, original.itemLevel);
      expect(parsed.requirements, original.requirements);
      expect(parsed.skills, original.skills);
      expect(parsed.sockets, original.sockets);
      expect(parsed.damage, original.damage);
      expect(
        parsed.modifiers.map((m) => m.lines.length),
        unorderedEquals([2, 1, 1, 1, 1, 1, 1]),
      );
    }
  });

  test(
    'tier numbers in names, skills and affixes never replace item level',
    () {
      const text =
          'Item Class: Waystones\nRarity: Magic\nBitter Waystone (Tier 4)\n'
          '--------\nGrants Skill: Level 9 Spark\n--------\nItem Level: 78\n'
          '--------\n{ Crafted Suffix Modifier "of Ice" (Tier: 2) — Cold }\n'
          'Monsters deal extra Cold Damage';
      final item = parser.tryParse(text)!;
      expect(item.itemLevel, 78);
      expect(item.skills.single, (name: 'Spark', level: 9));
      expect(item.modifiers.single.sources, {ModSource.crafted});
      expect(item.modifiers.single.tier, 2);
      expect(item.modifiers.single.lines.single.rolls, isEmpty);
    },
  );

  test(
    'item level, requirements, displayed defence and local roll stay separate',
    () {
      final item = fixture('body');
      expect(item.title, 'Демоническое отражение');
      expect(item.baseType, 'Доспех из шкур роа');
      expect(item.itemClass, 'Нательные доспехи');
      expect(item.rarity, Rarity.rare);
      expect(item.itemLevel, 40);
      expect(item.requirements.level, 26);
      expect(item.requirements.dexterity, 37);
      expect(item.value(Field.evasion), 257);
      expect(item.modifiers.map((m) => m.tier), [10, 7, 6, 5]);
      expect(item.modifiers[1].lines.single.rolls.single.value, 89);
      expect(item.modifiers.last.lines.single.rolls.single, (
        value: 12,
        min: 12,
        max: 14,
      ));
      expect(item.otherLines, isEmpty);
    },
  );

  test(
    'a rune, two skills and six affixes including a hybrid and a desecrated prefix',
    () {
      final item = fixture('trap');
      expect(item.sockets, ['S', 'S']);
      expect(item.quality, 15);
      expect(item.value(Field.criticalChance), 13.2);
      expect(item.value(Field.attacksPerSecond), 1.75);
      expect(item.requirements, (
        level: 38,
        strength: null,
        dexterity: 39,
        intelligence: 39,
      ));
      expect(item.skills, [
        (name: 'Ловушка со шрапнелью', level: null),
        (name: 'Проводник', level: 11),
      ]);
      expect(item.damage, [
        (type: DamageType.physical, min: 24, max: 72),
        (type: DamageType.lightning, min: 9, max: 93),
      ]);
      expect(item.modifiers, hasLength(7));
      expect(item.modifiers.first.sources, {ModSource.rune});
      expect(item.modifiers.first.lines.single.rolls.map((r) => r.value), [
        2,
        20,
      ]);
      final prefixes = item.modifiers
          .where((m) => m.kind == AffixKind.prefix)
          .toList();
      expect(prefixes, hasLength(3));
      expect(
        item.modifiers.where((m) => m.kind == AffixKind.suffix),
        hasLength(3),
      );
      expect(prefixes.first.name, 'Деканский');
      expect(prefixes.first.tags, ['Урон', 'Физический', 'Атака']);
      expect(prefixes.first.lines.map((l) => l.rolls.single.value), [42, 82]);
      expect(
        prefixes[1].lines.single.template,
        'Добавляет от # до # урона от молнии',
      );
      expect(prefixes[1].lines.single.rolls, [
        (value: 2, min: 1, max: 4),
        (value: 59, min: 48, max: 70),
      ]);
      expect(prefixes.last.sources, {ModSource.desecrated});
      expect(item.modifiers[5].lines.single.rolls.single, (
        value: 2,
        min: null,
        max: null,
      ));
      expect(item.otherLines, isEmpty);
    },
  );

  test('warning before the name and multiple elemental ranges on one line', () {
    final item = fixture('dagger');
    expect(item.flags, {ItemFlag.unusable});
    expect(item.title, 'Вещий скорпион');
    expect(item.baseType, 'Простой кинжал');
    expect(item.modifiers, hasLength(5));
    expect(item.damage, [
      (type: DamageType.physical, min: 6, max: 14),
      (type: DamageType.fire, min: 11, max: 18),
      (type: DamageType.cold, min: 7, max: 14),
    ]);
  });

  test(
    'a displayed roll may exceed a single base value, unique text is not an affix',
    () {
      final item = fixture('gloves');
      expect(item.rarity, Rarity.unique);
      expect(item.flags, {ItemFlag.corrupted});
      expect(item.modifiers, hasLength(5));
      expect(item.modifiers.every((m) => m.kind == AffixKind.unique), isTrue);
      expect(item.modifiers.first.lines.single.rolls.single, (
        value: 52,
        min: 50,
        max: 50,
      ));
      final last = item.modifiers.last.lines.single;
      expect(last.unscalable, isTrue);
      expect(last.rolls, isEmpty);
      expect(last.template, isNot(contains('Неизменяемое')));
      expect(item.otherLines.single, startsWith('Шёпот'));
    },
  );

  test(
    'new classes, reordered sections, repeated fields and unknown metadata survive',
    () {
      const raw = '''Item Class: Future items
Rarity: Rare
A
B
--------
{ Unseen Modifier "Mystery" (Tier: 3) — New }
Something: -2.5(-4.5--1)% per 10 Mana
--------
Grants Skill: One
Grants Skill: Two
--------
Novel attribute: 13
--------
Item Level: 80
--------
Future prose''';
      final item = parser.tryParse(raw)!;
      expect(item.itemLevel, 80);
      expect(item.fields(Field.other).single.text, '13');
      expect(item.skills.map((s) => s.name), ['One', 'Two']);
      expect(item.modifiers.single.kind, AffixKind.unknown);
      expect(item.modifiers.single.lines.single.rolls, [
        (value: -2.5, min: -4.5, max: -1),
        (value: 10, min: null, max: null),
      ]);
      expect(item.otherLines, ['Future prose']);
      expect(item.raw, raw);
    },
  );

  test(
    'EN, BOM, CRLF, NBSP, compact markers, advanced implicit and decimal comma',
    () {
      final raw =
          '\ufeffItem Class: Rings\nRarity: Magic\nFiery Ring\n--------\n'
                  'Requires: Level 8, 12\u00a0Str\n--------\n'
                  '2% increased Speed (enchant)\n+4 to Life (fractured) (crafted)\n--------\n'
                  '{ Implicit Modifier — Speed }\n+1,5(1,1-2,2)% Speed (implicit)\n--------\nMirrored\n'
              .replaceAll('\n', '\r\n');
      final item = parser.tryParse(raw)!;
      expect(item.baseType, isNull);
      expect(item.requirements.strength, 12);
      expect(item.flags, {ItemFlag.mirrored});
      expect(item.modifiers.first.sources, {ModSource.enchant});
      expect(item.modifiers[1].sources, {
        ModSource.fractured,
        ModSource.crafted,
      });
      expect(item.modifiers.last.kind, AffixKind.implicit);
      expect(item.modifiers.last.lines.single.rolls.single, (
        value: 1.5,
        min: 1.1,
        max: 2.2,
      ));
      expect(item.raw, raw);
    },
  );

  test('currencies have no ilvl, instructions stay out of modifiers', () {
    final item = parser.tryParse(
      'Item Class: Stackable Currency\nRarity: Currency\nExalted Orb\n--------\nStack Size: 5/20\n--------\nRight click this item.',
    )!;
    expect(item.fields(Field.stack).single.values, [5, 20]);
    expect(item.itemLevel, isNull);
    expect(item.modifiers, isEmpty);
  });

  test(
    'no clipboard, unrelated, incomplete, duplicate, or oversized input',
    () {
      final raw = fixture('body').raw;
      for (final text in [
        null,
        '',
        'password',
        'Rarity: Rare\nname',
        'Item Class: X\nRarity: Rare\n--------\nItem Level: 9',
        '$raw\n--------\n$raw',
        'x' * 65537,
      ]) {
        expect(parser.tryParse(text), isNull);
      }
    },
  );
}
