import '../catalog/sections.dart' show itemSection;
import '../parser/item.dart';
import '../parser/lexicon.dart';
import '../parser/stat_pattern.dart';
import '../parser/stat_patterns.g.dart';
import '../parser/modifier_parser.dart';
import 'market_http.dart';
import 'stat_aliases.dart';
import 'ninja.dart';
import 'categories.dart';
import 'roll_scale.dart';
import 'quality.dart';
import 'waystones.dart';

part 'pseudo.dart';
part 'tablets.dart';

enum Identification { any, identified, unidentified }

enum Corruption {
  clean,
  corrupted,
  any;

  static Corruption of(PoeItem item) =>
      item.flags.contains(ItemFlag.corrupted) ? corrupted : clean;
}

enum FilterSection { base, pseudo, other, affixes, desecrated, emptyAffixes }

/// State belongs to one item view. Numeric edits activate the row.
class Criterion {
  Criterion(
    this.label,
    this.id, {
    this.value,
    this.at20,
    this.unique = false,
    this.fixedSource = false,
    this.offerFracture = false,
    this.slotLimit,
    this.group = 'equipment_filters',
    this.line,
    this.mod,
    this.property,
  }) : min = value == null ? '' : amount(value);
  final String label, group;
  MapEntry<String, String>? passiveChoice;
  final bool unique;
  final bool fixedSource;
  final bool offerFracture;
  final int? slotLimit;
  // Trade skill filters all require a level in the clipboard.
  bool get informational => id == 'skill' && value == null;
  bool get sockets => id == 'rune_sockets' || id == 'gem_sockets';
  int copies = 1;
  bool get legacy => line != null && isLegacy(line!.text);
  static final _legacyPattern = RegExp(
    r'^(?:Наследие [-–—] |Legacy of )',
    caseSensitive: false,
  );
  static bool isLegacy(String text) => _legacyPattern.hasMatch(text);
  String get legacyName => label.replaceFirst(_legacyPattern, '');
  static final _effectPattern = RegExp(
    r'дубликат Наследий|per duplicate Mage.s Legacy',
    caseSensitive: false,
  );
  bool get legacyEffect => line != null && _effectPattern.hasMatch(line!.text);
  bool get pseudo => group == 'pseudo';
  late RollScale? scale = slotLimit != null
      ? null
      : RollScale.forValue(
          value,
          unique: unique,
          line: line,
          field: id,
        );
  int sliderRevision = 0;
  final _alternatives = <Criterion>{};
  bool _enabled = false;
  bool get enabled => _enabled;
  set enabled(bool value) {
    _enabled = value && !informational;
    if (!value) {
      for (final part in parts) {
        part.passiveChoice = null;
      }
    }
    if (value) {
      for (final alt in _alternatives) {
        alt._enabled = false;
      }
    }
  }

  bool get preferPseudo =>
      pseudo &&
      _alternatives.any(
        (f) =>
            f.section == FilterSection.affixes ||
            f.section == FilterSection.desecrated,
      );
  bool visibleFor(Identification mode) =>
      mode != Identification.unidentified ||
      (section == FilterSection.base &&
          const {'ilvl', 'quality', 'rune_sockets', 'map_tier'}.contains(id));
  String id;
  static const _selectable = {
    ModSource.fractured,
    ModSource.desecrated,
    ModSource.crafted,
  };
  static const _enhancements = {
    ModSource.rune,
    ModSource.enchant,
    ModSource.sanctum,
  };
  late final List<ModSource> sourceChoices = [
    if (offerFracture) ModSource.fractured,
    if (mod case final m? when !fixedSource)
      for (final source in {
        ...m.sources,
        if (m.kind == AffixKind.implicit) ModSource.implicit,
      })
        if (_selectable.contains(source) ||
            m.lines.every(
              (l) =>
                  pairedSources[source.name]?.contains(statKey(l.template)) ==
                  true,
            ))
          source,
  ];
  bool get canSwitchFracture => sourceChoices.contains(ModSource.fractured);
  bool get canSwitchDesecration => sourceChoices.contains(ModSource.desecrated);

  void setDesecrated(bool exact) => setSource(ModSource.desecrated, exact);
  void setFractured(bool exact) => setSource(ModSource.fractured, exact);

  // Trade accepts one source per stat. All lines of a hybrid share the choice.
  void setSource(ModSource source, bool exact) {
    if (!sourceChoices.contains(source)) return;
    for (final part in parts) {
      part.id = exact ? source.name : 'explicit';
      part.passiveChoice = null;
    }
    enabled = true;
  }

  FilterSection get section => pseudo
      ? (slotLimit == null ? FilterSection.pseudo : FilterSection.emptyAffixes)
      : switch (id) {
          _ when canSwitchDesecration => FilterSection.desecrated,
          'skill' || 'implicit' || 'rune' || 'enchant' => FilterSection.other,
          _
              when mod?.kind == AffixKind.implicit ||
                  mod?.sources.any(_enhancements.contains) == true =>
            FilterSection.other,
          _ => line == null ? FilterSection.base : FilterSection.affixes,
        };
  final num? value;
  final num? at20;
  final StatLine? line;
  final Modifier? mod;
  final ItemProperty? property;
  // A clipboard header identifies one affix, including hybrid modifiers.
  final additional = <Criterion>[];
  Iterable<Criterion> get parts => [this, ...additional];
  String min, max = '';

