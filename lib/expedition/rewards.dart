import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../parser/lexicon.dart';

typedef Reward = ({TradeAsset asset, int count});
typedef RewardLine = ({int y, List<Reward> rewards});
typedef PriceTag = ({int y, num total, bool stale});

/// Match only catalogued, tradable rewards. No generic "unique" guesses.
class RewardReader {
  RewardReader(TradeAssets assets) {
    for (final asset in assets.all) {
      if (asset.group == 'Waystones') continue;
      for (final label in {asset.ru, asset.en}) {
        final key = _key(label);
        if (key.isNotEmpty) (_names[key] ??= {}).add(asset);
      }
    }
  }

  final _names = <String, Set<TradeAsset>>{};
  // Cut skills must never inherit the price of an uncut gem of the same level.
  static final _gem = RegExp(
    r'^\s*[0Ii#|\[\] ]{0,6}(?:(?:уро[вь]?ень\s+)?умения\s+\d{1,2}|умение|поддержка|'
    r'skill\s+level\s+\d{1,2}|(?:level\s+\d{1,2}\s+)?(?:skill|support))\s*[:：]\s*(.+)$',
    caseSensitive: false,
  );
  static bool gemLabel(String text) => _gem.hasMatch(text);
  // The pile is a recipe, not a quoted unit of Verisium. No quantity is
  // visible in the book, so keep it separate from recognition failures.
  static bool verisiumPile(String text) =>
      const {'грудаверизия', 'verisiumpile'}.contains(_key(text));

  // Adjacent runeshapes can be read as punctuation or an isolated 0.
  // Only strip them before a known label with a fully readable level.
  static final _flux = RegExp(
    r'^[0i#|\[\] .:]{0,8}((?:чародейский\s+расплав|thaumaturgic\s+flux)\s*'
    r'\(?(?:уровень|level)\s*(\d{1,2})\)?)\s*(\(\s*[0-9ilтз|]{1,4}\s*\))?$',
  );
  static String _clean(String text) {
    final lower = keyOf(text);
    final flux = _flux.firstMatch(lower);
    return flux == null ? lower : '${flux[1]} ${flux[3] ?? ''}'.trim();
  }

  static final _prefix = RegExp(
    r'(?<![а-яёa-z0-9])([0-9ilrtтз|]{1,4})\s*[xх×]\s*',
    caseSensitive: false,
  );
  static final _suffix = RegExp(r'\(\s*([0-9ilтз|]{1,4})\s*\)');
  static final _brokenSuffix = RegExp(r'\s*(?:[oо]|\(\s*л)\s*\)$');
  static final _separator = RegExp(r'^[\s,;+]*$');
  static final _noise = RegExp(r'[^а-яa-z0-9]');
  static final _cyrillic = RegExp('[а-я]');
  static final _lookalikes = RegExp('[abcehkmoptxy]');
  static String _key(String s) {
    final key = keyOf(s).replaceAll('0rb', 'orb').replaceAll(_noise, '');
    // Windows OCR mixes scripts even within a single Russian word.
    if (!_cyrillic.hasMatch(key)) return key;
    return key.replaceAllMapped(_lookalikes, (m) {
      return 'авсенкмортху'['abcehkmoptxy'.indexOf(m[0]!)];
    });
  }

