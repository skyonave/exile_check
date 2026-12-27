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
      _auditLinks(lang, entries, index);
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

// Exercise linked descriptions through the clipboard parser and final query.
// For homonyms the UI must be able to select each exact option.
void _auditLinks(String lang, List<Json> entries, StatIndex index) {
  final ru = lang == 'ru';
  final headers = {
    'explicit': ru ? 'Уникальное свойство' : 'Unique Modifier',
    'enchant': ru ? 'Улучшение' : 'Enchant Modifier',
    'implicit': ru ? 'Собственное свойство' : 'Implicit Modifier',
    'fractured': ru ? 'Расколотое Суффикс' : 'Fractured Suffix Modifier',
    'crafted': ru ? 'Ремесленное Префикс' : 'Crafted Prefix Modifier',
    'desecrated': ru ? 'Очернённое Префикс' : 'Desecrated Prefix Modifier',
    'rune': ru ? 'Руна' : 'Rune',
    'sanctum': ru ? 'Святилище' : 'Sanctum',
  };
  var total = 0, passed = 0, choices = 0;
  for (final entry in entries) {
    final id = entry['id'] as String;
    final source = id.split('.').first;
    final header = headers[source];
    if (!id.contains('|') || header == null || entry['option'] != null) {
      continue;
    }
    final text = (entry['text'] as String).replaceFirst(tradeLocalSuffix, '');
    final sample = text.replaceAll('#', '23(21-37)');
    final allocation = id.startsWith('enchant.stat_2954116742|');
    final boundary = ru ? ' могут быть' : ' can be';
    final name = allocation
        ? (ru ? 'Мания величия' : 'Megalomaniac')
        : 'Sample';
    for (final block in [
      '{ $header }\n$sample()',
      '{ $header }\n$sample(...) — ${ru ? "Неизменяемое значение" : "Unscalable Value"}',
      if (sample.contains(boundary))
        '{ $header }\n${sample.replaceFirst(boundary, '(…)\n${boundary.trim()}')}',
      // Exercise plain copy and shared unique headings without fixing
      // the source manually before constructing the Trade request.
      if (allocation) sample,
      if (allocation) "{ ${headers['explicit']} }\n$sample()",
    ]) {
      total++;
      try {
        final item = const ItemParser().tryParse(
          'Item Class: Jewels\nRarity: Unique\n$name\nDiamond\n--------\n$block',
        )!;
        final f = Criterion.from(
          item,
        ).singleWhere((f) => f.line != null && !f.pseudo)..enabled = true;
        if (allocation && (f.id != source || f.sourceChoices.isNotEmpty)) {
          throw StateError('wrong passive source');
        }
        if (f.id != source) f.setSource(ModSource.values.byName(source), true);
        Json query() => buildQuery(item, 'Diamond', [f], index);
        Json body;
        try {
          body = query();
        } on AmbiguousPassive catch (error) {
          if (!error.options.contains(id)) rethrow;
          choices++;
          f.passiveChoice = MapEntry(id, text);
          body = query();
        }
        final stat = rows(body['query']['stats'])
            .expand((group) => rows(group['filters']))
            .singleWhere((s) => s['id'] == id);
        if (f.additional.isNotEmpty ||
            ('#'.allMatches(text).length == 1 && stat['value']?['min'] != 23) ||
            (!text.contains('#') && stat['value'] != null)) {
          throw StateError('changed roll or split');
        }
        passed++;
      } catch (error) {
        stderr.writeln('$lang $id: $error');
      }
    }
  }
  stdout.writeln('$lang: $passed/$total linked descriptions, $choices choices');
  if (total == 0 || passed != total) exitCode = 1;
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
