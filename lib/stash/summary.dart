import 'dart:convert';
import 'dart:io';
import '../market/ninja.dart';
import 'reader.dart';

class StashSnapshot {
  const StashSnapshot(this.time, this.read);
  final DateTime time;
  final StashRead read;

  // A correction edits one aggregate. Resolving a slot adds only its own stack.
  StashSnapshot correct(String id, int quantity, {Unresolved? slot}) {
    final counts = {...read.counts};
    final pending = [...read.pending];
    final positions = {...read.positions};
    final stackSizes = {...read.stackSizes};
    if (slot != null) {
      // The editor can resolve a stack from the catalogue outside the shortlist.
      if (id.isEmpty || quantity < 1 || !pending.remove(slot)) return this;
      positions[id] = [...?positions[id], slot.area];
      stackSizes[slot.slot] = quantity;
      quantity += counts[id] ?? 0;
    } else {
      // Editing the total loses the original split between stacks.
      for (final area in positions[id] ?? const <StashSlot>[]) {
        stackSizes.remove(area.slot);
      }
    }
    if (quantity > 0) {
      counts[id] = quantity;
    } else {
      counts.remove(id);
      positions.remove(id);
    }
    return StashSnapshot(time, (
      counts: counts,
      pending: pending,
      positions: positions,
      stackSizes: stackSizes,
    ));
  }

  Map<String, dynamic> toJson() => {
    'time': time.toUtc().toIso8601String(),
    'counts': read.counts,
    'pending': [
      for (final p in read.pending)
        {
          'slot': p.slot,
          'count': p.count,
          'candidates': p.candidates,
          'width': p.width,
          'height': p.height,
        },
    ],
  };

  static StashSnapshot? load(
    File file, {
    StashTab tab = StashTab.currency,
    String Function(String)? canonical,
  }) {
    try {
      if (!file.existsSync()) return null;
      final data = jsonDecode(file.readAsStringSync());
      final counts = Map<String, int>.from(data['counts']);
      if (counts.values.any((n) => n <= 0)) return null;
      final pending = <Unresolved>[
        for (final row in data['pending'])
          (
            slot: row['slot'] as int,
            width: row['width'] as int? ?? 1,
            height: row['height'] as int? ?? 1,
            count: row['count'] as int?,
            candidates: List<String>.from(row['candidates']),
          ),
      ];
      if (pending.any(
        (p) =>
            p.slot < 0 ||
            p.slot >= tab.capacity ||
            p.width < 1 ||
            p.width > 4 ||
            p.height < 1 ||
            p.height > 4 ||
            (tab.grid &&
                (p.slot % tab.cells + p.width > tab.cells ||
                    p.slot ~/ tab.cells + p.height > tab.rows)),
      )) {
        return null;
      }
      // Older scans can reference multiple sections for the same unique.
      if (tab.grid && canonical != null) {
        for (final key in counts.keys.toList()) {
          final id = canonical(key);
          if (id != key) counts[id] = (counts[id] ?? 0) + counts.remove(key)!;
        }
        for (var i = pending.length - 1; i >= 0; i--) {
          final p = pending[i];
          final ids = p.candidates.map(canonical).toSet().toList();
          if (p.candidates.length > 1 && ids.length == 1 && p.count != null) {
            counts[ids.single] = (counts[ids.single] ?? 0) + p.count!;
            pending.removeAt(i);
          } else {
            pending[i] = (
              slot: p.slot,
              count: p.count,
              width: p.width,
              height: p.height,
              candidates: ids,
            );
          }
        }
      }
      return StashSnapshot(DateTime.parse(data['time']).toLocal(), (
        counts: counts,
        pending: pending,
        // The game window and its grid are only known for a live scan.
        positions: const {},
        stackSizes: const {},
      ));
    } on IOException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  void save(File file) {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(this), flush: true);
    tmp.renameSync(file.path);
  }
}

typedef StashRow = ({String id, int quantity, num? unit, num? value});

num? stashUnit(String id, Quote? quote, DivineRates? rates, String target) =>
    id == target
    ? 1
    : rates?.exchange(1, id, target) ??
          (quote == null
              ? null
              : quote.currency == target
              ? quote.value
              : rates?.convert(quote, target));

class StashSummary {
  StashSummary(
    Map<String, int> counts,
    Map<String, Quote> quotes,
    DivineRates? rates,
    String target,
  ) {
    for (final entry in counts.entries) {
      final price = stashUnit(entry.key, quotes[entry.key], rates, target);
      final value = price == null ? null : price * entry.value;
      if (value != null) {
        total = (total ?? 0) + value;
      } else {
        missing++;
      }
      items += entry.value;
      rows.add((
        id: entry.key,
        quantity: entry.value,
        unit: price,
        value: value,
      ));
    }
    rows.sort((a, b) => (b.value ?? -1).compareTo(a.value ?? -1));
  }
  int items = 0, missing = 0;
  num? total;
  final rows = <StashRow>[];
}
