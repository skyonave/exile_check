import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import '../catalog/trade_assets.dart';
import '../catalog/sections.dart';
import '../market/price_check.dart';
import '../services/artwork_bundle.dart';

String _key(String url) => sha256.convert(utf8.encode(url)).toString();
String _title(String name) =>
    name.isEmpty ? name : name[0].toUpperCase() + name.substring(1);

// Use the locally bundled PoE2DB indexes. Base artwork is a negative example:
// seeing an ordinary equipment icon is never sufficient to price an item.
Future<TradeAssets> quadCatalog(
  TradeAssets exchange, {
  AssetBundle? bundle,
}) async {
  final source = bundle ?? artworkBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(source);
  final files = manifest.listAssets().toSet();
  final items = <String, TradeAsset>{};
  final unique =
      <(String, String, String), List<({TradeAsset item, int rank})>>{};
  final aliases = <String, String>{};
  final tradeIcons = exchange.all.map((e) => e.asset).toSet();
  final sections = artworkCategories.keys
      .takeWhile((name) => name != 'Stackable_Currency')
      .followedBy(['Tablet']);
  for (final section in sections) {
    Future<List> index(String lang) async {
      final hash = _key('https://poe2db.tw/$lang/$section');
      final path = 'assets/artwork/$hash.json';
      return files.contains(path)
          ? jsonDecode(await source.loadString(path)) as List
          : const [];
    }

    final ru = <String, Set<String>>{};
    for (final row in await index('ru')) {
      if (row[1] != null) (ru[row[2]] ??= {}).add(row[1]);
    }
    final rows = await index('us');
    // The section lists Titan Mitts only as a base. The unique uses that
    // same icon on poe.ninja, so it requires the offer's corner markers.
    if (section == 'Gloves' && !rows.any((r) => r[1] == 'caged mammoth')) {
      final mitts = rows
          .where((r) => r[0] == 'titan mitts' && r[1] == null)
          .firstOrNull;
      if (mitts != null) rows.add([mitts[0], 'caged mammoth', mitts[2]]);
    }
    final bases = {
      for (final row in rows)
        if (row[1] == null) row[0],
    };
    for (final row in rows) {
      final String url = row[2];
      final key = _key(url);
      final path = 'assets/artwork/$key.webp';
      if (!files.contains(path) || tradeIcons.contains(path)) continue;
      final String? name = row[1];
      if (name == null) {
        final id = 'base:$key';
        items[id] = TradeAsset(id, row[0], row[0], path, 'Base');
      } else {
        final id = 'unique:$section:$name:${row[0]}';
        final item = TradeAsset(
          id,
          _title(name),
          _title(ru[url]?.singleOrNull ?? name),
          path,
          uniqueCategory(section)!,
          uniqueBase: row[0],
        );
        // PoE2DB also lists related items in other sections (belts under
        // Charms, bows under Quivers). Prefer the image's own directory,
        // then the section listing the base. Keep genuinely distinct uniques.
        final rank =
            (url.contains('/$section/') ? 2 : 0) +
            (bases.contains(row[0]) ? 1 : 0);
        (unique[(name, row[0] as String, path)] ??= []).add((
          item: item,
          rank: rank,
        ));
      }
    }
  }
  for (final entries in unique.values) {
    final winner = entries.reduce((a, b) => a.rank >= b.rank ? a : b).item;
    items[winner.id] = winner;
    for (final e in entries) {
      if (e.item.id != winner.id) aliases[e.item.id] = winner.id;
    }
  }
  return TradeAssets.extended(
    exchange,
    // Shared art is only identifiable by the unique markers on offers.
    // Keep the base alongside it to veto unmarked matches.
    items.values,
    aliases: aliases,
  );
}
