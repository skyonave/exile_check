import '../parser/item.dart';
import 'dart:math' as math;

class RollScale {
  const RollScale(
    this.low,
    this.high,
    this.current,
    this.step, {
    required this.exact,
  });
  final double low, high, current, step;
  final bool exact;

  static RollScale? forValue(
    num? value, {
    required bool unique,
    StatLine? line,
    String? field,
  }) {
    if (value == null || line?.unscalable == true) return null;
    final current = value.toDouble();
    if (field == 'ilvl') return RollScale(1, 100, current, 1, exact: false);
    if (unique && line != null) {
      final rolls = line.rolls;
      if (rolls.isEmpty || rolls.any((r) => r.min == null || r.max == null)) {
        return null;
      }
      double average(bool lower) =>
          rolls.fold<double>(
            0,
            (n, r) =>
                n +
                (lower ? math.min(r.min!, r.max!) : math.max(r.min!, r.max!)),
          ) /
          rolls.length;
      final a = average(true), b = average(false);
      if (a == b) return null;
      final decimal = rolls.any(
        (r) => r.min is double || r.max is double || r.value is double,
      );
      return RollScale(
        a,
        b,
        current,
        (decimal ? 0.01 : 1.0) / rolls.length,
        exact: true,
      );
    }
    // A unique's displayed defence / DPS has no published roll in the clipboard.
    if (unique || current == 0) return null;
    final d = current.abs() / 4;
    final step =
        const {'crit', 'dps', 'pdps', 'edps', 'aps'}.contains(field) ||
            value % 1 != 0
        ? 0.01
        : 1.0;
    final discrete =
        field?.startsWith('map_') == true ||
        const {
          'rune_sockets',
          'quality',
          'ilvl',
          'skill',
        }.contains(field);
    final a = discrete ? (current - d).ceilToDouble() : current - d;
    final b = discrete ? (current + d).floorToDouble() : current + d;
    return a < b ? RollScale(a, b, current, step, exact: false) : null;
  }

  double position(num value) => ((value - low) / (high - low)).clamp(0.0, 1.0);
  double at(double t) {
    if (t <= 0) return low;
    if (t >= 1) return high;
    final raw = low + t * (high - low);
    return ((raw / step).round() * step).clamp(low, high);
  }

  String percent(num value) {
    if (exact) return '${(position(value) * 100).round()}%';
    final delta = ((value - current) / current.abs() * 100).round();
    return '${delta > 0 ? "+" : ""}$delta%';
  }
}
