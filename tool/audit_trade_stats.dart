import 'dart:convert';
import 'dart:io';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/market_http.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:exile_check/parser/item.dart';
import 'package:exile_check/parser/modifier_parser.dart';
import 'package:exile_check/parser/stat_pattern.dart';

/// Exercise actual clipboard parsing and query construction, without sending
/// any searches. --from=build reuses local flattened stats-ru/www.json.
Future<void> main(List<String> args) async {
  final dir = args
      .where((a) => a.startsWith('--from='))
      .singleOrNull
      ?.substring(7);
  final http = MarketHttp();
  try {
    for (final lang in ['ru', 'www']) {
      final uri = Uri.https('$lang.pathofexile.com', '/api/trade2/data/stats');
      final entries = dir != null
          ? rows(jsonDecode(File('$dir/stats-$lang.json').readAsStringSync()))
          : rows(
              object((await http.send(uri)).data)['result'],
            ).expand((g) => rows(g['entries'])).toList();
      final index = StatIndex(entries);
      _auditSources(lang, entries);
      var count = 0, passed = 0;
      var wraps = 0, merged = 0;
      for (final entry in entries) {
        final text = entry['text'] as String;
        final sample = text
            .replaceFirst(tradeLocalSuffix, '')
            .replaceAll('#', '23(21-37)');
        // The client can add a line break even if Trade uses one line.
        if (!text.contains('\n')) {
          final words = sample.split(RegExp(r'\s+'));
          if (words.length < 2) continue;
          final mid = words.length ~/ 2;
          final before = words.take(mid).join(' ');
          final after = words.skip(mid).join(' ');
          final expected = parseModifier(null, ['$before $after']).lines.single;
          final actual = parseModifier(null, [
            before,
            after,
          ]).lines.singleOrNull;
          wraps++;
          if (actual != null &&
              actual.text == expected.text &&
              actual.template == expected.template &&
              actual.rolls.length == expected.rolls.length &&
              actual.rolls.indexed.every((r) => expected.rolls[r.$1] == r.$2)) {
            merged++;
          } else {
            stderr.writeln("${entry['id']}: added wrap changed stat");
          }
          continue;
        }
        count++;
        final item = const ItemParser().tryParse(
          'Item Class: Gloves\nRarity: Rare\nSample\nGloves\n--------\n{ Prefix Modifier }\n$sample',
        )!;
        final filters = Criterion.from(
          item,
        ).where((f) => f.line != null && !f.pseudo).toList();
        try {
          final f = filters.single;
          if (f.additional.isNotEmpty) throw StateError('split');
          f.id = entry['id'].toString().split('.').first;
          f.enabled = true;
          final result = buildQuery(item, 'Gloves', [f], index);
          final groups = rows(result['query']['stats']);
          final stat = groups
              .expand((g) => rows(g['filters']))
              .singleWhere((s) => s['id'] == entry['id']);
          if (groups.length > 1) {
            final group = groups.last;
            if (group['type'] != 'count' ||
                group['value']['min'] != 1 ||
                rows(group['filters']).any(
                  (f) => !entries.any(
                    (e) => e['id'] == f['id'] && e['text'] == text,
                  ),
                )) {
              throw StateError('not equivalent');
            }
          }
          if ('#'.allMatches(text).length == 1 && stat['value']?['min'] != 23) {
            throw StateError('lost roll');
          }
          passed++;
        } catch (e) {
          stderr.writeln("${entry['id']}: $e");
        }
      }
      stdout.writeln(
        '$lang: $passed/$count multiline records resolved, including equivalent IDs',
      );
      stdout.writeln('$lang: $merged/$wraps inserted line breaks preserved');
      if (count == 0 || passed != count || merged != wraps) exitCode = 1;
    }
  } finally {
    http.close();
  }
}

// Test each source against its own explicit counterpart. Isolating the pair
// avoids guessing the equipment class for ambiguous local/global stats.
void _auditSources(String lang, List<Json> entries) {
  final byId = {for (final e in entries) e['id'] as String: e};
  var toggles = 0, fixed = 0, failed = 0;
  for (final entry in entries) {
    final id = entry['id'] as String;
    final domain = id.split('.').first;
    final source = ModSource.values.where((s) => s.name == domain).singleOrNull;
    if (source == null || entry['option'] != null) continue;
    final plainId = 'explicit${id.substring(domain.length)}';
    final plain = byId[plainId];
    final text = (entry['text'] as String)
        .replaceFirst(tradeLocalSuffix, '')
        .replaceAll('#', '23');
    final mod = parseModifier('{ $domain Modifier }', [text]);
    final line = mod.lines.single;
    final f = Criterion(text, domain, line: line, mod: mod, group: 'stats');
    if (!f.sourceChoices.contains(source)) {
      fixed++;
      continue;
    }
    try {
      if (plain == null || plain['option'] != null) {
        throw StateError('missing explicit stat');
      }
      final index = StatIndex([entry, plain]);
      for (final exact in [false, true, false]) {
        f.setSource(source, exact);
        if (index.resolve(f) != (exact ? id : plainId)) {
          throw StateError('wrong source');
        }
      }
      toggles++;
    } catch (error) {
      failed++;
      stderr.writeln('$lang $id: $error');
    }
  }
  stdout.writeln(
    '$lang: $toggles source switches, $fixed fixed, $failed failed',
  );
  if (toggles == 0 || failed != 0) exitCode = 1;
}
