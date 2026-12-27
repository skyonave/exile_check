part of 'filters.dart';

const _usesId = 'pseudo.pseudo_number_of_uses_remaining';
final _remaining = RegExp(
  r'(?:осталось (?:зарядов|использований)|uses? remaining)\s*[-–—:]?\s*(\d+)'
  r'|(\d+)(?:\([\d–-]+\))?\s+(?:uses? remaining|осталось использований)',
  caseSensitive: false,
);

Criterion? _tabletUses(PoeItem item) {
  // Plain copy can leave this line unmarked. Do not read a player's note.
  for (final text in [
    for (final mod in item.modifiers) ...mod.lines.map((l) => l.text),
    ...item.otherLines,
    for (final p in item.properties)
      if (p.field == Field.other &&
          const {
            'осталось зарядов',
            'осталось использований',
            'uses remaining',
            'use remaining',
          }.contains(keyOf(p.label)))
        '${p.label}: ${p.text}',
  ]) {
    final match = _remaining.firstMatch(text);
    if (match == null) continue;
    final n = int.tryParse(match[1] ?? match[2]!);
    if (n == null) continue;
    return Criterion(
      item.english ? 'Uses remaining: $n' : 'Осталось зарядов: $n',
      _usesId,
      group: 'pseudo',
      value: n,
    );
  }
  return null;
}

// The fixed +1 and rolled +1–2 mods have distinct listing hashes. Trade
// sometimes labels the rolled one in the singular and the fixed one with #.
const _tabletCounts = [
  ('explicit.stat_358129101', 'explicit.stat_775597083'), // Azmeri Spirits
  ('explicit.stat_3240183538', 'explicit.stat_3040603554'), // Strongboxes
  ('explicit.stat_395808938', 'explicit.stat_2162684861'), // Essences
  ('explicit.stat_1468737867', 'explicit.stat_3042527515'), // Shrines
];

extension on StatIndex {
  List<String>? _tabletIds(Criterion f) {
    if (f.id != 'explicit') return null;
    final line = f.line!;
    final ids = _direct(_normal(line.template), f.id);
    for (final (fixed, rolled) in _tabletCounts) {
      if (!ids.contains(fixed) && !ids.contains(rolled)) continue;
      if (!_active.contains(fixed) || !_active.contains(rolled)) return null;
      final roll = line.rolls.singleOrNull;
      if ((roll?.max ?? roll?.value ?? 1) > 1) return [rolled];
      if (f.mod?.kind == AffixKind.prefix || roll?.max == 1) return [fixed];
      // Plain clipboard text can lack the tier range. Either hash may
      // represent one encounter. Apply the same bounds to both.
      return [fixed, rolled];
    }
    return null;
  }
}

// Trade indexes some countable effects only in the singular. Keep the
// clipboard text and roll intact, changing only the search template.
const _tabletForms = {
  '# additional rare chests': 'an additional rare chest',
  '# additional essences': 'an additional essence',
  '# additional shrines': 'an additional shrine',
  '# additional summoning circles': 'an additional summoning circle',
  '# additional rogue exiles': '# additional rogue exile',
  '# additional azmeri spirits': '# additional azmeri spirit',
  '# additional times': 'an additional time',
  '# additional rare monsters when stabilised':
      'an additional rare monster when stabilised',
  '# extra packs': '# extra pack',
  '# additional rare modifiers': '# additional rare modifier',
  '# additional random modifiers': '# additional random modifier',
  '# additional bosses encased': '# additional boss encased',
  '# vaal relics': '# vaal relic',
  '# buried strongboxes': '# buried strongbox',
  '# additional verisium sentries': '# additional verisium sentry',
  'the first # unearthed runic monsters will be rare monsters':
      'the first unearthed runic monster will be a rare monster',
  'дополнительных редких сундуков: #': 'дополнительный редкий сундук',
  'дополнительные сущности: #': 'дополнительную сущность',
  'дополнительных алтарей: #': 'дополнительный алтарь',
  'дополнительных ритуальных кругов: #': 'дополнительный ритуальный круг',
  'дополнительно # раза': 'дополнительно # раз',
  'дополнительно # раз(-а)': 'дополнительно # раз',
  '# дополнительных редких монстров при стабилизации':
      'дополнительного редкого монстра при стабилизации',
  '# дополнительные группы монстров': '# дополнительная группа монстров',
  '# дополнительными случайными свойствами':
      '# дополнительным случайным свойством',
  '# дополнительных заточенных боссов': '# дополнительного заточенного босса',
  '# дополнительных веризиевых стражей': '# дополнительного веризиевого стража',
  'первый # раскопанных рунический монстра(-ов) на карте будут редкими':
      'первый раскопанный рунический монстр на карте будет редким',
};

StatLine _tabletLine(StatLine line) {
  if (line.rolls.length != 1) return _filterLine(line);
  final key = _normal(line.template);
  var template = key;
  if (key == '#% increased gold found in map') {
    template = '$key (gold piles)';
  } else if (key == '#% увеличение количества находимого на карте золота') {
    template = '$key (кучи золота)';
  } else if (key.contains('delirium mirror timer')) {
    template = key.replaceFirst('# seconds', '# second');
  } else if (key.contains('таймер зеркала делириума')) {
    template = key.replaceFirst(RegExp(r'# секунд(?:\(-ы\)|ы)?$'), '# секунду');
  } else {
    for (final entry in _tabletForms.entries) {
      if (!key.contains(entry.key)) continue;
      template = key.replaceFirst(entry.key, entry.value);
      break;
    }
  }
  // Expedition counts appear as a literal "1" in the API, even when
  // the copied tablet has a variable range.
  if (template == key) {
    if (key.startsWith('экспедиции на карте содержат ') ||
        key.startsWith('expeditions contain ')) {
      return line;
    }
    return _filterLine(line);
  }
  return StatLine(
    raw: line.raw,
    text: line.text,
    template: template,
    rolls: line.rolls,
    unscalable: line.unscalable,
  );
}
