import 'item.dart';

// Keys describe the clipboard format. Display text is never translated.
String keyOf(String text) => text.trim().toLowerCase().replaceAll('ё', 'е');

const classLabels = {'item class', 'класс предмета'};
const rarityLabels = {'rarity', 'редкость'};

const rarities = {
  'normal': Rarity.normal,
  'обычный': Rarity.normal,
  'magic': Rarity.magic,
  'волшебный': Rarity.magic,
  'магический': Rarity.magic,
  'rare': Rarity.rare,
  'редкий': Rarity.rare,
  'unique': Rarity.unique,
  'уникальный': Rarity.unique,
  'currency': Rarity.currency,
  'валюта': Rarity.currency,
  'gem': Rarity.gem,
  'камень': Rarity.gem,
};

const flags = {
  'corrupted': ItemFlag.corrupted,
  'осквернено': ItemFlag.corrupted,
  'unidentified': ItemFlag.unidentified,
  'неопознано': ItemFlag.unidentified,
  'не опознано': ItemFlag.unidentified,
  'неопознанный': ItemFlag.unidentified,
  'mirrored': ItemFlag.mirrored,
  'отражено': ItemFlag.mirrored,
  'split': ItemFlag.split,
  'разделено': ItemFlag.split,
};

const unusablePrefixes = [
  'вы не можете использовать этот предмет',
  'you cannot use this',
  'you cannot equip this',
];

// Catalysts add the affected modifier family to the property name. Keep
// the original label for display and use the same field for Trade results.
final _catalystQuality = RegExp(r'^(?:quality|качество)\s*\([^)]+\)$');

Field? fieldForKey(String? key) {
  if (key == null) return null;
  return _fieldLabels[key] ??
      (_catalystQuality.hasMatch(key) ? Field.quality : null);
}

const _fieldLabels = {
  'item level': Field.itemLevel,
  'уровень предмета': Field.itemLevel,
  'requires': Field.requirements,
  'requirements': Field.requirements,
  'требуется': Field.requirements,
  'требования': Field.requirements,
  'sockets': Field.sockets,
  'гнезда': Field.sockets,
  'grants ability': Field.skill,
  'grants skill': Field.skill,
  'дарует умение': Field.skill,
  'quality': Field.quality,
  'качество': Field.quality,
  'stack size': Field.stack,
  'размер стопки': Field.stack,
  'level': Field.level,
  'уровень': Field.level,
  'waystone tier': Field.waystoneTier,
  'уровень путевого камня': Field.waystoneTier,
  'item rarity': Field.itemRarity,
  'редкость предметов': Field.itemRarity,
  'monster effectiveness': Field.monsterEffectiveness,
  'эффективность монстров': Field.monsterEffectiveness,
  'monster rarity': Field.monsterRarity,
  'редкость монстров': Field.monsterRarity,
  'monster pack size': Field.packSize,
  'pack size': Field.packSize,
  'размер групп монстров': Field.packSize,
  'revives available': Field.revives,
  'доступно возрождений': Field.revives,
  'waystone drop chance': Field.waystoneDropChance,
  'шанс выпадения путевого камня': Field.waystoneDropChance,
  'armour': Field.armour,
  'броня': Field.armour,
  'evasion': Field.evasion,
  'evasion rating': Field.evasion,
  'уклонение': Field.evasion,
  'ward': Field.ward,
  'runic ward': Field.ward,
  'рунический барьер': Field.ward,
  'energy shield': Field.energyShield,
  'энергетический щит': Field.energyShield,
  'spirit': Field.spirit,
  'дух': Field.spirit,
  'physical damage': Field.physical,
  'физический урон': Field.physical,
  'elemental damage': Field.elemental,
  'урон от стихий': Field.elemental,
  'fire damage': Field.fire,
  'урон от огня': Field.fire,
  'cold damage': Field.cold,
  'урон от холода': Field.cold,
  'lightning damage': Field.lightning,
  'урон от молнии': Field.lightning,
  'chaos damage': Field.chaos,
  'урон от хаоса': Field.chaos,
  'critical strike chance': Field.criticalChance,
  'critical hit chance': Field.criticalChance,
  'шанс крит. попадания': Field.criticalChance,
  'attacks per second': Field.attacksPerSecond,
  'атак в секунду': Field.attacksPerSecond,
};

final skillLevelPrefix = RegExp(r'^Level (\d+) (.+)$', caseSensitive: false);
final skillLevelSuffix = RegExp(r'^(.+) (\d+) уровня$', caseSensitive: false);

final requiredLevel = RegExp(
  r'(?:level|уровень):?\s*(\d+)',
  caseSensitive: false,
);
final requiredAttribute = RegExp(
  r'(\d+)\s*(str|dex|int|сил|ловк|инт)',
  caseSensitive: false,
);

const kinds = {
  'prefix': AffixKind.prefix,
  'префикс': AffixKind.prefix,
  'suffix': AffixKind.suffix,
  'суффикс': AffixKind.suffix,
  'implicit': AffixKind.implicit,
  'собственное': AffixKind.implicit,
  'unique': AffixKind.unique,
  'уникальное': AffixKind.unique,
};

const sources = {
  'rune': ModSource.rune,
  'руна': ModSource.rune,
  'sanctum': ModSource.sanctum,
  'святилище': ModSource.sanctum,
  'enchant': ModSource.enchant,
  'enchantment': ModSource.enchant,
  'улучшение': ModSource.enchant,
  'зачарованное': ModSource.enchant,
  'зачарование': ModSource.enchant,
  'fractured': ModSource.fractured,
  'расколотое': ModSource.fractured,
  'расколотый': ModSource.fractured,
  'расколото': ModSource.fractured,
  'crafted': ModSource.crafted,
  'мастерское': ModSource.crafted,
  'ремесленное': ModSource.crafted,
  'desecrated': ModSource.desecrated,
  'очерненное': ModSource.desecrated,
  'mutated': ModSource.mutated,
  'corrupted': ModSource.corrupted,
  'оскверненное': ModSource.corrupted,
  'augmented': ModSource.augmented,
};

final tierPattern = RegExp(
  r'\((?:tier|уровень):\s*(\d+)\)',
  caseSensitive: false,
);
final unscalableSuffix = RegExp(
  r'\s+—\s+(?:неизменяемое значение|unscalable value)$',
  caseSensitive: false,
);