  Criterion selectedCopy() =>
      Criterion(
          label,
          id,
          value: value,
          unique: unique,
          fixedSource: fixedSource,
          offerFracture: offerFracture,
          slotLimit: slotLimit,
          group: group,
          line: line,
          mod: mod,
          property: property,
        )
        ..copies = copies
        ..passiveChoice = passiveChoice
        ..additional.addAll(additional.map((c) => c.selectedCopy()))
        ..enabled = true
        ..min = min
        ..max = max;

  Json get range {
    final result = <String, dynamic>{};
    for (final entry in {'min': min, 'max': max}.entries) {
      if (entry.value.trim().isEmpty) continue;
      final n = num.tryParse(entry.value.replaceAll(',', '.'));
      if (n == null || !n.isFinite) {
        throw MarketError(
          'Проверь число в «$label»',
          null,
          'Invalid number in $label',
        );
      }
      if (id == _usesId && (n < 0 || n % 1 != 0)) {
        throw const MarketError(
          'Число зарядов должно быть целым и неотрицательным',
          null,
          'Uses must be a non-negative integer',
        );
      }
      if (slotLimit case final limit? when n < 0 || n > limit || n % 1 != 0) {
        throw MarketError(
          'Число свободных мест должно быть целым от 0 до $limit',
          null,
          'Empty slots must be an integer from 0 to $limit',
        );
      }
      if (id == 'quality' && (n < 0 || n % 1 != 0)) {
        throw const MarketError(
          'Качество должно быть целым и неотрицательным',
          null,
          'Quality must be a non-negative integer',
        );
      }
      if (id == 'ilvl' && (n < 1 || n > 100 || n % 1 != 0)) {
        throw const MarketError(
          'Уровень предмета от 1 до 100',
          null,
          'Item level must be an integer from 1 to 100',
        );
      }
      if (group == 'map_filters' &&
          (n % 1 != 0 ||
              (id == 'map_tier' && n < 1) ||
              (id == 'map_revives' && n < 0))) {
        throw MarketError(
          'Проверь целое значение в «$label»',
          null,
          'Check the whole number in $label',
        );
      }
      if (id == 'gem_level' && (n < 1 || n % 1 != 0)) {
        throw const MarketError(
          'Уровень камня должен быть целым и положительным',
          null,
          'Gem level must be a positive integer',
        );
      }
      result[entry.key] = n;
    }
    if (slotLimit != null && result.isEmpty) {
      throw MarketError(
        'Укажи число свободных мест',
        null,
        'Enter the number of empty slots',
      );
    }
    if (result.length == 2 && result['min'] > result['max']) {
      throw MarketError(
        'Минимум больше максимума в «$label»',
        null,
        'Minimum exceeds maximum for $label',
      );
    }
    return result;
  }

  static final _recovery = RegExp(
    r'^(?:recovers? |восстанавливает |восстановление ).*(?:life|mana|здоровья|маны).*(?:sec|сек)',
    caseSensitive: false,
  );
  static bool isRecovery(String text) => _recovery.hasMatch(text);
  static List<Criterion> _gem(PoeItem item) {
    final result = <Criterion>[];
    for (final field in [Field.level, Field.quality, Field.sockets]) {
      final p = item.fields(field).firstOrNull;
      if (p == null) continue;
      final value = field == Field.sockets
          ? item.sockets.length
          : p.values.firstOrNull;
      if (value == null) continue;
      final id = switch (field) {
        Field.level => 'gem_level',
        Field.sockets => 'gem_sockets',
        _ => 'quality',
      };
      final filter = Criterion(
        p.label,
        id,
        value: value,
        property: p,
        group: field == Field.quality ? 'type_filters' : 'misc_filters',
      )..enabled = field != Field.quality && value > 0;
      filter.scale = null;
      result.add(filter);
    }
    return result;
  }

  // Named notables have no numeric rolls. "Allocates # Sinister Jewel
  // sockets" and other numeric modifiers are ordinary stats.
  static bool _allocation(String label) {
    final key = keyOf(label);
    return (key.startsWith('allocates ') || key.startsWith('активирует ')) &&
        !rollPattern.hasMatch(label);
  }

  static Iterable<Criterion> _waystone(PoeItem item) sync* {
    for (final entry in waystoneFilters.entries) {
      final p = item.fields(entry.key).firstOrNull;
      final tier = entry.key == Field.waystoneTier;
      final value =
          p?.values.firstOrNull ??
          (tier ? waystoneTier(item.baseType ?? item.title) : null);
      if (value == null) continue;
      final filter = Criterion(
        p?.label ?? (item.english ? 'Waystone Tier' : 'Уровень путевого камня'),
        entry.value,
        group: 'map_filters',
        property: p,
        value: value,
      );
      if (tier || (entry.key == Field.revives && value == 0)) {
        filter.max = filter.min;
        filter.scale = null;
      }
      filter.enabled =
          tier ||
          (value > 0 &&
              (entry.key == Field.monsterRarity ||
                  entry.key == Field.monsterEffectiveness));
      yield filter;
    }
  }

