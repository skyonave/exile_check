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
}

String? tradeCategory(PoeItem item) {
  if (!const {Rarity.rare, Rarity.normal, Rarity.magic}.contains(item.rarity)) {
    return null;
  }
  return _categories[itemSection(item.itemClass)];
}
