import 'dart:convert';

import 'item.dart';
import 'lexicon.dart';
import 'modifier_parser.dart';

// Equipment title prefixes aren't part of the Trade base type.
const _superior = r'(?:superior|образцов(?:ый|ая|ое|ые))';
final _qualityPrefix = RegExp('^$_superior +', caseSensitive: false);
final _equipmentPrefix = RegExp(
  '^(?:(?:$_superior|exceptional) +)+',
  caseSensitive: false,
);
final _separator = RegExp(r'^-{8,}$');
final _spaces = RegExp(r'[\t \u00a0\u202f]+');
final _number = RegExp(r'(?<!\d)[+-]?\d+(?:[.,]\d+)?');
final _range = RegExp(
  r'(\d+)\s*[-–]\s*(\d+)(?:\s*\((fire|cold|lightning|chaos)\))?',
);

typedef _Label = ({String label, String key, String text});

_Label? _label(String line) {
  final colon = line.indexOf(':');
  if (colon < 1 || line.startsWith('{')) return null;
  final label = line.substring(0, colon).trim();
  return (
    label: label,
    key: keyOf(label),
    text: line.substring(colon + 1).trim(),
  );
}

List<List<String>> _sections(String text) {
  final blocks = <List<String>>[];
  var block = <String>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim().replaceAll(_spaces, ' ');
    if (line.isEmpty) continue;
    if (_separator.hasMatch(line)) {
      if (block.isNotEmpty) blocks.add(block);
      block = [];
    } else {
      block.add(line);
    }
  }
  if (block.isNotEmpty) blocks.add(block);
  return blocks;
}

/// Accepts a single clipboard entry. No I/O, Flutter, game data or trade IDs.
final class ItemParser {
  const ItemParser();

  PoeItem? tryParse(String? text) {
    if (text == null || text.length > 65536) return null;
    final blocks = _sections(text);
    if (blocks.length < 2 || blocks.first.length < 2) return null;
    final first = _label(blocks.first[0]);
    final second = _label(blocks.first[1]);
    if (first == null ||
        !classLabels.contains(first.key) ||
        first.text.isEmpty ||
        second == null ||
        !rarityLabels.contains(second.key) ||
        second.text.isEmpty) {
      return null;
    }

    final rarity = rarities[keyOf(second.text)] ?? Rarity.other;
    final body = _Body();
    var names = blocks.first.skip(2).toList();
    var start = 1;
    if (names.isNotEmpty &&
        unusablePrefixes.any(keyOf(names.first).startsWith)) {
      body.status.add(ItemFlag.unusable);
      names.removeAt(0);
      if (names.isEmpty) names = blocks[start++];
    }
    if (names.isEmpty ||
        names.length > 2 ||
        start >= blocks.length ||
        names.any((s) {
          // A colon may be part of an item name, e.g. a reliquary key.
          final key = _label(s)?.key;
          return isHeader(s) ||
              fieldLabels.containsKey(key) ||
              classLabels.contains(key) ||
              rarityLabels.contains(key);
        })) {
      return null;
    }

    for (final block in blocks.skip(start)) {
      if (block.any((s) => classLabels.contains(_label(s)?.key))) return null;
      body.consume(block);
    }
    if (rarity == Rarity.gem) body.normalizeGem();

    var base = names.last;
    if (rarity == Rarity.unique ||
        (rarity == Rarity.normal && names.length == 1)) {
      // Extra sockets can appear without Quality. Keep genuine names such
      // as Exceptional Verisium when neither equipment field is present.
      final equipment = body.properties.any(
        (p) => p.field == Field.sockets || p.field == Field.quality,
      );
      base = base.replaceFirst(
        equipment ? _equipmentPrefix : _qualityPrefix,
        '',
      );
    }
    return PoeItem(
      raw: text,
      itemClass: first.text,
      rarity: rarity,
      rarityText: second.text,
      // A one-line unique has only a base, even without an Unidentified flag.
      // Keep title == baseType so the picker never treats it as a unique name.
      title: rarity == Rarity.unique && names.length == 1 ? base : names.first,
      baseType: names.length == 1 && rarity == Rarity.magic ? null : base,
      flags: Set.unmodifiable(body.status),
      properties: List.unmodifiable(body.properties),
      requirements: _requirements(body.properties),
      skills: List.unmodifiable(
        body.properties
            .where((p) => p.field == Field.skill)
            .map((p) => _skill(p.text)),
      ),
      damage: List.unmodifiable(body.properties.expand(_damage)),
      modifiers: List.unmodifiable(body.modifiers),
      otherLines: List.unmodifiable(body.other),
    );
  }
}

final class _Body {
  final status = <ItemFlag>{};
  final properties = <ItemProperty>[];
  final modifiers = <Modifier>[];
  final other = <String>[];