  /// Initial editor state, including optional filters missing from the copy.
  static List<Criterion> forSearch(PoeItem item) {
    final filters = from(item);
    final normal = item.rarity == Rarity.normal;
    final magic = item.rarity == Rarity.magic;
    if ((normal || magic) && !item.isTablet && !item.isWaystone) {
      filters.where((f) => f.id == 'ilvl').firstOrNull?.enabled = true;
    }
    final sockets = filters.where((f) => f.id == 'rune_sockets').firstOrNull;
    if (sockets != null) {
      final count = item.sockets.length;
      final limit = item.baseSocketLimit;
      sockets.enabled =
          (normal && count > 0) || (magic && limit != null && count > limit);
    } else if (item.rarity != Rarity.unique && item.baseSocketLimit != null) {
      filters.add(Criterion('Sockets', 'rune_sockets', value: 0)..min = '1');
    }
    // Append new rows so existing snapshot indices stay valid.
    if (item.quality == null && item.supportsQuality) {
      filters.add(
        Criterion(
          item.english ? 'Quality' : 'Качество',
          'quality',
          value: 0,
          group: 'type_filters',
        ),
      );
    }
    if (item.rarity != Rarity.unique) {
      for (final filter in filters.where((f) => f.preferPseudo)) {
        filter.enabled = true;
      }
    }
    return filters;
  }

