import '../parser/item.dart';
import 'dart:convert';
import '../parser/lexicon.dart';

final class TradeAsset {
  const TradeAsset(this.id, this.en, this.ru, this.asset, this.group);
  final String id, en, ru, asset, group;

  String get ninjaGroup {
    // Trade groups by mechanic, poe.ninja by exchange overview.
    if (en.contains('Soul Core of ') ||
        id.endsWith('-thesis') ||
        id == 'raven-touched-shard') {
      return 'SoulCores';
    }
    if (group == 'Vaal') return 'Currency';
    if (group == 'Expedition') {
      if (id.startsWith('emergent-')) return 'Runes';
      if (id.startsWith('carved-')) return 'Idols';
      if (const {
        'medveds-saga',
        'voranas-saga',
        'uhtreds-saga',
        'olroths-saga',
      }.contains(id)) {
        return 'Ritual';
      }
    }
    if (const {
      'simulacrum-splinter',
      'simulacrum',
      'an-audience-with-the-king',
      'call-of-the-shadows',
      'head-of-the-king',
    }.contains(id)) {
      return 'Fragments';
    }
    if (group == 'Ritual' && en.contains('Idol')) return 'Idols';
    return group;
  }
}

final class TradeAssets {
  TradeAssets.fromJson(String text) {
    final entries = jsonDecode(text) as Map<String, dynamic>;
    for (final entry in entries.entries) {
      final r = entry.value;
      final icon = TradeAsset(
        entry.key,
        r['en'],
        r['ru'],
        'assets/artwork/${r['asset']}',
        r['group'],
      );
      _ids[icon.id] = icon;
      for (final name in {keyOf(icon.en), keyOf(icon.ru)}) {
        (_names[name] ??= {}).add(icon);
      }
    }
  }

  final _ids = <String, TradeAsset>{};
  final _names = <String, Set<TradeAsset>>{};
  Iterable<TradeAsset> get all => _ids.values;
  TradeAsset? byId(String id) => _ids[id];
  TradeAsset? forItem(PoeItem item) {
    final exact = named(item.title);
    if (exact != null) return exact;
    final level = item.value(Field.level);
    if (level == null) return null;
    final gem =
        named('${item.title} (Level $level)') ??
        named('${item.title} (уровень $level)');
    return gem?.group == 'UncutGems' ? gem : null;
  }

  TradeAsset? named(String text) => _names[keyOf(text)]?.singleOrNull;
}
