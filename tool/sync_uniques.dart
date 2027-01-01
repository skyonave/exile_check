// dart run tool/sync_uniques.dart <Trade /data/items EN> <Trade /data/items RU>
// Match localized entries by shared artwork and exact variant, never list order.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:exile_check/catalog/sections.dart';
import 'package:exile_check/parser/lexicon.dart';

typedef _Entry = ({String name, String base, String group});
Iterable<_Entry> _entries(String path) sync* {
  final data = jsonDecode(File(path).readAsStringSync());
  for (final group in data['result']) {
    for (final row in group['entries']) {
      if (row['flags']?['unique'] != true ||
          const {'INCOMPLETE', 'НЕ ГОТОВО'}.contains(row['name'])) {
        continue;
      }
      yield (
        name: row['name'] as String,
        base: row['type'] as String,
        group: group['id'] as String,
      );
    }
  }
}

const _translations = {
  'Blessed Bonds': 'Благословенные узы',
  'Caged Mammoth': 'Caged Mammoth',
  "Demigod's Virtue": 'Добродетель полубога',
  'Forbidden Gaze': 'Запретный взор',
  'Merit of Service': 'Доблесть служения',
  'The Deepest Tower': 'Глубочайшая башня',
  'The Road Warrior': 'Воин дорог',
  'Thunderfist': 'Кулаки грома',
  'Forgotten By Time': 'Забытые временем',
  'Guiding Palm': 'Направляющая длань',
  'The Dancing Dervish': 'Танцующий дервиш',
  'Wings of Caelyn': 'Крылья Кейлина',
  "Wylund's Stake": 'Доля Вилунда',
};

String _hash(String url) => sha256.convert(utf8.encode(url)).toString();
const _root = 'https://cdn.poe2db.tw/image/Art/2DItems/';
final _prefix = RegExp(
  r'^(runemastered|рунномастерск[а-я]+|runeforged|руннокован[а-я]+) ',
);
String _plain(String base) => keyOf(base).replaceFirst(_prefix, '');
int _variant(String base) {
  final prefix = _prefix.firstMatch(keyOf(base))?[1];
  if (prefix == null) return 0;
  return prefix == 'runemastered' || prefix.startsWith('рунномастер') ? 1 : 2;
}

class _Art {
  final names = <String, Set<String>>{};
  final bases = <String, Set<String>>{};
  final exact = <(String, String), Set<String>>{};
  _Art(String locale) {
    for (final section in artworkCategories.keys) {
      final hash = _hash('https://poe2db.tw/$locale/$section');
      final file = File('assets/artwork/$hash.json');
      if (!file.existsSync()) continue;
      for (final row in jsonDecode(file.readAsStringSync())) {
        final String base = row[0], url = row[2];
        final String? name = row[1];
        if (!url.startsWith(_root)) continue;
        if (name == null) {
          (bases[base] ??= {}).add(url);
        } else {
          (names[name] ??= {}).add(url);
          (exact[(name, base)] ??= {}).add(url);
        }
      }
    }
  }
}

String _category(_Entry e) => switch (e.group) {
  'accessory' => 'UniqueAccessories',
  'armour' => 'UniqueArmours',
  'flask' => e.base.endsWith(' Charm') ? 'UniqueCharms' : 'UniqueFlasks',
  'map' => 'UniqueTablets',
  'weapon' => 'UniqueWeapons',
  'sanctum' => 'UniqueSanctumRelics',
  'jewel' => 'UniqueJewels',
  _ => throw StateError('Unknown category $e'),
};

void main(List<String> args) {
  if (args.length != 2) {
    throw ArgumentError('Expected EN and RU /data/items paths');
  }
  final en = _Art('us'), ru = _Art('ru');
  final russian = _entries(args[1]).toSet();
  final used = <_Entry>{};
  final output = <String, List<String>>{};
  for (final entry in _entries(args[0])) {
    final name = keyOf(entry.name), base = _plain(entry.base);
    final pictures = en.names[name] ?? const <String>{};
    final candidates = russian
        .where(
          (other) =>
              entry.group == other.group &&
              _variant(entry.base) == _variant(other.base) &&
              (other.name == _translations[entry.name] ||
                  (ru.names[keyOf(other.name)] ?? const <String>{}).any(
                    pictures.contains,
                  )),
        )
        .toList();
    // Legacy bases and Grand Spectrum have multiple variants with the same name.
    if (candidates.length > 1) {
      final bases = en.bases[base] ?? const <String>{};
      final exact = en.exact[(name, base)] ?? const <String>{};
      candidates.removeWhere((o) {
        final localized =
            ru.exact[(keyOf(o.name), _plain(o.base))] ?? const <String>{};
        if (exact.isNotEmpty || localized.isNotEmpty) {
          return !localized.any(exact.contains);
        }
        return !(ru.bases[_plain(o.base)] ?? const <String>{}).any(
          bases.contains,
        );
      });
    }
    final other = candidates.singleOrNull;
    if (other == null || !used.add(other)) {
      throw StateError('Review $entry => $candidates');
    }
    // Reuse artwork, never the base or the price.
    final icons = en.exact[(name, base)] ?? en.names[name] ?? en.bases[base];
    if (icons == null || icons.isEmpty) {
      throw StateError('Missing art for $entry');
    }
    final url = (icons.toList()..sort()).first;
    final hash = _hash(url);
    if (!File('assets/artwork/$hash.webp').existsSync()) {
      throw StateError('Missing $url');
    }
    final icon = Uri.decodeComponent(
      url.substring(_root.length, url.length - '.webp'.length),
    );
    (output[_category(entry)] ??= []).add(
      jsonEncode([entry.name, entry.base, other.name, other.base, icon]),
    );
  }
  if (used.isEmpty || used.length != russian.length) {
    throw StateError('Unmatched ${russian.difference(used)}');
  }
  final groups = [
    for (final group in output.entries)
      '  "${group.key}":[\n    ${(group.value..sort()).join(",\n    ")}\n  ]',
  ];
  File(
    'assets/uniques.json',
  ).writeAsStringSync('{\n${groups.join(",\n")}\n}\n');
  stdout.writeln('Matched ${used.length} Trade variants');
}
