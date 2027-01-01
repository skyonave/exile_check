import 'dart:convert';

import '../parser/item.dart';
import '../parser/lexicon.dart' show keyOf;

final _spaces = RegExp(r'\s+');
String uniqueKey(String text) =>
    keyOf(text).replaceAll('’', "'").replaceAll(_spaces, ' ');

/// One Trade name + base pair. Several pairs may share a picture or a name.
class UniqueVariant {
  const UniqueVariant(
    this.en,
    this.base,
    this.ru,
    this.ruBase,
    this.icon,
    this.category,
  );
  final String en, base, ru, ruBase, icon, category;
  String name(bool english) => english ? en : ru;
  String type(bool english) => english ? base : ruBase;
  bool matches(String title) {
    final key = uniqueKey(title);
    return key == uniqueKey(en) ||
        key == uniqueKey(ru) ||
        (en == 'Thunderfist' && key == 'громовой кулак') ||
        (en == 'Wings of Caelyn' && key == 'крылья кейлин');
  }
}

typedef CatalogMatch = ({
  String baseId,
  String baseName,
  String? uniqueName,
  String page,
  String? icon,
  String? ninjaCategory,
});

/// Localised aliases point to the same entry. A collision is not a match.
final class ItemCatalog {
  final _index = <(String, String), List<_Entry>>{};
  final _variants = <(bool, String), List<UniqueVariant>>{};

  List<UniqueVariant> variantsFor(PoeItem item) => item.rarity == Rarity.unique
      ? _variants[(item.english, uniqueKey(item.baseType ?? item.title))] ??
            const []
      : const [];

  ItemCatalog.fromJson(String text, {String? uniques}) {
    if (uniques != null) {
      final groups = jsonDecode(uniques) as Map<String, dynamic>;
      for (final group in groups.entries) {
        for (final row in group.value as List) {
          final variant = UniqueVariant(
            row[0],
            row[1],
            row[2],
            row[3],
            row[4],
            group.key,
          );
          for (final english in [true, false]) {
            final key = (english, uniqueKey(variant.type(english)));
            (_variants[key] ??= []).add(variant);
          }
        }
      }
    }
    final data = jsonDecode(text) as Map<String, dynamic>;
    if (data['version'] != 1) {
      throw const FormatException('Unknown catalog version');
    }
    for (final row in (data['bases'] as List).cast<Map<String, dynamic>>()) {
      final entry = _Entry(row);
      if (entry.id == null || entry.names.isEmpty) {
        throw const FormatException('Missing base ID or localised names');
      }
      for (final category in (row['classes'] as List).cast<String>()) {
        for (final name in entry.names) {
          final key = (keyOf(category), keyOf(name));
          (_index[key] ??= []).add(entry);
        }
      }
    }
  }

  Set<String> get icons => {
    for (final entry in _index.values.expand((rows) => rows).toSet()) ...[
      ?entry.icon,
      for (final unique in entry.uniques) ?unique.icon,
    ],
  };

  CatalogMatch? lookup(PoeItem item) {
    final base = item.baseType;
    if (base == null) return null;
    final entry = _index[(keyOf(item.itemClass), keyOf(base))]?.singleOrNull;
    if (entry == null) return null;
    final unique = item.rarity == Rarity.unique
        ? entry.uniques
              .where((u) => u.names.any((n) => keyOf(n) == keyOf(item.title)))
              .singleOrNull
        : null;
    return (
      baseId: entry.id!,
      baseName: entry.names.first,
      uniqueName: unique?.names.first,
      page: unique?.page ?? entry.page,
      icon:
          item.rarity == Rarity.unique &&
              !item.flags.contains(ItemFlag.unidentified)
          ? unique?.icon
          : entry.icon,
      ninjaCategory: switch (item.rarity) {
        Rarity.unique => unique?.category,
        Rarity.currency => entry.category,
        _ => null,
      },
    );
  }
}

final class _Entry {
  _Entry(Map<String, dynamic> row)
    : id = row['id'] as String?,
      names = (row['names'] as List).cast<String>(),
      page = row['page'] as String,
      icon = row['icon'] as String?,
      category = row['ninja'] as String?,
      uniques = (row['uniques'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(_Entry.new)
          .toList();

  final String? id;
  final List<String> names;
  final String page;
  final String? icon;
  final String? category;
  final List<_Entry> uniques;
}