  // At most two OCR substitutions/insertions. Reject tied candidates and
  // never infer a level or change a number in a reward name.
  static int _distance(String a, String b) {
    if (a == b) return 0;
    final limit = a.length >= 13 ? 2 : 1;
    if (a.length < 8 ||
        (a.length - b.length).abs() > limit ||
        a.contains(RegExp('[0-9]')) ||
        b.contains(RegExp('[0-9]'))) {
      return 99;
    }
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final next = List<int>.filled(b.length + 1, i);
      var best = i;
      for (var j = 1; j <= b.length; j++) {
        var n =
            prev[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1);
        if (prev[j] < n) n = prev[j] + 1;
        if (next[j - 1] < n) n = next[j - 1] + 1;
        next[j] = n;
        if (n < best) best = n;
      }
      if (best > limit) return 99;
      prev = next;
    }
    return prev.last <= limit ? prev.last : 99;
  }

  ({Reward reward, int score})? _read(String name, String? raw) {
    final count = raw == null
        ? 1
        : int.tryParse(raw.replaceAll('з', '3')) ??
              (raw.length == 1 ? 1 : null);
    if (count == null || count < 1 || count > 999) return null;
    final key = _key(name);
    var score = 99;
    final choices = <TradeAsset>{};
    if (_names[key] case final hits?) {
      choices.addAll(hits);
      score = 0;
    } else {
      for (final entry in _names.entries) {
        final distance = _distance(key, entry.key);
        if (distance == 99 || distance > score) continue;
        if (distance < score) choices.clear();
        score = distance;
        choices.addAll(entry.value);
      }
    }
    final asset = choices.singleOrNull;
    if (asset == null || (raw == null && score != 0)) return null;
    return (reward: (asset: asset, count: count), score: score);
  }

  Iterable<({String name, String? count})> _split(String text) sync* {
    final suffixes = _suffix.allMatches(text).toList();
    if (suffixes.isNotEmpty) {
      if (!_separator.hasMatch(text.substring(suffixes.last.end))) return;
      var start = 0;
      for (final m in suffixes) {
        yield (name: text.substring(start, m.start), count: m[1]);
        start = m.end;
      }
      return;
    }
    final prefixes = _prefix.allMatches(text).toList();
    if (prefixes.isEmpty) {
      yield (name: text, count: null);
      return;
    }
    if (!_separator.hasMatch(text.substring(0, prefixes.first.start))) return;
    for (final (i, m) in prefixes.indexed) {
      final end = i + 1 == prefixes.length
          ? text.length
          : prefixes[i + 1].start;
      yield (name: text.substring(m.end, end), count: m[1]);
    }
  }

  List<Reward> read(Iterable<String> alternatives) {
    final gems = alternatives.map(_gem.firstMatch).nonNulls;
    if (gems.isNotEmpty) {
      final matches = {
        for (final m in gems)
          if (RegExp(
            r'^\s*(поддержка|support)\s*[:：]',
            caseSensitive: false,
          ).hasMatch(m[0]!))
            for (final asset in _names[_key(m[1]!)] ?? const <TradeAsset>{})
              if (asset.group == 'LineageSupportGems') asset,
      };
      return matches.length == 1 ? [(asset: matches.single, count: 1)] : [];
    }
    var best = 100;
    List<Reward> chosen = [];
    var conflict = false;
    final readings = alternatives.map(_clean).toList();
    // Both OCR languages read the same strip. One can merge "(1)" into
    // "О)" while the other can still read the stack size but not the name.
    final counts = {
      for (final text in readings)
        if (_suffix.allMatches(text).singleOrNull case final m?)
          if (m.end == text.length) m[1]!.replaceAll(RegExp(r'^[ilт|]$'), '1'),
    };
    for (var lower in readings) {
      if (_brokenSuffix.hasMatch(lower)) {
        final name = lower.replaceFirst(_brokenSuffix, '');
        // With only one OCR language, accept a damaged single-count marker
        // only on an exact, unambiguous rune name.
        if (counts.singleOrNull == '1' ||
            (counts.isEmpty &&
                _names[_key(name)]?.singleOrNull?.group == 'Runes')) {
          lower = '$name (1)';
        }
      }
      final parts = <Reward>[];
      var score = 0;
      for (final part in _split(lower)) {
        final found = _read(part.name, part.count);
        if (found == null) {
          parts.clear();
          break;
        }
        parts.add(found.reward);
        score += found.score;
      }
      if (parts.isEmpty) continue;
      // An uncertain second OCR reading must never multiply a known single
      // reward. In particular 1x is often recognised as 7x by the other locale.
      if (chosen.isNotEmpty &&
          parts.length == chosen.length &&
          parts.indexed.every((e) => e.$2.asset == chosen[e.$1].asset) &&
          parts.indexed.any((e) => e.$2.count != chosen[e.$1].count)) {
        if (score == best) return [];
        final stronger = score < best ? parts : chosen;
        if (stronger.any((r) => r.count > 1)) return [];
      }
      if (score < best) {
        chosen = parts;
        best = score;
        conflict = false;
      } else if (score == best &&
          (chosen.length != parts.length ||
              parts.indexed.any((e) => e.$2 != chosen[e.$1]))) {
        conflict = true;
      }
    }
    return conflict ? [] : chosen;
  }
}

List<PriceTag> priceRewards(
  List<RewardLine> lines,
  Map<String, Quote> quotes,
  DivineRates? rates,
  String currency,
) {
  final tags = <PriceTag>[];
  for (final line in lines) {
    num sum = 0;
    var stale = false;
    for (final reward in line.rewards) {
      final q = quotes[reward.asset.id];
      final each = q == null
          ? null
          : q.currency == currency
          ? q.value
          : rates?.convert(q, currency);
      if (q == null || each == null || !each.isFinite || each <= 0) {
        sum = 0;
        break;
      }
      stale |= q.stale || (q.currency != currency && rates?.stale == true);
      sum += each * reward.count;
    }
    if (sum > 0) tags.add((y: line.y, total: sum, stale: stale));
  }
  return tags;
}
