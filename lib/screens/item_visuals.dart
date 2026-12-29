import 'ui.dart';
import 'dart:io';

import 'package:exile_check/parser/item.dart';
import 'package:flutter/material.dart';

const _red = Color(0xffff817b);
const _gold = Color(0xffe7c487);
const _blue = Color(0xff9cb6ff);
const _green = Color(0xff7ddbc1);
const _muted = Color(0xffadb6c5);

typedef _Mark = (String, IconData, Color);

const _flags = {
  ItemFlag.corrupted: ('Осквернено', Icons.bloodtype_outlined, _red),
  ItemFlag.unusable: ('Недоступно персонажу', Icons.block, Color(0xffffb678)),
  ItemFlag.unidentified: ('Неопознано', Icons.help_outline, _muted),
  ItemFlag.mirrored: ('Отражено', Icons.flip, _blue),
  ItemFlag.split: ('Разделено', Icons.call_split, _green),
};

const _sources = {
  ModSource.implicit: ('Собств.', Icons.layers_outlined, _gold),
  ModSource.sanctum: ('Святилище', Icons.temple_buddhist_outlined, _blue),
  ModSource.rune: ('Руна', Icons.diamond_outlined, _green),
  ModSource.enchant: ('Зачарование', Icons.auto_awesome, Color(0xffa5ddff)),
  ModSource.crafted: ('Крафт', Icons.handyman_outlined, _blue),
  ModSource.fractured: ('Расколотое', Icons.broken_image_outlined, _gold),
  ModSource.desecrated: (
    'Очернённое',
    Icons.dark_mode_outlined,
    Color(0xffd0a6ff),
  ),
  ModSource.mutated: (
    'Мутация',
    Icons.change_circle_outlined,
    Color(0xffbadf89),
  ),
  ModSource.corrupted: ('Осквернено', Icons.bloodtype_outlined, _red),
  ModSource.augmented: ('Усилено', Icons.arrow_upward, _blue),
};

const _kindLabels = {
  AffixKind.prefix: 'Префикс',
  AffixKind.suffix: 'Суффикс',
  AffixKind.implicit: 'Собственное',
  AffixKind.unique: 'Уникальное',
};

(String, IconData, Color) sourceMark(BuildContext context, ModSource source) {
  final (raw, icon, color) = _sources[source]!;
  return (_markLabel(context, raw), icon, color);
}

String _markLabel(BuildContext context, String raw) => context.en
    ? const {
            'Собств.': 'Implicit',
            'Святилище': 'Sanctum',
            'Руна': 'Rune',
            'Очернённое': 'Desecrated',
            'Осквернено': 'Corrupted',
            'Мутация': 'Mutated',
            'Усилено': 'Augmented',
            'Зачарование': 'Enchant',
            'Крафт': 'Crafted',
            'Расколотое': 'Fractured',
            'Недоступно персонажу': 'Unusable',
            'Неопознано': 'Unidentified',
            'Отражено': 'Mirrored',
            'Разделено': 'Split',
          }[raw] ??
          raw
    : raw;

class _Badge extends StatelessWidget {
  const _Badge(this.mark);
  final _Mark mark;

