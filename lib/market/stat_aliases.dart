import 'dart:convert';
import 'dart:io';
import '../parser/stat_pattern.dart';
import 'market_http.dart';

/// Supplemental wording seen on actual Trade cards. Persist only template
/// fingerprints and stat IDs. Never cache item text, price or seller here.
class StatAliases {
  StatAliases(this.file, this.clock);
  final File file;
  final DateTime Function() clock;
  final _seen = <String, Set<String>>{};
  static const _limit = 16000;
  static final _id = RegExp(r'^[a-z]+\.stat_\d+(?:\|\d+)?$');
  late DateTime _since;
  late final Future<void> ready = _load();
  Future<void> _saving = Future.value();
  bool _dirty = false;

  Future<void> _load() async {
    _since = clock();
    try {
      if (!await file.exists() || await file.length() > 3000000) return;
      final data = object(jsonDecode(await file.readAsString()));
      final date = DateTime.tryParse('${data['since']}');
      if (date == null ||
          date.isAfter(clock()) ||
          clock().difference(date).inDays >= 14) {
        return;
      }
      _since = date;
      for (final e in object(data['templates']).entries.take(_limit)) {
        if (e.value is! List || e.key.length != 20) continue;
        _seen[e.key] = (e.value as List)
            .whereType<String>()
            .where(_id.hasMatch)
            .toSet();
      }
    } on Exception {
      /* Optional cache. */
    }
  }

  Set<String> lookup(String template) => _seen[statKey(template)] ?? const {};
  void observe(String label, String id) {
    if (!_id.hasMatch(id) || label.isEmpty || label.length > 2048) return;
    final key = statKey(label);
    if (_seen.length >= _limit && !_seen.containsKey(key)) return;
    if ((_seen[key] ??= {}).add(id)) _dirty = true;
  }

  Future<void> flush() {
    if (!_dirty) return _saving;
    _dirty = false;
    return _saving = _saving.then((_) async {
      final tmp = File('${file.path}.$pid.tmp');
      try {
        await file.parent.create(recursive: true);
        await tmp.writeAsString(
          jsonEncode({
            'since': _since.toUtc().toIso8601String(),
            'templates': {
              for (final e in _seen.entries) e.key: e.value.toList(),
            },
          }),
        );
        await tmp.rename(file.path);
      } on IOException {
        /* In-memory matching still works. */
      }
    });
  }
}
