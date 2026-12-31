enum Rarity { normal, magic, rare, unique, currency, gem, other }

enum ItemFlag { unusable, corrupted, unidentified, mirrored, split }

enum Field {
  itemLevel,
  requirements,
  sockets,
  skill,
  quality,
  stack,
  level,
  waystoneTier,
  itemRarity,
  monsterEffectiveness,
  monsterRarity,
  packSize,
  revives,
  waystoneDropChance,
  armour,
  evasion,
  energyShield,
  ward,
  spirit,
  physical,
  elemental,
  fire,
  cold,
  lightning,
  chaos,
  criticalChance,
  attacksPerSecond,
  other,
}

enum DamageType { physical, fire, cold, lightning, chaos, elemental }

enum AffixKind { prefix, suffix, implicit, unique, explicit, unknown }

enum ModSource {
  implicit,
  sanctum,
  rune,
  enchant,
  fractured,
  crafted,
  desecrated,
  mutated,
  corrupted,
  augmented,
}

typedef Damage = ({DamageType type, num min, num max});
typedef GrantedSkill = ({String name, int? level});
typedef Requirements = ({
  int? level,
  int? strength,
  int? dexterity,
  int? intelligence,
});
typedef Roll = ({num value, num? min, num? max});
typedef ItemProperty = ({
  Field field,
  String label,
  String text,
  List<num> values,
});

/// A stat line and its numeric slots in display order. A slot need not be
/// variable (e.g. the constant in "per 10 Strength").
final class StatLine {
  const StatLine({
    required this.raw,
    required this.text,
    required this.template,
    required this.rolls,
    required this.unscalable,
  });

  final String raw;
  final String text;
  final String template;
  final List<Roll> rolls;
  final bool unscalable;
}

/// One brace-delimited group may grant several stats. Sources can coexist.
final class Modifier {
  const Modifier({
    required this.header,
    required this.kind,
    required this.name,
    required this.tier,
    required this.tags,
    required this.sources,
    required this.lines,
  });

  final String? header;
  final AffixKind kind;
  final String? name;
  final int? tier;
  final List<String> tags;
  final Set<ModSource> sources;
  final List<StatLine> lines;
}

final class PoeItem {
  const PoeItem({
    required this.raw,
    required this.itemClass,
    required this.rarity,
    required this.rarityText,
    required this.title,
    required this.baseType,
    required this.flags,
    required this.properties,
    required this.requirements,
    required this.skills,
    required this.damage,
    required this.modifiers,
    required this.otherLines,
  });

  final String raw;
  bool get english => raw.trimLeft().toLowerCase().startsWith('item class:');
  final String itemClass;
  final Rarity rarity;
  final String rarityText;
  final String title;

  /// A one-line magic title can contain affixes. Resolving it needs a catalogue.
  final String? baseType;
  final Set<ItemFlag> flags;
  bool get needsUniqueChoice =>
      rarity == Rarity.unique &&
      (flags.contains(ItemFlag.unidentified) || title == baseType);
  final List<ItemProperty> properties;
  final Requirements requirements;
  final List<GrantedSkill> skills;
  final List<Damage> damage;
  final List<Modifier> modifiers;
  final List<String> otherLines;

  bool get isGem => rarity == Rarity.gem;
  bool get isWombgift {
    final category = itemClass.toLowerCase();
    if (category == 'wombgifts' || category == 'дары утробы') return true;
    if (rarity != Rarity.currency) return false;
    final name = title.toLowerCase();
    return name.endsWith(' wombgift') || name.endsWith(' дар утробы');
  }

  bool get isLineage =>
      isGem &&
      otherLines.any(
        (line) => line
            .split(',')
            .any(
              (tag) => const {
                'lineage',
                'династический',
              }.contains(tag.trim().toLowerCase()),
            ),
      );

  Iterable<ItemProperty> fields(Field field) =>
      properties.where((p) => p.field == field);

  num? value(Field field) => fields(field).firstOrNull?.values.firstOrNull;
  int? get itemLevel => value(Field.itemLevel)?.toInt();
  num? get quality => value(Field.quality);
  List<String> get sockets => fields(Field.sockets)
      .expand((p) => p.text.split(RegExp(r'[\s-]+')))
      .where((s) => s.isNotEmpty)
      .toList();
}