  // Equipped gems include the character's global bonuses in displayed totals.
  // Keep the copied text intact, but search and display the gem itself.
  static final _global = RegExp(
    r'^([+-]\d+)(%)?\s+(?:to\s+)?(levels?|quality|к уровню|к качеству|качества)\s+'
    r'(?:from global (?:modifiers|mods)|от глобальных свойств)(?:\s+\(augmented\))?$',
    caseSensitive: false,
  );

  void normalizeGem() {
    final bonuses = <Field, int>{};
    modifiers.removeWhere((mod) {
      if (!mod.lines.every((line) => _global.hasMatch(line.raw))) return false;
      other.addAll(mod.lines.map((l) => l.raw));
      return true;
    });
    for (final line in other) {
      final m = _global.firstMatch(line);
      if (m == null) continue;
      final field =
          m[2] != null ||
              keyOf(m[3]!).contains('качеств') ||
              keyOf(m[3]!) == 'quality'
          ? Field.quality
          : Field.level;
      bonuses[field] = (bonuses[field] ?? 0) + int.parse(m[1]!);
    }
    for (final entry in bonuses.entries) {
      final index = properties.indexWhere((p) => p.field == entry.key);
      if (index < 0) continue;
      final p = properties[index];
      if (p.values.isEmpty) continue;
      final value = p.values.first - entry.value;
      if (value < (p.field == Field.level ? 1 : 0)) continue;
      properties[index] = (
        field: p.field,
        label: p.label,
        text: p.field == Field.level ? '$value' : '$value%',
        values: [value],
      );
    }
  }

  void consume(List<String> block) {
    for (var i = 0; i < block.length;) {
      final line = block[i++];
      if (isHeader(line)) {
        final start = i;
        while (i < block.length && !isHeader(block[i])) {
          i++;
        }
        if (start == i) {
          other.add(line);
        } else {
          modifiers.add(parseModifier(line, block.sublist(start, i)));
        }
        continue;
      }

      final flag = flags[keyOf(line)];
      final field = _label(line);
      final span = field == null && flag == null
          ? markedStatLength(block, i - 1)
          : 0;
      if (flag != null) {
        status.add(flag);
      } else if (span > 1) {
        final start = i - 1;
        i = start + span;
        modifiers.add(parseModifier(null, block.sublist(start, i)));
      } else if (hasMarker(line) &&
          (field == null ||
              !fieldLabels.containsKey(field.key) &&
                  !line.endsWith('(augmented)'))) {
        modifiers.add(parseModifier(null, [line]));
      } else if (field != null) {
        final type = fieldLabels[field.key] ?? Field.other;
        var value = field.text;
        if (type == Field.requirements && value.isEmpty) {
          value = block.skip(i).join(', ');
          i = block.length;
        }
        final numeric = type == Field.stack
            ? value.replaceAll(RegExp(r'[ ,.](?=\d{3}(?:\D|$))'), '')
            : value;
        properties.add((
          field: type,
          label: field.label,
          text: value,
          values: List<num>.unmodifiable(
            _number.allMatches(numeric).map((m) => readNumber(m[0]!)),
          ),
        ));
      } else {
        // Untagged prose could be flavour text, instructions or an old mod.
        // Leave it visible without inventing a trade filter.
        other.add(line);
      }
    }
  }
}

GrantedSkill _skill(String text) {
  final prefix = skillLevelPrefix.firstMatch(text);
  if (prefix != null) {
    return (name: prefix[2]!, level: int.tryParse(prefix[1]!));
  }
  final suffix = skillLevelSuffix.firstMatch(text);
  if (suffix != null) {
    return (name: suffix[1]!, level: int.tryParse(suffix[2]!));
  }
  return (name: text, level: null);
}

Requirements _requirements(List<ItemProperty> properties) {
  final text = properties
      .where((p) => p.field == Field.requirements)
      .map((p) => p.text)
      .join(', ');
  final attributes = {
    for (final match in requiredAttribute.allMatches(text))
      keyOf(match[2]!): int.tryParse(match[1]!),
  };
  return (
    level: int.tryParse(requiredLevel.firstMatch(text)?[1] ?? ''),
    strength: attributes['str'] ?? attributes['сил'],
    dexterity: attributes['dex'] ?? attributes['ловк'],
    intelligence: attributes['int'] ?? attributes['инт'],
  );
}

Iterable<Damage> _damage(ItemProperty property) sync* {
  final type = switch (property.field) {
    Field.physical => DamageType.physical,
    Field.fire => DamageType.fire,
    Field.cold => DamageType.cold,
    Field.lightning => DamageType.lightning,
    Field.chaos => DamageType.chaos,
    Field.elemental => DamageType.elemental,
    _ => null,
  };
  if (type == null) return;
  for (final match in _range.allMatches(property.text)) {
    yield (
      type: match[3] == null ? type : DamageType.values.byName(match[3]!),
      min: readNumber(match[1]!),
      max: readNumber(match[2]!),
    );
  }
}