  static List<Criterion> from(PoeItem item) {
    if (item.isGem) return _gem(item);
    if (item.isWombgift) {
      final level =
          item.fields(Field.itemLevel).firstOrNull ??
          item.fields(Field.level).firstOrNull;
      return [
        if (level != null && level.values.isNotEmpty)
          Criterion(
            level.label,
            'ilvl',
            value: level.values.first,
            property: level,
            group: 'type_filters',
          )..enabled = true,
      ];
    }
    final result = <Criterion>[];
    final unique = item.rarity == Rarity.unique;
    final quality = QualityPreview(item);
    final aps = item.value(Field.attacksPerSecond);
    if (aps != null && item.damage.isNotEmpty) {
      num dps(Iterable<Damage> lines) =>
          (lines.fold<num>(0, (sum, d) => sum + d.min + d.max) * aps * 50)
              .round() /
          100;
      final physical = item.damage.where((d) => d.type == DamageType.physical);
      final phys = dps(physical);
      num? projected(Iterable<Damage> lines) =>
          quality.available && phys > 0 ? dps(lines.map(quality.at20)) : null;
      final ele = dps(
        item.damage.where(
          (d) => d.type != DamageType.physical && d.type != DamageType.chaos,
        ),
      );
      final total = dps(item.damage);
      if (total > phys && total > ele) {
        result.add(
          Criterion(
            'Общий DPS',
            'dps',
            value: total,
            at20: projected(item.damage),
            unique: unique,
          ),
        );
      }
      if (phys > 0) {
        result.add(
          Criterion(
            'Физический DPS',
            'pdps',
            value: phys,
            at20: projected(physical),
            unique: unique,
          ),
        );
      }
      if (ele > 0) {
        result.add(
          Criterion('Стихийный DPS', 'edps', value: ele, unique: unique),
        );
      }
    }
    const ids = {
      Field.attacksPerSecond: 'aps',
      Field.criticalChance: 'crit',
      Field.armour: 'ar',
      Field.evasion: 'ev',
      Field.energyShield: 'es',
      Field.ward: 'ward',
      Field.spirit: 'spirit',
      Field.waystoneTier: 'map_tier',
      Field.quality: 'quality',
      Field.itemLevel: 'ilvl',
      Field.sockets: 'rune_sockets',
    };
    final section = itemSection(item.itemClass);
    final waystone = section == 'Waystones';
    if (waystone) result.addAll(_waystone(item));
    for (final p in item.properties) {
      if (waystone && p.field == Field.waystoneTier) continue;
      if (p.field == Field.skill) {
        final line = parseModifier(null, [
          '${p.label}: ${p.text}',
        ]).lines.single;
        result.add(
          Criterion(
            line.text,
            'skill',
            property: p,
            unique: unique,
            line: line,
            group: 'stats',
            value: line.rolls.singleOrNull?.value,
          ),
        );
        continue;
      }
      final id = ids[p.field];
      if (id == null) continue;
      final v = p.field == Field.sockets
          ? item.sockets.length
          : p.values.firstOrNull;
      if (v != null) {
        result.add(
          Criterion(
            p.label,
            id,
            value: v,
            at20: quality.defence(p.field, v),
            property: p,
            unique: unique,
            group: switch (p.field) {
              Field.itemLevel || Field.quality => 'type_filters',
              Field.waystoneTier => 'map_filters',
              _ => 'equipment_filters',
            },
          ),
        );
      }
    }
    final tablet = item.isTablet;
    final uses = tablet ? _tabletUses(item) : null;
    if (uses != null) result.add(uses);
    final jewel = section == 'Jewels';
    final megalomaniac =
        jewel &&
        unique &&
        const {'megalomaniac', 'мания величия'}.contains(keyOf(item.title));
    final mods = [
      ...item.modifiers,
      // Standard copy omits the advanced modifier headings.
      if (megalomaniac)
        for (final text in item.otherLines)
          if (_allocation(text)) parseModifier(null, [text]),
      // Ctrl+C omits unique headers. Only promote complete known stat
      // descriptions, not numbers in flavour text or instructions.
      if (unique && !item.modifiers.any((m) => m.header != null))
        for (final text in item.otherLines)
          if (!_allocation(text) &&
              !isRecovery(text) &&
              statPatterns.containsKey(clipboardKey(text)))
            parseModifier(null, [text]),
      if ((item.rarity == Rarity.rare || item.rarity == Rarity.magic) &&
          !item.modifiers.any((m) => m.header != null))
        for (final text in [
          ...item.otherLines,
          // Plain RU copy puts the count after a colon, like a property.
          if (tablet)
            for (final p in item.properties)
              if (p.field == Field.other &&
                  p.values.isNotEmpty &&
                  keyOf(p.label).startsWith('на карте можно встретить '))
                '${p.label}: ${p.text}',
        ])
          if (rollPattern.hasMatch(text) && !isRecovery(text))
            parseModifier(null, [text]),
    ];
    final legacies = <String, Criterion>{};
    for (final mod in mods) {
      // A tablet's base already specifies the encounter. Trade has a
      // separate counter independent of the wording of that implicit.
      if (uses != null &&
          mod.kind == AffixKind.implicit &&
          mod.lines.any((l) => _remaining.hasMatch(l.text))) {
        continue;
      }
      final source = switch (mod.sources) {
        final s when s.any(_enhancements.contains) =>
          s.firstWhere(_enhancements.contains).name,
        final s when s.any(_selectable.contains) => 'explicit',
        _ => mod.kind == AffixKind.implicit ? 'implicit' : 'explicit',
      };
      final offerFracture =
          (item.rarity == Rarity.rare || item.rarity == Rarity.magic) &&
          mod.sources.isEmpty &&
          (mod.kind == AffixKind.prefix ||
              mod.kind == AffixKind.suffix ||
              mod.kind == AffixKind.explicit) &&
          mod.lines.every((line) => StatIndex._hasFracture(line.template));
      Criterion? first;
      for (final rawLine in mod.lines) {
        if (uses != null && _remaining.hasMatch(rawLine.text)) continue;
        final line = tablet && source == 'explicit'
            ? _tabletLine(rawLine)
            : _filterLine(rawLine);
        final rolls = line.rolls;
        final label = line.text.replaceAllMapped(rollPattern, (m) => m[1]!);
        final single = rolls.length == 1 ? rolls.first.value : null;
        final pair =
            rolls.length == 2 &&
            RegExp(
              r'\bto\b| до |[0-9]–[0-9]',
              caseSensitive: false,
            ).hasMatch(label);
        final value = pair ? (rolls[0].value + rolls[1].value) / 2 : single;
        // Trade lists the same named passive in multiple sources. On
        // Megalomaniac it is always an enchant, even under a unique header.
        final allocation =
            (megalomaniac || source == 'enchant') && _allocation(label);
        final jewelPassive = jewel && allocation;
        final part = Criterion(
          label,
          jewelPassive ? 'enchant' : source,
          fixedSource: jewelPassive,
          offerFracture: offerFracture && !allocation,
          unique: unique,
          value: value,
          line: line,
          mod: mod,
          group: 'stats',
        );
        if (!unique && !allocation && part.sourceChoices.isNotEmpty) {
          part.id = 'explicit';
        }
        if (unique && part.legacy && mod.lines.length == 1) {
          final key = _normal(label);
          final existing = legacies[key];
          if (existing != null) {
            existing.copies++;
            continue;
          }
          legacies[key] = part;
        }
        // Two allocations can share one clipboard header, but are
        // independently selectable in Trade.
        if (jewelPassive) {
          result.add(part);
          first = null;
        } else if (first == null) {
          result.add(part);
          first = part;
        } else {
          first.additional.add(part);
        }
      }
    }
    result.addAll(_pseudoFilters(result, item));
    result.addAll(_emptyAffixFilters(item));
    return result;
  }
}

// Keep literal numbers (e.g. "per 10 Strength") out of input fields.
// The original parser record always retains every slot, including constants.
StatLine _filterLine(StatLine line) {
  if (line.rolls.isEmpty) return line;
  final mask = statPatterns[statKey(line.template)];
  if (mask == null || !mask.contains('0') || mask.length != line.rolls.length) {
    return line;
  }
  final rolls = <Roll>[];
  var i = 0;
  final template = line.text.replaceAllMapped(rollPattern, (m) {
    final position = i++;
    if (mask[position] == '0') return m[1]!;
    rolls.add(line.rolls[position]);
    return m[1]!.startsWith('+') ? '+#' : '#';
  });
  return StatLine(
    raw: line.raw,
    text: line.text,
    template: template,
    rolls: rolls,
    unscalable: line.unscalable,
  );
}

