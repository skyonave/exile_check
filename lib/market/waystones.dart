import '../parser/item.dart';

// Trade retains the older magic/rare monster IDs for these two totals.
const waystoneFilters = {
  Field.waystoneTier: 'map_tier',
  Field.itemRarity: 'map_iir',
  Field.monsterEffectiveness: 'map_magic_monsters',
  Field.monsterRarity: 'map_rare_monsters',
  Field.packSize: 'map_packsize',
  Field.waystoneDropChance: 'map_bonus',
  Field.revives: 'map_revives',
};

// Magic items may have an affix on either side of the tiered base.
final _tier = RegExp(
  r'(?:waystone|путевой камень)\s*\((?:tier|ур\.?)\s*(\d+)\)',
  caseSensitive: false,
);

int? waystoneTier(String name) =>
    int.tryParse(_tier.firstMatch(name)?[1] ?? '');
