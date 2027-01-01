import 'ui.dart';
import 'roll_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../market/filters.dart';
import '../market/quality.dart';
import '../parser/item.dart';
import 'item_visuals.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xff979eae);

Color _tint(FilterSection section) => switch (section) {
  FilterSection.base => const Color(0xff9ec4ff),
  FilterSection.other => const Color(0xff82ddc6),
  FilterSection.pseudo => const Color(0xff78ddee),
  FilterSection.affixes => _gold,
  FilterSection.desecrated => const Color(0xffcfafff),
  FilterSection.emptyAffixes => const Color(0xff82ddc6),
};

class _AtQuality extends StatelessWidget {
  const _AtQuality(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.tr(
      'Оценка при 20% качества. Границы поиска не меняются.',
      'Estimated at 20% quality. Search bounds are unchanged.',
    ),
    child: Text(
      context.tr('(≈$value при 20%)', '(≈$value at 20%)'),
      style: const TextStyle(
        fontSize: 14,
        color: Color(0xff83d4bb),
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}

class FilterRow extends StatefulWidget {
  const FilterRow(this.filter, this.changed, this.height, {super.key});
  final Criterion filter;
  final VoidCallback changed;
  final double height;

  @override
  State<FilterRow> createState() => _FilterRowState();
}

class _FilterRowState extends State<FilterRow> {
  bool hovered = false;
  Criterion get filter => widget.filter;
  double get height => widget.height;
  VoidCallback get changed => widget.changed;
  Color get tint => _tint(filter.section);
  bool get base => filter.section == FilterSection.base;
  Widget _label(BuildContext context, Criterion part) {
    final text = switch (part.id) {
      _ when part.passiveChoice != null =>
        '${part.label} · ${part.passiveChoice!.value}',
      _ when part.legacyEffect => context.tr(
        '${part.value}% эффекта за дубликат',
        '${part.value}% effect per duplicate',
      ),
      _ when part.copies > 1 => '${part.label} ×${part.copies}',
      'dps' when context.en => 'Total DPS',
      'edps' when context.en => 'Elemental DPS',
      'pdps' when context.en => 'Physical DPS',
      'gem_level' => context.tr('Уровень камня', 'Gem level'),
      _ => part.label,
    };
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        height: 1.1,
        fontSize: 16,
        color: hovered ? Colors.white : const Color(0xffced6e2),
      ),
    );
    if (!base) {
      return LayoutBuilder(
        builder: (context, box) {
          final measure = TextPainter(
            text: TextSpan(
              text: text,
              style: DefaultTextStyle.of(context).style.merge(label.style),
            ),
            maxLines: 1,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: box.maxWidth);
          final clipped = measure.didExceedMaxLines;
          measure.dispose();
          if (!clipped) return label;
          // Wrapped descriptions often put the only roll at the very end.
          final roll = part.value;
          final keepRoll =
              roll != null &&
              part.line?.rolls.length == 1 &&
              part.line!.raw.contains('\n');
          return Tooltip(
            message: text,
            waitDuration: const Duration(milliseconds: 450),
            child: keepRoll
                ? Row(
                    children: [
                      Expanded(child: label),
                      Text(
                        '  ${context.fmt(roll)}${part.label.contains('%') ? '%' : ''}',
                        style: TextStyle(
                          color: tint,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  )
                : label,
          );
        },
      );
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label,
          const SizedBox(width: 8),
          if (part.property != null && part.property!.field != Field.sockets)
            PropertyValue(part.property!)
          else
            Text(
              part.id == 'quality'
                  ? '${context.fmt(part.value!)}%'
                  : context.fmt(part.value!),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          if (part.at20 case final value?) ...[
            const SizedBox(width: 7),
            _AtQuality(context.fmt(value)),
          ],
        ],
      ),
    );
  }

  void toggle() {
    filter.enabled = !filter.enabled;
    changed();
  }

  @override
  Widget build(BuildContext context) {
    if (filter.informational) {
      return Tooltip(
        message: context.tr(
          'Умение без уровня отсутствует в фильтрах Trade',
          'Trade only filters skills with levels',
        ),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              const SizedBox(
                width: 40,
                child: Icon(Icons.info_outline, color: _muted, size: 17),
              ),
              Expanded(child: _label(context, filter)),
            ],
          ),
        ),
      );
    }
    final active = filter.enabled;
    final mod = filter.mod;
    final rolled = filter.parts.where((p) => p.scale != null).toList();
    final slider = rolled.firstOrNull;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: toggle,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: hovered ? const Color(0xff1a1e25) : null,
            border: const Border(
              bottom: BorderSide(color: Color(0xff343942)),
            ),
          ),

          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: height,
                child: Transform.scale(
                  scale: 1.05,
                  child: Checkbox(
                    visualDensity: VisualDensity.compact,
                    activeColor: tint,
                    splashRadius: 0,
                    overlayColor: const WidgetStatePropertyAll(
                      Colors.transparent,
                    ),
                    mouseCursor: SystemMouseCursors.click,
                    checkColor: const Color(0xff141517),
                    shape: const RoundedRectangleBorder(),
                    side: BorderSide(
                      color: hovered ? tint : const Color(0xff8993a3),
                      width: hovered ? 2 : 1.55,
                    ),
                    value: active,
                    onChanged: (_) => toggle(),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, part) in filter.parts.indexed)
                      _HoverLine(
                        key: ObjectKey(part),
                        height:
                            i > 0 &&
                                i == filter.additional.length &&
                                slider != null
                            ? height.clamp(38.0, 46.0)
                            : height,
                        groupHover: hovered,
                        continuation: i > 0,
                        slider: slider == null || i != filter.additional.length
                            ? null
                            : RollSlider(
                                slider,
                                active,
                                () {
                                  filter.enabled = true;
                                  changed();
                                },
                                accent: tint,
                                linked: rolled.skip(1).toList(),
                              ),
                        bounds: part.value == null
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _bound(context, part, true),
                                  const SizedBox(width: 3),
                                  _bound(context, part, false),
                                ],
                              ),
                        active: active || part.id == 'ilvl',
                        label: Row(
                          children: [
                            if (i > 0)
                              const Icon(
                                Icons.subdirectory_arrow_right,
                                color: _muted,
                                size: 15,
                              ),
                            if (i == 0)
                              for (final source in filter.sourceChoices) ...[
                                _sourceToggle(context, source),
                                const SizedBox(width: 6),
                              ],
                            if (i == 0 &&
                                mod != null &&
                                (mod.tier != null ||
                                    mod.kind == AffixKind.implicit ||
                                    mod.sources.isNotEmpty))
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 123,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: ModifierHeading(
                                    mod,
                                    hiddenSources: filter.sourceChoices,
                                  ),
                                ),
                              ),
                            if (mod != null) const SizedBox(width: 5),
                            Expanded(
                              child: _label(context, part),
                            ),
                            if (part.scale case final scale? when scale.exact)
                              Text(
                                scale.percent(scale.current),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: _muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceToggle(BuildContext context, ModSource source) {
    final (label, icon, color) = sourceMark(context, source);
    final exact = filter.id == source.name;
    final compact = filter.offerFracture && !exact;
    return Semantics(
      toggled: exact,
      button: true,
      child: Tooltip(
        message: exact
            ? context.tr(
                'Нажми для поиска обычного свойства',
                'Click to search for the ordinary modifier',
              )
            : context.tr(
                'Нажми для поиска с меткой «$label»',
                'Click to require $label',
              ),
        child: InkWell(
          onTap: () {
            filter.setSource(source, !exact);
            changed();
          },
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: 5,
              vertical: compact ? 4 : 1,
            ),
            decoration: BoxDecoration(
              color: exact ? color : null,
              border: Border.all(color: color.withValues(alpha: .66)),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  exact ? Icons.lock : icon,
                  size: 14,
                  color: exact ? Colors.black : color,
                ),
                if (!compact) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: exact ? Colors.black : color,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bound(BuildContext context, Criterion part, bool lower) {
    final label = lower ? context.tr('Мин', 'Min') : context.tr('Макс', 'Max');
    final ranges = part.line?.rolls
        .where((r) => r.min != null)
        .map((r) => '${r.min}–${r.max}')
        .join(', ');
    return Tooltip(
      message: [
        lower
            ? context.tr('Минимум', 'Minimum')
            : context.tr('Максимум', 'Maximum'),
        if ((part.line?.rolls.length ?? 0) > 1)
          context.tr('Среднее двух значений', 'Average of both rolls'),
        if (ranges != null && ranges.isNotEmpty)
          context.tr('Ролл $ranges', 'Roll $ranges'),
      ].join(' · '),
      child: SizedBox(
        width: 61,
        height: 29,
        child: TextFormField(
          key: ValueKey((part, lower, context.en, part.sliderRevision)),
          textAlignVertical: TextAlignVertical.center,
          initialValue: (lower ? part.min : part.max).replaceAll(
            context.en ? ',' : '.',
            context.en ? '.' : ',',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            height: 1.15,
            color: filter.enabled ? tint : const Color(0xffc7cdd7),
          ),
          inputFormatters: [
            if (part.slotLimit != null) ...[
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(1),
            ] else if (const {
              'ilvl',
              'gem_level',
              'quality',
            }.contains(part.id)) ...[
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ] else
              FilteringTextInputFormatter.allow(RegExp(r'[-\d.,]')),
          ],
          decoration: InputDecoration(
            isDense: true,
            hintText: label.toLowerCase(),
            hintStyle: const TextStyle(color: Color(0xff777f8d)),
            filled: true,
            fillColor: const Color(0xff101216),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 1,
              vertical: 4,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide.none,
            ),
            focusedBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: _gold),
            ),
          ),
          onChanged: (text) {
            if (lower) {
              part.min = text;
            } else {
              part.max = text;
            }
            filter.enabled = true;
            changed();
          },
        ),
      ),
    );
  }
}