final _pluralSeconds = RegExp(r'# seconds\b');
final _pluralRuSeconds = RegExp(r'# секунд(?:ы|у|а)?(?= |$)');
String _normal(String text) => keyOf(text)
    .replaceFirst('наследие — ', 'наследие - ')
    .replaceFirst('наследие – ', 'наследие - ')
    .replaceFirst(
      RegExp(r'(?:ячейк[иуа]|ячеек) для оберегов'),
      'ячейку для оберегов',
    )
    .replaceFirst('has +# charm slots', 'has +# charm slot')
    .replaceFirst('has # charm slots', 'has # charm slot')
    .replaceFirst(
      'charms gain # charges per second',
      'charms gain # charge per second',
    )
    .replaceFirst('# metres to ', '# metre to ')
    .replaceFirst(
      'you can apply an additional curse',
      'you can apply # additional curses',
    )
    .replaceAll(_pluralSeconds, '# second')
    .replaceAll(_pluralRuSeconds, '# секунда')
    .replaceAll('# stacks of critical weakness', '# stack of critical weakness')
    .replaceAll(
      '# зарядов критической уязвимости',
      '# заряд критической уязвимости',
    )
    .replaceAll(
      '# заряда критической уязвимости',
      '# заряд критической уязвимости',
    )
    .replaceFirst(RegExp(r'^-#'), '#')
    .replaceAll(RegExp(r'\+?(?:#|\d+(?:[.,]\d+)?)'), '#')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class UnknownStat extends MarketError {
  UnknownStat(this.filter)
    : super(
        'Нет точного фильтра Trade для «${filter.label}»',
        null,
        'No exact Trade filter for “${filter.label}”.',
      );
  final Criterion filter;
}

class AmbiguousPassive extends MarketError {
  AmbiguousPassive(this.filter, this.options, {this.names = const {}})
    : super(
        'У «${filter.label}» несколько вариантов в Trade',
        null,
        'Multiple Trade matches for “${filter.label}”',
      );
  final Criterion filter;
  final List<String> options;
  final Map<String, String> names;
}

class StatIndex {
  final StatAliases? aliases;
  final _active = <String>{};
  final _equivalentLabels = <String, String>{};
  final _literalLabels = <String, String>{};
  static const _jewelKeystone = 'explicit.stat_3831171903|';

  // Only verbatim equivalent, same-domain Trade entries may form an OR.
  // Never do this for approximate, local/global or learned matches.
  List<String> _equivalent(Criterion f) {
    final key = _inverse(f) ?? _normal(f.line!.template);
    final ids = (_byTemplate[key] ?? const <String>{})
        .where((id) => id.startsWith('${f.id}.'))
        .toList();
    if (ids.length < 2 ||
        ids.any(
          (id) =>
              !_equivalentLabels.containsKey(id) ||
              _local.contains(id) ||
              _localFields.containsKey(id.split('.').last),
        )) {
      return const [];
    }
    final group = equivalentStats[ids.first];
    final text = _equivalentLabels[ids.first];
    return ids.every(
          (id) => equivalentStats[id] == group && _equivalentLabels[id] == text,
        )
        ? ids
        : const [];
  }

  Set<String> _direct(String key, String domain) =>
      (_byTemplate[key] ?? const <String>{})
          .where((id) => id.startsWith('$domain.'))
          .toSet();

  Set<String> _ids(String key, String domain) {
    final direct = _direct(key, domain);
    if (direct.isNotEmpty || aliases == null) return direct;
    return aliases!
        .lookup(key)
        .where((id) => id.startsWith('$domain.') && _active.contains(id))
        .toSet();
  }

  final _byTemplate = <String, Set<String>>{};
  final _local = <String>{};
  static const legacyPrefix = 'explicit.stat_264262054|';
  static const legacyEffectId = 'explicit.stat_3874491706';
  // Trade can list two stat IDs with the same label, even within one domain.
  static const _localFields = {
    'stat_53045048': Field.evasion,
    'stat_124859000': Field.evasion,
    'stat_3484657501': Field.armour,
    'stat_1062208444': Field.armour,
    'stat_4052037485': Field.energyShield,
    'stat_210067635': Field.attacksPerSecond,
    'stat_691932474': Field.attacksPerSecond,
    'stat_2375316951': Field.criticalChance,
  };
  StatIndex(List<Json> entries, {this.aliases}) {
    final digit = RegExp(r'\d');
    for (final row in entries) {
      final id = row['id'], text = row['text'];
      if (id is! String || text is! String || row['option'] != null) continue;
      _active.add(id);
      if (digit.hasMatch(text)) {
        _literalLabels[id] = compactStat(text).replaceAll('+#', '#');
      }
      if (text.contains('\n') || equivalentStats.containsKey(id)) {
        _equivalentLabels[id] = text;
      }
      if (tradeLocalSuffix.hasMatch(text)) _local.add(id);
      final key = _normal(text.replaceFirst(tradeLocalSuffix, ''));
      (_byTemplate[key] ??= {}).add(id);
      for (final alias in expandedDescriptions[id] ?? const <String>[]) {
        (_byTemplate[_normal(alias)] ??= {}).add(id);
      }
    }
  }

