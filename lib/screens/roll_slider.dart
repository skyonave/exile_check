import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../market/filters.dart';
import '../market/ninja.dart';
import 'ui.dart';

/// Two independent search bounds. The white mark always stays on the item roll.
class RollSlider extends StatefulWidget {
  const RollSlider(
    this.part,
    this.active,
    this.onChange, {
    super.key,
    this.linked = const [],
    this.accent = const Color(0xffe6c17e),
  });
  final Color accent;
  final Criterion part;
  final List<Criterion> linked;
  final bool active;
  final VoidCallback onChange;
  @override
  State<RollSlider> createState() => _RollSliderState();
}

class _RollSliderState extends State<RollSlider> {
  bool? lower;
  num? read(String text) => num.tryParse(text.replaceAll(',', '.'));
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final part = widget.part;
      final scale = part.scale!;
      final min = read(part.min) ?? scale.low;
      final max = read(part.max) ?? scale.high;
      final start = scale.position(min), end = scale.position(max);
      final current = scale.position(scale.current);
      const muted = Color(0xff8194af);
      final tint = widget.active ? widget.accent : muted;
      final labels = box.maxHeight >= 10 && box.maxWidth >= 120;
      final margin = labels ? 36.0 : 5.0;
      final span = math.max(1.0, box.maxWidth - 2 * margin);
      double left(double fraction) => margin + span * fraction;

      void update(double x) {
        final t = (x - margin) / span;
        final isMin = lower!;
        var changed = false;
        for (final target in [part, ...widget.linked]) {
          final value = target.scale!.at(t);
          final bound = read(isMin ? target.max : target.min);
          final next = bound == null
              ? value
              : isMin
              ? math.min(value, bound)
              : math.max(value, bound);
          final text = amount(next);
          if (text == (isMin ? target.min : target.max)) continue;
          if (isMin) {
            target.min = text;
          } else {
            target.max = text;
          }
          target.sliderRevision++;
          changed = true;
        }
        if (changed) widget.onChange();
      }

      void begin(double x) {
        final t = (x - margin) / span;
        lower = start == end
            ? t <= start
            : (t - start).abs() <= (t - end).abs();
        update(x);
      }

      String edge(bool first) {
        final v = first ? scale.low : scale.high;
        if (part.id == 'ilvl') return context.fmt(first ? min : max);
        if (scale.exact) return context.fmt(v);
        if (first && min != scale.current && part.min.isNotEmpty) {
          return scale.percent(min);
        }
        if (!first && part.max.isNotEmpty) return scale.percent(max);
        return scale.percent(v);
      }

      final hint = [
        if (widget.linked.isNotEmpty)
          context.tr('Общий диапазон свойства', 'Shared modifier range'),
        '${context.fmt(scale.low)} … ${context.fmt(scale.high)}',
        '${context.tr("Ролл", "Roll")} ${context.fmt(scale.current)} (${scale.percent(scale.current)})',
        '${context.tr("Поиск", "Search")} ${part.min.isEmpty ? "−∞" : context.fmt(min)} … ${part.max.isEmpty ? "∞" : context.fmt(max)}',
        context.tr('Двойной клик — сброс', 'Double click to reset'),
      ].join('   ·   ');
      return Tooltip(
        message: hint,
        waitDuration: const Duration(milliseconds: 260),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (event) => begin(event.localPosition.dx),
            onHorizontalDragStart: (event) => begin(event.localPosition.dx),
            onHorizontalDragUpdate: (event) => update(event.localPosition.dx),
            onDoubleTap: () {
              for (final target in [part, ...widget.linked]) {
                target.min = amount(target.scale!.current);
                target.max = '';
                target.sliderRevision++;
              }
              widget.onChange();
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: margin,
                  right: margin,
                  height: 5,
                  child: ColoredBox(color: const Color(0xff414853)),
                ),
                Positioned(
                  left: left(start),
                  width: math.max(0.0, span * (end - start)),
                  height: 5,
                  child: ColoredBox(color: tint),
                ),
                for (final t in [start, end])
                  Positioned(
                    left: left(t) - 4,
                    width: 8,
                    height: math.min(17, box.maxHeight),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
                  ),
                Positioned(
                  left: left(current) - 1,
                  width: 2,
                  height: math.min(19, box.maxHeight),
                  child: const ColoredBox(color: Color(0xfffff8e6)),
                ),
                if (labels)
                  for (final first in [true, false])
                    Positioned(
                      left: first ? 0 : null,
                      right: first ? null : 0,
                      width: 32,
                      child: Text(
                        edge(first),
                        textAlign: first ? TextAlign.start : TextAlign.end,
                        style: TextStyle(height: 1, fontSize: 13, color: tint),
                      ),
                    ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
