import '../catalog/trade_assets.dart';
import '../catalog/item_catalog.dart';
import '../catalog/sections.dart' show itemSection;
import '../parser/item.dart';

/// Local search intent. Does not send anything to a provider.
final class PriceCheck {
  const PriceCheck(
    this.item,
    this.match, {
    this.asset,
    this.uniqueFilter,
    this.variants = const [],
  });
  PriceCheck.fromCatalog(PoeItem item, ItemCatalog catalog, {TradeAsset? asset})
    : this(
        item,
        catalog.lookup(item),
        asset: asset,
        variants: catalog.variantsFor(item),
      );
  final List<UniqueVariant> variants;
  UniqueVariant? get unique {
    final name = item.needsUniqueChoice ? uniqueFilter : item.title;
    if (name == null) return null;
    return variants.where((v) => v.matches(name)).singleOrNull;
  }

  PriceCheck selectUnique(String name) => PriceCheck(
    item,
    match,
    asset: asset,
    uniqueFilter: name,
    variants: variants,
  );
  final String? uniqueFilter;
  final TradeAsset? asset;

  final PoeItem item;
  final CatalogMatch? match;

  String? get searchText => switch (item.rarity) {
    Rarity.unique when !item.flags.contains(ItemFlag.unidentified) =>
      unique?.en ??
          match?.uniqueName ??
          (item.title == item.baseType ? null : item.title),
    _ => match?.baseName ?? item.baseType,
  };

  Uri get database => Uri.https('poe2db.tw', '/ru/${match?.page ?? ''}');
  static final trade = Uri.https('pathofexile2.com', '/trade');
  bool get exchange =>
      item.isWombgift ||
      item.rarity == Rarity.currency ||
      item.isLineage ||
      (asset != null &&
          item.rarity != Rarity.unique &&
          asset!.group != 'Waystones') ||
      const {
            'Omen',
            'Essence',
            'Map_Fragments',
            'Liquid_Emotions',
            'Catalysts',
            'Augment',
          }.contains(itemSection(item.itemClass)) &&
          item.rarity != Rarity.unique;

  // Wombgifts have both a Breach exchange quote and levelled Trade listings.
  bool get ninjaOnly => exchange && !item.isWombgift;
  String? get category => categoryFor(itemSection(item.itemClass));
  String? categoryFor(String? section) {
    if (unique case final variant?) return variant.category;
    if (exchange && asset != null) return asset!.ninjaGroup;
    if (item.isWombgift) return 'Breach';
    if (item.isLineage) return 'LineageSupportGems';
    if (match?.ninjaCategory case final category?) return category;
    if (item.rarity == Rarity.unique) {
      if (match != null && match?.uniqueName == null) return null;
      return uniqueCategory(section);
    }
    if (!exchange) return null;
    return switch (section) {
      'Omen' => 'Ritual',
      'Essence' => 'Essences',
      'Map_Fragments' => 'Fragments',
      'Liquid_Emotions' => 'Delirium',
      'Catalysts' => 'Breach',
      'Augment' => switch (item.title.toLowerCase()) {
        final s when s.contains('soul core') || s.contains('ядро душ') =>
          'SoulCores',
        final s when s.contains('idol') || s.contains('идол') => 'Idols',
        _ => 'Runes',
      },
      _ => 'Currency',
    };
  }

  Uri? overview(String league, {String? section}) {
    final category = section == null ? this.category : categoryFor(section);
    if (category == null ||
        league.trim().isEmpty ||
        item.flags.contains(ItemFlag.unidentified)) {
      return null;
    }
    final resource = exchange
        ? 'exchange/current/overview'
        : 'stash/current/item/overview';
    return Uri.https('poe.ninja', '/poe2/api/economy/$resource', {
      'league': league.trim(),
      'type': category,
    });
  }
}

String? uniqueCategory(String? section) => switch (section) {
  'Body_Armours' ||
  'Boots' ||
  'Gloves' ||
  'Helmets' ||
  'Shields' ||
  'Foci' ||
  'Bucklers' ||
  'Tower_Shields' ||
  'Crest_Shields' ||
  'Targes' ||
  'Quivers' => 'UniqueArmours',
  'Rings' || 'Belts' || 'Amulets' => 'UniqueAccessories',
  'Charms' => 'UniqueCharms',
  'Life_Flasks' || 'Mana_Flasks' => 'UniqueFlasks',
  'Jewels' => 'UniqueJewels',
  'Tablet' => 'UniqueTablets',
  'Relics' => 'UniqueSanctumRelics',
  null => null,
  _ => 'UniqueWeapons',
};