  // If Trade indexes the complete description as one stat, preserve its one
  // editable range. Never reinterpret a hybrid with independent numeric rolls.
  Iterable<Criterion> _partsFor(Criterion filter) {
    if (filter.additional.isEmpty || filter.line == null) return filter.parts;
    final parts = filter.parts.toList();
    final numeric = parts.where((part) => part.value != null).toList();
    if (numeric.length > 1 ||
        parts.any((p) => p.line == null || p.id != filter.id)) {
      return parts;
    }
    final template = parts.map((p) => p.line!.template).join(' ');
    if (_ids(_normal(template), filter.id).isEmpty) return parts;
    final source = numeric.singleOrNull ?? filter;
    final line = StatLine(
      raw: parts.map((p) => p.line!.raw).join('\n'),
      text: parts.map((p) => p.line!.text).join(' '),
      template: template,
      rolls: source.line!.rolls,
      unscalable: source.line!.unscalable,
    );
    return [
      Criterion(
          parts.map((p) => p.label).join(' '),
          filter.id,
          line: line,
          mod: filter.mod,
          group: filter.group,
          value: source.value,
          unique: filter.unique,
        )
        ..min = source.min
        ..max = source.max,
    ];
  }

  // The trade dictionary may only expose the positive form of a signed stat.
  String? _inverse(Criterion filter) {
    final key = _normal(filter.line!.template);
    if (_direct(key, filter.id).isNotEmpty) {
      return null;
    }
    final reduced = _reducedKey(key);
    if (reduced != key && _direct(reduced, filter.id).isNotEmpty) {
      return reduced;
    }
    final inverse = _increasedKey(key);
    if (inverse == key) return null;
    // A card can display "reduced" for a negative "increased" roll.
    // Learned wording must not change the direction of the query bounds.
    if (_direct(inverse, filter.id).isNotEmpty) return inverse;
    return _ids(key, filter.id).isNotEmpty ? null : inverse;
  }

  static bool _hasFracture(String template) {
    final known = pairedSources['fractured']!;
    if (known.contains(statKey(template))) return true;
    final key = _normal(template);
    return {
      key,
      _reducedKey(key),
      _increasedKey(key),
    }.any((alias) => known.contains(statKey(alias)));
  }

  // Some Trade labels describe a reduction as the positive roll.
  static String _reducedKey(String key) => key
      .replaceFirst('#% increased ', '#% reduced ')
      .replaceFirst('#% увеличение ', '#% уменьшение ')
      .replaceFirst(
        '#% повышение затрат маны умениями',
        '#% снижение затрат маны умениями',
      );

  static String _increasedKey(String key) => key
      .replaceFirst('#% reduced ', '#% increased ')
      .replaceFirst('#% уменьшение ', '#% увеличение ')
      .replaceFirst(
        '#% снижение требований к характеристикам',
        '#% увеличение требований к характеристикам',
      )
      .replaceFirst(
        '#% ослабление влияния замедления от отрицательных эффектов на вас',
        '#% усиление влияния замедления от отрицательных эффектов на вас',
      )
      .replaceFirst('#% less ', '#% more ')
      .replaceFirst('на #% меньше ', 'на #% больше ')
      .replaceFirst('minions revive #% slower', 'minions revive #% faster')
      .replaceFirst(
        'приспешники воскрешаются на #% медленнее',
        'приспешники воскрешаются на #% быстрее',
      )
      .replaceFirst(
        'lose #% of your maximum mana when you block',
        'recover #% of your maximum mana when you block',
      )
      .replaceFirst(
        '#% slower start of energy shield recharge',
        '#% faster start of energy shield recharge',
      )
      .replaceFirst(
        '#% замедление начала перезарядки энергетического щита',
        '#% ускорение начала перезарядки энергетического щита',
      )
      .replaceFirst(
        'require # fewer enemies to be surrounded',
        'require # additional enemies to be surrounded',
      )
      .replaceFirst(
        'для окружения требуется на # врагов меньше',
        'для окружения требуется на # врагов больше',
      )
      .replaceFirst(
        'lose #% of maximum life on kill',
        'recover #% of maximum life on kill',
      )
      .replaceFirst(
        'lose #% of maximum mana on kill',
        'recover #% of maximum mana on kill',
      )
      .replaceFirst(
        'delirium fog in map dissipates #% slower',
        'delirium fog in map dissipates #% faster',
      )
      .replaceFirst(
        'туман делириума на карте рассеивается на #% медленнее',
        'туман делириума на карте рассеивается на #% быстрее',
      );

  Json bounds(Criterion filter) {
    final r = filter.range;
    if (_inverse(filter) == null) return r;
    return {
      if (r['min'] != null) 'max': -r['min'],
      if (r['max'] != null) 'min': -r['max'],
    };
  }

