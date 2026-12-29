part of 'filters.dart';

Iterable<Criterion> _emptyAffixFilters(PoeItem item) sync* {
  if (item.flags.contains(ItemFlag.unidentified)) return;
  final limit = switch (item.rarity) {
    Rarity.magic => 1,
    Rarity.rare => switch (itemSection(item.itemClass)) {
      'Jewels' || 'Tablet' => 2,
      _ => 3,
    },
    _ => 0,
  };
  if (limit == 0) return;

  // Only an affix header identifies both the side and the complete group.
  // Never infer unused slots from the number of lines on a plain copy.
  var prefixes = 0, suffixes = 0;
  for (final m in item.modifiers) {
    if (m.kind == AffixKind.implicit ||
        m.sources.any(Criterion._enhancements.contains)) {
      continue;
    }
    switch (m.kind) {
      case AffixKind.prefix:
        prefixes++;
      case AffixKind.suffix:
        suffixes++;
      default:
        return;
    }
  }
  if (prefixes + suffixes == 0 || prefixes > limit || suffixes > limit) return;
  for (final (kind, ru, en, used, capacity) in [
    ('prefix', 'Префиксы', 'Prefixes', prefixes, limit),
    ('suffix', 'Суффиксы', 'Suffixes', suffixes, limit),
    (
      'affix',
      'Всего аффиксов',
      'Total affixes',
      prefixes + suffixes,
      limit * 2,
    ),
  ]) {
    final free = capacity - used;
    if (free == 0) continue;
    yield Criterion(
      '${item.english ? en : ru}  $free',
      'pseudo.pseudo_number_of_empty_${kind}_mods',
      group: 'pseudo',
      value: free,
      slotLimit: capacity,
    );
  }
}

// Only complete, unconditional templates contribute. A conditional resistance
// (e.g. "while on Low Life") must not raise the always-on total.
const _elements = {
  'fire': 'огню',
  'cold': 'холоду',
  'lightning': 'молнии',
  'chaos': 'хаосу',
};
const _attributes = {
  'strength': 'силе',
  'dexterity': 'ловкости',
  'intelligence': 'интеллекту',
};

Map<String, List<String>> _templates() {
  final map = <String, List<String>>{};
  void add(String en, String ru, List<String> keys) {
    map['# $en'] = keys;
    map['# $ru'] = keys;
  }

  for (final (i, a) in _attributes.keys.indexed) {
    add('to $a', 'к ${_attributes[a]}', [a]);
    for (final b in _attributes.keys.skip(i + 1)) {
      add('to $a and $b', 'к ${_attributes[a]} и ${_attributes[b]}', [a, b]);
    }
  }
  add(
    'to all attributes',
    'ко всем характеристикам',
    _attributes.keys.toList(),
  );
  for (final (i, a) in _elements.keys.indexed) {
    map['#% to $a resistance'] = [a];
    map['#% к сопротивлению ${_elements[a]}'] = [a];
    for (final b in _elements.keys.skip(i + 1)) {
      for (final (x, y) in [(a, b), (b, a)]) {
        map['#% to $x and $y resistances'] = [x, y];
        for (final word in ['сопротивлению', 'сопротивлениям']) {
          map['#% к $word ${_elements[x]} и ${_elements[y]}'] = [x, y];
        }
      }
    }
  }
  for (final k in [
    '#% to all elemental resistances',
    '#% к сопротивлению всем стихиям',
    '#% ко всем сопротивлениям стихиям',
  ]) {
    map[k] = ['fire', 'cold', 'lightning'];
  }
  add('to maximum life', 'к максимуму здоровья', ['life']);
  add('to maximum mana', 'к максимуму маны', ['mana']);
  add('to maximum energy shield', 'к максимуму энергетического щита', [
    'energy_shield',
  ]);
  return map;
}

final _pseudoTemplates = _templates();

Iterable<String> _totalsFor(String template) sync* {
  final key = keyOf(template).replaceFirst(RegExp(r'^[+-]?#'), '#');
  for (final k in _pseudoTemplates[key] ?? const <String>[]) {
    if (_elements.containsKey(k)) {
      if (k != 'chaos') yield 'elemental_resistance';
      yield 'resistance';
    } else {
      yield k;
      if (_attributes.containsKey(k)) yield 'attributes';
    }
  }
}

bool contributesToPseudo(String description, Set<String> selected) {
  if (selected.contains(_usesId) && _remaining.hasMatch(description)) {
    return true;
  }
  if (!selected.any((s) => s.startsWith('pseudo.'))) return false;
  final line = parseModifier(null, [description]).lines.single;
  return line.rolls.length == 1 &&
      _totalsFor(
        line.template,
      ).any((k) => selected.contains('pseudo.pseudo_total_$k'));
}

List<Criterion> _pseudoFilters(List<Criterion> originals, PoeItem item) {
  final totals = <String, num>{};
  final sources = <String, Set<Criterion>>{};
  void contribute(String key, num value, Criterion f) {
    totals[key] = (totals[key] ?? 0) + value;
    (sources[key] ??= {}).add(f);
  }

  for (final f in originals) {
    for (final part in f.parts) {
      final roll = part.line?.rolls.singleOrNull;
      if (roll == null) continue;
      for (final k in _totalsFor(part.line!.template)) {
        contribute(k, roll.value, f);
      }
    }
  }
  final result = <Criterion>[];
  for (final entry in const {
    'elemental_resistance': (
      'Сумма сопротивлений стихиям',
      'Total elemental resistance',
    ),
    'attributes': ('Сумма характеристик', 'Total attributes'),
    'life': ('Всего к здоровью', 'Total maximum Life'),
  }.entries) {
    final k = entry.key;
    final value = totals[k];
    if (value == null || value == 0) continue;
    if (k == 'life' && sources[k]!.length < 2) continue;
    if (k == 'attributes' &&
        _attributes.keys.where(totals.containsKey).length < 2) {
      continue;
    }
    final label = item.english ? entry.value.$2 : entry.value.$1;
    final f = Criterion(
      '$label  $value${k.endsWith("resistance") ? "%" : ""}',
      'pseudo.pseudo_total_$k',
      group: 'pseudo',
      value: value,
      unique: item.rarity == Rarity.unique,
    );
    if (item.rarity == Rarity.unique && sources[k]!.length == 1) {
      final original = sources[k]!.single;
      if (original.value == value && original.additional.isEmpty) {
        f.scale = original.scale;
      }
    }
    for (final source in sources[k]!) {
      f._alternatives.add(source);
      source._alternatives.add(f);
    }
    result.add(f);
  }
  return result;
}
