import '../catalog/sections.dart';
import '../parser/item.dart';

// Trade /data/filters → type_filters.category. Never drop both category and base.
const _categories = {
  'Claws': 'weapon.claw',
  'Daggers': 'weapon.dagger',
  'Wands': 'weapon.wand',
  'One_Hand_Swords': 'weapon.onesword',
  'One_Hand_Axes': 'weapon.oneaxe',
  'One_Hand_Maces': 'weapon.onemace',
  'Sceptres': 'weapon.sceptre',
  'Spears': 'weapon.spear',
  'Flails': 'weapon.flail',
  'Bows': 'weapon.bow',
  'Staves': 'weapon.staff',
  'Two_Hand_Swords': 'weapon.twosword',
  'Two_Hand_Axes': 'weapon.twoaxe',
  'Two_Hand_Maces': 'weapon.twomace',
  'Quarterstaves': 'weapon.warstaff',
  'Crossbows': 'weapon.crossbow',
  'Traps': 'weapon.trap',
  'Talismans': 'weapon.talisman',
  'Quivers': 'armour.quiver',
  'Shields': 'armour.shield',
  'Targes': 'armour.targe',
  'Tower_Shields': 'armour.towershield',
  'Bucklers': 'armour.buckler',
  'Foci': 'armour.focus',
  'Gloves': 'armour.gloves',
  'Boots': 'armour.boots',
  'Body_Armours': 'armour.chest',
  'Helmets': 'armour.helmet',
  'Amulets': 'accessory.amulet',
  'Rings': 'accessory.ring',
  'Belts': 'accessory.belt',
  'Life_Flasks': 'flask.life',
  'Mana_Flasks': 'flask.mana',
  'Charms': 'flask.charm',
  'Jewels': 'jewel',
  'Relics': 'sanctum.relic',
  'Tablet': 'map.tablet',
  'Waystones': 'map.waystone',
};

extension MapItemClass on PoeItem {
  bool get isTablet => itemSection(itemClass) == 'Tablet';
  bool get isWaystone => itemSection(itemClass) == 'Waystones';

  String? get _family {
    final section = itemSection(itemClass);
    if (section == 'Crest_Shields') return 'armour';
    return _categories[section]?.split('.').first;
  }

  bool get supportsQuality => isGem
      ? itemSection(itemClass) == 'Skill_Gems'
      : const {'weapon', 'armour', 'accessory', 'flask'}.contains(_family);

  // Ordinary augment socket capacity, before exceptional or corrupted bonuses.
  int? get baseSocketLimit {
    final section = itemSection(itemClass);
    if (const {
      'Body_Armours',
      'Bows',
      'Crossbows',
      'Staves',
      'Quarterstaves',
      'Two_Hand_Swords',
      'Two_Hand_Axes',
      'Two_Hand_Maces',
      'Talismans',
      'Traps',
    }.contains(section)) {
      return 2;
    }
    return const {'weapon', 'armour'}.contains(_family) ? 1 : null;
  }
}

String? tradeCategory(PoeItem item) {
  if (!const {Rarity.rare, Rarity.normal, Rarity.magic}.contains(item.rarity)) {
    return null;
  }
  return _categories[itemSection(item.itemClass)];
}