  String resolve(Criterion filter, {PoeItem? item}) {
    final key = _inverse(filter) ?? _normal(filter.line!.template);
    var options = _ids(key, filter.id).toList();
    // Both local slot stats are labelled "Has # Charm Slot" on EN Trade.
    // The clipboard retains the plus sign on additional slots.
    if (filter.id == 'explicit' && filter.unique && item?.english == true) {
      if (key == 'has # charm slot' &&
          options.length == 2 &&
          options.contains('explicit.stat_2582079000') &&
          options.contains('explicit.stat_1416292992')) {
        return keyOf(filter.label).startsWith('has +')
            ? 'explicit.stat_2582079000'
            : 'explicit.stat_1416292992';
      }
      if ((key == '# charm slots' || key == '# charm slot') &&
          options.isEmpty) {
        options = _direct('# charm slot (global)', filter.id).toList();
      }
    }
    // The broad key replaces both rolls and constants. Keep the divisor in
    // e.g. "per 10 Dexterity" distinct from "per 20 Dexterity".
    final literal = compactStat(filter.line!.template).replaceAll('+#', '#');
    if (options.length > 1 && options.any(_literalLabels.containsKey)) {
      final exact = options
          .where((id) => _literalLabels[id] == literal)
          .toList();
      if (exact.isNotEmpty) options = exact;
    }
    if (options.isEmpty &&
        item != null &&
        (key == '#% increased duration' ||
            key == '#% увеличение длительности')) {
      final suffix = switch (itemSection(item.itemClass)) {
        'Life_Flasks' || 'Mana_Flasks' => item.english ? 'flask' : 'флакон',
        'Charms' => item.english ? 'charm' : 'оберег',
        _ => null,
      };
      if (suffix != null) {
        options = _direct('$key ($suffix)', filter.id).toList();
      }
    }
    // Some area modifiers use different wording in the explicit group.
    // Match the shared stat ID, keeping local and global effects distinct.
    if (filter.id == 'explicit' &&
        !filter.offerFracture &&
        filter.sourceChoices.isNotEmpty) {
      final paired = {
        for (final source in filter.sourceChoices)
          for (final id in _direct(key, source.name))
            'explicit${id.substring(source.name.length)}',
      }.intersection(_active);
      if (paired.isNotEmpty) options = paired.toList();
    }
    // EN reuses the map XP label for the equipment modifier. The map
    // variant also has a separate "in Map" entry under the same ID.
    const equipmentXp = 'explicit.stat_3666934677';
    const mapXp = 'explicit.stat_57434274';
    if (item != null &&
        item.rarity == Rarity.unique &&
        key == '#% increased experience gain' &&
        options.length == 2 &&
        options.contains(equipmentXp) &&
        options.contains(mapXp) &&
        _direct(
          '#% increased experience gain in map',
          'explicit',
        ).contains(mapXp)) {
      return item.isTablet ? mapXp : equipmentXp;
    }
    // RU Trade currently labels *both* damage rolls as maximum Life.
    // The corresponding cost/crit rolls still distinguish Life from Mana.
    const lifeDamage = 'explicit.stat_1027889455';
    const manaDamage = 'explicit.stat_3843734793';
    if (options.length == 2 &&
        options.contains(lifeDamage) &&
        options.contains(manaDamage)) {
      final companions = {
        for (final line in filter.mod?.lines ?? const <StatLine>[])
          ..._direct(_normal(line.template), 'explicit'),
      };
      final life =
          companions.contains('explicit.stat_170426423') ||
          companions.contains('explicit.stat_1920747151');
      final mana =
          companions.contains('explicit.stat_1367999357') ||
          companions.contains('explicit.stat_772107001');
      if (life != mana) return life ? lifeDamage : manaDamage;
      if (!life &&
          item?.rarity == Rarity.unique &&
          keyOf(item!.title) == 'сфера мертвых') {
        return lifeDamage;
      }
    }
    if (item != null && options.length > 1) {
      // RU uses the same label for weapon leech and global attack leech.
      // Compare just the hash so the selected source stays intact.
      final category = tradeCategory(item);
      if (category != null && options.length == 2) {
        for (final (local, global) in const [
          ('stat_55876295', 'stat_2557965901'),
          ('stat_669069897', 'stat_707457662'),
        ]) {
          if (options.contains('${filter.id}.$local') &&
              options.contains('${filter.id}.$global')) {
            return category.startsWith('weapon.')
                ? '${filter.id}.$local'
                : '${filter.id}.$global';
          }
        }
      }
      // Keystone jewels use a parameterised ID. Fixed keystones on other
      // equipment (e.g. Giant's Blood on gloves) have a standalone ID.
      if (options.any((id) => id.startsWith(_jewelKeystone))) {
        final section = itemSection(item.itemClass);
        if (section != null) {
          final typed = options.where(
            (id) => id.startsWith(_jewelKeystone) == (section == 'Jewels'),
          );
          if (typed.length == 1) return typed.single;
        }
      }
      final local = options.where((id) {
        final hash = id.split('.').last;
        if (hash == 'stat_2481353198') {
          return const {
            'Shields',
            'Targes',
            'Tower_Shields',
            'Crest_Shields',
            'Bucklers',
          }.contains(itemSection(item.itemClass));
        }
        final field = _localFields[hash];
        return field != null && item.value(field) != null;
      }).toList();
      if (local.length == 1) return local.single;
      if (local.isEmpty) {
        options = options
            .where(
              (id) =>
                  !_local.contains(id) &&
                  !_localFields.containsKey(id.split('.').last),
            )
            .toList();
      }
    }
    if (options.isEmpty) throw UnknownStat(filter);
    if (options.length > 1 &&
        options.every((id) => id.startsWith('${filter.id}.stat_2954116742|'))) {
      final selected = filter.passiveChoice?.key;
      if (selected != null && options.contains(selected)) return selected;
      throw AmbiguousPassive(filter, options);
    }
    if (options.length != 1) {
      throw MarketError(
        'У «${filter.label}» несколько вариантов в Trade. Уточнить не удалось.',
        null,
        'Ambiguous Trade filter “${filter.label}”.',
      );
    }
    return options.single;
  }
}