class _HoverLine extends StatefulWidget {
  const _HoverLine({
    super.key,
    required this.height,
    required this.label,
    required this.slider,
    required this.groupHover,
    required this.continuation,
    required this.bounds,
    required this.active,
  });
  final double height;
  final Widget label;
  final Widget? slider, bounds;
  final bool active, groupHover, continuation;
  @override
  State<_HoverLine> createState() => _HoverLineState();
}

class _HoverLineState extends State<_HoverLine> {
  bool focus = false, drag = false;
  @override
  Widget build(BuildContext context) {
    final show = widget.groupHover || focus || drag;
    final slider = widget.groupHover || drag ? widget.slider : null;
    final sliderHeight = (widget.height - 19).clamp(18.0, 25.0);
    return Container(
      height: slider == null ? widget.height : widget.height.clamp(38.0, 48.0),
      padding: const EdgeInsets.only(right: 9),
      child: Row(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned.fill(
                  bottom:
                      widget.continuation &&
                          widget.slider != null &&
                          widget.height >= 38
                      ? sliderHeight - 2
                      : slider == null
                      ? 0
                      : sliderHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: widget.label,
                  ),
                ),
                if (slider != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: sliderHeight,
                    child: Listener(
                      onPointerDown: (_) => setState(() => drag = true),
                      onPointerCancel: (_) => setState(() => drag = false),
                      onPointerUp: (_) => setState(() => drag = false),
                      child: slider,
                    ),
                  ),
              ],
            ),
          ),
          if (widget.bounds != null)
            Offstage(
              offstage: !show && !widget.active,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Focus(
                  onFocusChange: (v) {
                    if (mounted) setState(() => focus = v);
                  },
                  child: widget.bounds!,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ItemFilters extends StatelessWidget {
  const ItemFilters(
    this.filters,
    this.changed,
    this.available, {
    super.key,
    this.damage = const [],
    this.item,
  });
  final PoeItem? item;
  final Iterable<ItemProperty> damage;
  String? _physicalAt20() {
    final weapon = item;
    if (weapon == null) return null;
    final quality = QualityPreview(weapon);
    final physical = weapon.damage
        .where((d) => d.type == DamageType.physical)
        .singleOrNull;
    if (!quality.available || physical == null) return null;
    final projected = quality.at20(physical);
    return '${projected.min}–${projected.max}';
  }

  final List<Criterion> filters;
  final VoidCallback changed;
  final double available;

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final section in FilterSection.values)
        section: filters.where((f) => f.section == section).toList(),
    }..removeWhere((_, list) => list.isEmpty);
    final count = filters.fold<int>(0, (n, f) => n + f.parts.length);
    if (count == 0) return const SizedBox.shrink();
    // Reserve room for a hybrid's slider before hover, even in compact views.
    final budget = available - groups.length * 26 - 1;
    final reserved = budget >= count * 38
        ? 0
        : filters
              .where(
                (f) =>
                    f.additional.isNotEmpty &&
                    f.parts.any((p) => p.scale != null),
              )
              .length;
    final height = ((budget - reserved * 38) / (count - reserved)).clamp(
      30.0,
      46.0,
    );
    return SingleChildScrollView(
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in groups.entries) ...[
            _heading(context, entry.key, entry.value),
            for (final f in entry.value)
              FilterRow(f, changed, height, key: ObjectKey(f)),
          ],
        ],
      ),
    );
  }

  String? _affixCounts(BuildContext context) {
    // Count modifier groups on the item, including desecrated affixes.
    // Hybrid lines, pseudo stats and checkbox state do not change slot use.
    final mods = item?.modifiers;
    if (mods == null) return null;
    final prefixes = mods.where((m) => m.kind == AffixKind.prefix).length;
    final suffixes = mods.where((m) => m.kind == AffixKind.suffix).length;
    if (prefixes + suffixes == 0) return null;
    return context.tr(
      'Префиксы $prefixes  ·  Суффиксы $suffixes',
      'Prefixes $prefixes  ·  Suffixes $suffixes',
    );
  }

  Widget _heading(
    BuildContext context,
    FilterSection section,
    List<Criterion> group,
  ) {
    final label = switch (section) {
      FilterSection.base when group.any((f) => f.group == 'map_filters') =>
        context.tr('Параметры карты', 'Waystone stats'),
      FilterSection.base => context.tr('Базовые свойства', 'Base stats'),
      FilterSection.other => context.tr(
        'Умения и улучшения',
        'Skills and enhancements',
      ),
      FilterSection.pseudo => context.tr('Псевдосвойства', 'Pseudo stats'),
      FilterSection.affixes => context.tr('Свойства', 'Modifiers'),
      FilterSection.desecrated => context.tr('Очернения', 'Desecrations'),
      FilterSection.emptyAffixes => context.tr(
        'Свободные места',
        'Empty modifiers',
      ),
    };
    final variants = group.where((f) => f.legacy);
    final duplicates = variants.fold<int>(0, (n, f) => n + f.copies - 1);
    final effect = group.where((f) => f.legacyEffect).firstOrNull?.value;
    final color = _tint(section);
    final counts =
        section == FilterSection.affixes ||
            (section == FilterSection.desecrated &&
                !filters.any((f) => f.section == FilterSection.affixes))
        ? _affixCounts(context)
        : null;
    final selectable = group.where((f) => !f.informational);
    final all = selectable.every((f) => f.enabled);
    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .115),
        border: Border(left: BorderSide(width: 3, color: color)),
      ),
      padding: const EdgeInsets.only(left: 10, right: 10),
      child: Row(
        children: [
          Tooltip(
            message: all
                ? context.tr('Снять группу', 'Clear group')
                : context.tr('Выбрать группу', 'Select group'),
            child: InkWell(
              onTap: selectable.isEmpty
                  ? null
                  : () {
                      for (final f in selectable) {
                        f.enabled = !all;
                      }
                      changed();
                    },
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          if (duplicates > 0 && effect != null)
            Expanded(
              child: Tooltip(
                message: context.tr(
                  'Выбери все виды Наследий для поиска с тем же числом дубликатов. Копии могут распределяться по-разному.',
                  'Select all legacy types to match the duplicate count in any distribution.',
                ),
                child: Text(
                  context.tr(
                    'Дубликаты ×$duplicates  ·  +${context.fmt(effect * duplicates)}% к эффекту',
                    'Duplicates ×$duplicates  ·  +${context.fmt(effect * duplicates)}% effect',
                  ),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _gold, fontSize: 14),
                ),
              ),
            )
          else if (counts != null)
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  counts,
                  style: const TextStyle(
                    color: Color(0xffced6e2),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            )
          else if (section == FilterSection.base)
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    for (final p in damage) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Tooltip(
                          message: p.label,
                          child: PropertyValue(p),
                        ),
                      ),
                      if (p.field == Field.physical)
                        if (_physicalAt20() case final value?)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: _AtQuality(value),
                          ),
                    ],
                  ],
                ),
              ),
            )
          else
            const Spacer(),
          if (section ==
              filters
                  .map((f) => f.section)
                  .reduce((a, b) => a.index < b.index ? a : b))
            for (final t in [
              context.tr('Мин', 'Min'),
              context.tr('Макс', 'Max'),
            ])
              SizedBox(
                width: 62,
                child: Text(
                  t,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
              ),
        ],
      ),
    );
  }
}
