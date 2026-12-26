import 'item.dart';
import 'lexicon.dart';
import 'stat_pattern.dart';
import 'stat_patterns.g.dart';
export 'stat_pattern.dart' show rollPattern;

final _name = RegExp(r'["«“]([^"»”]+)["»”]');
final _marker = RegExp(r'\s*\(([^()]+)\)$');

num readNumber(String text) => num.parse(text.replaceAll(',', '.'));

bool isHeader(String line) => line.startsWith('{') && line.endsWith('}');

bool hasMarker(String line) {
  final marker = _marker.firstMatch(line);
  if (marker == null) return false;
  final key = keyOf(marker[1]!);
  return sources.containsKey(key) || kinds.containsKey(key);
}

// The client collapses linked descriptions to (), (...) or (…).
// A linked passive can also occur mid-sentence, before a line wrap.
final _collapsed = RegExp(r'\s*\(\s*(?:\.\.\.|…)?\s*\)');
String _description(String text) =>
    text.replaceAll(_collapsed, '').replaceFirst(unscalableSuffix, '').trim();

bool _knownDescription(String text) {
  while (hasMarker(text)) {
    text = text.replaceFirst(_marker, '');
  }
  return statPatterns.containsKey(clipboardKey(_description(text)));
}

// A header can contain a wrapped stat alongside independent effects.
// Match the longest complete template without crossing the header boundary.
Iterable<String> _statLines(List<String> lines) sync* {
  if (lines.length < 2) {
    yield* lines;
    return;
  }
  for (var start = 0; start < lines.length;) {
    final end = start + 8 < lines.length ? start + 8 : lines.length;
    var take = 1;
    var text = lines[start];
    for (var i = start + 1; i < end; i++) {
      if (hasMarker(lines[i - 1]) || unscalableSuffix.hasMatch(lines[i - 1])) {
        break;
      }
      text = '$text ${lines[i]}';
      if (text.length > 2048) break;
      if (_knownDescription(text)) {
        take = i - start + 1;
      }
    }
    yield lines.sublist(start, start + take).join('\n');
    start += take;
  }
}

// Without advanced headers, only attach preceding text to a final marker
// if the whole phrase is in the dictionary.
int markedStatLength(List<String> block, int start) {
  for (var i = start; i < block.length && i < start + 8; i++) {
    final line = block[i];
    if (isHeader(line)) break;
    if (!hasMarker(line)) continue;
    if (i == start) break;
    final text = block.sublist(start, i + 1).join(' ');
    if (text.length <= 2048 && _knownDescription(text)) {
      return i - start + 1;
    }
    break;
  }
  return 0;
}

/// The caller sets the boundary. A header owns all its lines until the
/// next header or separator. Without headers we cannot infer hybrid groups.
Modifier parseModifier(String? header, List<String> lines) {
  final metadata = header == null
      ? ''
      : header.substring(1, header.length - 1).trim();
  final parts = metadata.split(RegExp(r'\s+—\s+'));
  final words = keyOf(parts.first.replaceAll(_name, '')).split(RegExp(r'\s+'));
  var kind = words.map((w) => kinds[w]).nonNulls.firstOrNull;
  final origins = words.map((w) => sources[w]).nonNulls.toSet();
  final stats = <StatLine>[];

  for (final raw in _statLines(lines)) {
    var text = raw.replaceAll('\n', ' ').replaceAll(_collapsed, '').trim();
    while (hasMarker(text)) {
      final match = _marker.firstMatch(text)!;
      final key = keyOf(match[1]!);
      kind ??= kinds[key];
      final source = sources[key];
      if (source != null) origins.add(source);
      text = text.substring(0, match.start);
    }
    final fixed = unscalableSuffix.hasMatch(text);
    text = text.replaceFirst(unscalableSuffix, '');
    final rolls = <Roll>[];
    final template = text.replaceAllMapped(rollPattern, (match) {
      final min = match[2] == null ? null : readNumber(match[2]!);
      final max = match[3] == null ? min : readNumber(match[3]!);
      rolls.add((value: readNumber(match[1]!), min: min, max: max));
      return match[1]!.startsWith('+') ? '+#' : '#';
    });
    stats.add(
      StatLine(
        raw: raw,
        text: text,
        template: template,
        rolls: List.unmodifiable(rolls),
        unscalable: fixed,
      ),
    );
  }
  return Modifier(
    header: header,
    kind: kind ?? (header == null ? AffixKind.explicit : AffixKind.unknown),
    name: _name.firstMatch(parts.first)?[1],
    tier: int.tryParse(tierPattern.firstMatch(parts.first)?[1] ?? ''),
    tags: List.unmodifiable(
      parts.skip(1).expand((part) => part.split(RegExp(r',\s*'))),
    ),
    sources: Set.unmodifiable(origins),
    lines: List.unmodifiable(stats),
  );
}