Json buildQuery(
  PoeItem item,
  String base,
  List<Criterion> filters,
  StatIndex? index, {
  Corruption? corruption,
  Identification identification = Identification.any,
  bool exactBase = false,
  String? uniqueName,
}) {
  final groups = <String, Json>{};
  final stats = <String, List<Json>>{};
  final equivalents = <String, List<String>>{};
  final category = exactBase || item.rarity == Rarity.unique
      ? null
      : tradeCategory(item);
  void add(String group, String id, Json value) {
    final target = groups.putIfAbsent(group, () => {});
    if (target.containsKey(id)) {
      throw const MarketError(
        'Выбраны два одинаковых фильтра',
        null,
        'Duplicate filters selected',
      );
    }
    target[id] = value;
  }

  final equipment =
      !item.isWombgift &&
      const {
        Rarity.rare,
        Rarity.unique,
        Rarity.magic,
        Rarity.normal,
      }.contains(item.rarity);
  if (equipment) {
    add('type_filters', 'rarity', {'option': item.rarity.name});
    if (identification != Identification.any) {
      add('misc_filters', 'identified', {
        'option': (identification == Identification.identified).toString(),
      });
    }
  }
  if (item.isGem || equipment) {
    final status = corruption ?? Corruption.of(item);
    if (status != Corruption.any) {
      add('misc_filters', 'corrupted', {
        'option': (status == Corruption.corrupted).toString(),
      });
    }
  }
  if (category != null) add('type_filters', 'category', {'option': category});
  for (final f
      in filters
          .where((f) => f.enabled && f.visibleFor(identification))
          .expand((f) => index?._partsFor(f) ?? f.parts)) {
    final values = f.line == null ? f.range : index!.bounds(f);
    if (f.pseudo) {
      (stats[f.id] ??= []).add(values);
    } else if (f.line == null) {
      if (values.isEmpty) {
        throw MarketError(
          'Задай диапазон для «${f.label}»',
          null,
          'Enter a range for ${f.label}',
        );
      }
      add(
        f.group,
        f.id == 'rune_sockets' ? 'total_augment_sockets' : f.id,
        values,
      );
    } else {
      final tabletIds = item.isTablet ? index!._tabletIds(f) : null;
      final options = tabletIds ?? index!._equivalent(f);
      final id = options.isEmpty
          ? index!.resolve(f, item: item)
          : options.first;
      if (options.length > 1) equivalents[id] = options;
      (stats[id] ??= []).add(values);
    }
  }
  final name = uniqueName ?? (item.needsUniqueChoice ? null : item.title);
  if (item.rarity == Rarity.unique && (name == null || name.trim().isEmpty)) {
    throw const MarketError(
      'Выбери уникальный предмет',
      null,
      'Choose a unique item',
    );
  }
  return {
    'query': {
      'status': {'option': 'securable'},
      if (category == null) 'type': base,
      if (item.rarity == Rarity.unique && name != null) 'name': name,
      'stats': [
        {
          'type': 'and',
          'filters': [
            for (final e in stats.entries)
              if (!equivalents.containsKey(e.key))
                _combinedStat(e.key, e.value),
          ],
        },
        for (final e in equivalents.entries)
          {
            'type': 'count',
            'value': {'min': 1},
            'filters': [
              for (final id in e.value) _combinedStat(id, stats[e.key]!),
            ],
          },
      ],
      'filters': {
        for (final e in groups.entries) e.key: {'filters': e.value},
      },
    },
    'sort': {'price': 'asc'},
  };
}

// Each full Mageblood set fills four slots, but duplicate types can trade
// places. Enumerate only those disjoint distributions, never the entire
// legacy catalogue. Partial selections don't constrain the other slots.
List<List<Criterion>> legacySearches(List<Criterion> selected) {
  final legacies = selected.where((f) => f.legacy).toList();
  if (legacies.isEmpty ||
      legacies.length == 4 ||
      legacies.fold<int>(0, (n, f) => n + f.copies) != 4) {
    return [selected];
  }
  final counts = switch (legacies.length) {
    1 => const [
      [4],
    ],
    2 => const [
      [3, 1],
      [2, 2],
      [1, 3],
    ],
    _ => const [
      [2, 1, 1],
      [1, 2, 1],
      [1, 1, 2],
    ],
  };
  return [
    for (final distribution in counts)
      [
        for (final f in selected)
          if (!f.legacy)
            f
          else
            f.selectedCopy()
              ..min = switch (distribution[legacies.indexOf(f)]) {
                1 => '',
                final n => '$n',
              },
      ],
  ];
}

// Trade indexes the sum of equal stat IDs. An open end on a component
// leaves the corresponding end of the sum open.
Json _combinedStat(String id, List<Json> components) {
  final bounds = <String, num>{};
  for (final side in ['min', 'max']) {
    if (components.every((c) => c.containsKey(side))) {
      bounds[side] = components.fold<num>(
        0,
        (sum, c) => sum + (c[side] as num),
      );
    }
  }
  return {'id': id, if (bounds.isNotEmpty) 'value': bounds};
}