  @override
  Widget build(BuildContext context) {
    final (raw, icon, color) = mark;
    final label = _markLabel(context, raw);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: color.withValues(alpha: .10),
        border: Border.all(color: color.withValues(alpha: .35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ItemHeading extends StatelessWidget {
  const ItemHeading(this.item, this.artwork, {super.key});
  final PoeItem item;
  final Future<Uri?>? artwork;

  @override
  Widget build(BuildContext context) {
    final title = item.needsUniqueChoice
        ? item.baseType ?? item.title
        : item.title;
    final color = switch (item.rarity) {
      Rarity.unique => const Color(0xffed9759),
      Rarity.rare => const Color(0xfff3dd8d),
      Rarity.magic => _blue,
      Rarity.gem => const Color(0xff79deca),
      _ => Colors.white,
    };
    final currency = context.ui?.assets.forItem(item);
    final subtitle = [
      if (item.baseType != null && item.baseType != title)
        item.baseType!
      else
        item.itemClass,
      if (item.itemLevel != null) 'ilvl ${item.itemLevel}',
    ].join('   ·   ');
    final fallback = Icon(
      Icons.inventory_2_outlined,
      size: 32,
      color: color.withValues(alpha: .55),
    );
    return Row(
      children: [
        Container(
          width: 60,
          height: 62,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: .82,
              colors: [color.withValues(alpha: .15), const Color(0xff0d0f12)],
            ),
            border: Border.all(color: color.withValues(alpha: .44)),
            borderRadius: BorderRadius.circular(2),
          ),
          child: currency != null
              ? Image.asset(
                  currency.asset,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => fallback,
                )
              : FutureBuilder<Uri?>(
                  key: ObjectKey(item),
                  future: artwork,
                  builder: (_, snapshot) {
                    final url = snapshot.data;
                    if (url == null) return fallback;
                    return Image(
                      image: url.isScheme('file')
                          ? FileImage(File.fromUri(url))
                          : NetworkImage(url.toString()),
                      fit: BoxFit.contain,
                      semanticLabel: title,
                      frameBuilder: (_, child, frame, sync) =>
                          frame == null ? fallback : child,
                      errorBuilder: (_, _, _) => fallback,
                    );
                  },
                ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Tooltip(
            message: '$title\n$subtitle',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 15),
                ),
                if (item.flags.any(
                  (f) => f != ItemFlag.corrupted && f != ItemFlag.unidentified,
                )) ...[
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final flag in item.flags)
                        if (flag != ItemFlag.corrupted &&
                            flag != ItemFlag.unidentified)
                          _Badge(_flags[flag]!),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ModifierHeading extends StatelessWidget {
  const ModifierHeading(this.mod, {super.key, this.hiddenSources = const []});
  final Iterable<ModSource> hiddenSources;
  final Modifier mod;

  @override
  Widget build(BuildContext context) {
    final kind = context.en ? mod.kind.name : _kindLabels[mod.kind];
    final label = switch (mod.kind) {
      AffixKind.implicit when hiddenSources.contains(ModSource.implicit) => '',
      AffixKind.implicit => context.tr('Собств.', 'Implicit'),
      _ => mod.tier == null ? '' : 'T${mod.tier}',
    };
    return Wrap(
      spacing: 3,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final source in mod.sources)
          if (!hiddenSources.contains(source)) _Badge(_sources[source]!),
        if (label.isNotEmpty)
          Tooltip(
            message: [?kind, ?mod.name, ...mod.tags].join(' · '),
            child: Text(
              label,
              style: TextStyle(
                color: mod.kind == AffixKind.suffix ? _green : _gold,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}

class PropertyValue extends StatelessWidget {
  const PropertyValue(this.property, {super.key});
  final ItemProperty property;

  static const _colors = {
    'fire': Color(0xffff906e),
    'cold': Color(0xff8ad8ff),
    'lightning': Color(0xffffdb71),
    'chaos': Color(0xffd1a0ff),
    'physical': Color(0xffe0e2e8),
    'augmented': _blue,
    'corrupted': _red,
  };
  static const _labels = {
    'fire': 'Огонь',
    'cold': 'Холод',
    'lightning': 'Молния',
    'chaos': 'Хаос',
    'physical': 'Физический урон',
    'augmented': 'Усилено',
    'corrupted': 'Осквернено',
  };
  static final _tags = RegExp(
    r'\s*\((fire|cold|lightning|chaos|physical|augmented|corrupted)\)',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    if (!_tags.hasMatch(property.text)) return _part(context, property.text);
    final parts = property.text.split(RegExp(r',\s+'));
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 3,
      children: [
        for (final part in parts) _part(context, part),
      ],
    );
  }

  Widget _part(BuildContext context, String part) {
    final tags = _tags
        .allMatches(part)
        .map((m) => m[1]!.toLowerCase())
        .toList();
    final color = tags.isEmpty
        ? (property.field == Field.skill ? _green : Colors.white)
        : _colors[tags.first];
    final text = Text(
      part.replaceAll(_tags, ''),
      textAlign: TextAlign.right,
      style: TextStyle(
        color: color,
        fontSize: 16,
        fontWeight: tags.isEmpty ? FontWeight.normal : FontWeight.w600,
      ),
    );
    if (tags.isEmpty) return text;
    return Tooltip(
      message: tags.map((tag) => context.en ? tag : _labels[tag]).join(' · '),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: text),
          if (tags.contains('augmented') || tags.contains('corrupted'))
            const SizedBox(width: 4),
          if (tags.contains('augmented'))
            Icon(
              Icons.arrow_upward,
              color: _blue,
              size: 14,
              semanticLabel: context.tr('Усилено', 'Augmented'),
            ),
          if (tags.contains('corrupted'))
            Icon(
              Icons.bloodtype_outlined,
              color: _red,
              size: 15,
              semanticLabel: context.tr('Осквернено', 'Corrupted'),
            ),
        ],
      ),
    );
  }
}
