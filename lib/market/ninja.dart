import '../catalog/trade_assets.dart';
import '../parser/item.dart';
import '../parser/lexicon.dart';
import 'market_http.dart';
import 'price_check.dart';

String amount(num value) {
  if (value == 0) return '0';
  if (value.abs() < 0.0001) return value.toStringAsPrecision(3);
  return value
      .toStringAsFixed(value.abs() < 1 ? 4 : 2)
      .replaceFirst(RegExp(r'\.?0+$'), '')
      .replaceAll('.', ',');
}

/// Display only. Sort lots and compare highlight thresholds at full precision.
String overlayAmount(num total) {
  final tenths = (total * 10).round();
  if (tenths == 0 && total > 0) return '<0,1';
  return tenths % 10 == 0
      ? '${tenths ~/ 10}'
      : '${tenths ~/ 10},${tenths % 10}';
}

String unit(String id) => switch (id) {
  'divine' => 'div',
  'exalted' => 'ex',
  'chaos' => 'c',
  'mirror' => 'mir',
  _ => id,
};

class Quote {
  const Quote(
    this.value,
    this.currency,
    this.updated, {
    this.stale = false,
    this.change,
    this.count,
    this.rateOnly = false,
    this.cleanOnly = false,
  });
  final num value;
  final String currency;
  final DateTime updated;
  final bool stale, rateOnly, cleanOnly;
  final num? change, count;
  String get label => '${amount(value)} ${unit(currency)}';
}

num? Function(String) _ratesFor(Json core, String primary, List<Json> lines) {
  num? rate(String symbol) {
    if (symbol == primary) return 1;
    final raw = number(object(core['rates'])[symbol]);
    if (raw != null && raw > 0) return raw;
    final price = number(
      lines.where((r) => r['id'] == symbol).firstOrNull?['primaryValue'],
    );
    return price != null && price > 0 ? 1 / price : null;
  }

  return rate;
}

/// Amounts per one divine, all from the same league snapshot.
class DivineRates {
  const DivineRates(this.perDiv, this.updated, {this.stale = false});
  final Map<String, num> perDiv;
  final DateTime updated;
  final bool stale;
  static const choices = ['exalted', 'chaos'];
  num? convert(Quote quote, String target) =>
      exchange(quote.value, quote.currency, target);

  num? exchange(num value, String source, String target) {
    if (source == target) return value;
    final from = perDiv[source], to = perDiv[target];
    if (from == null || to == null || from <= 0 || to <= 0) return null;
    return value * to / from;
  }
}

class Ninja {
  Ninja(this.cache);
  final MarketCache cache;

  Future<DivineRates> rates(String league) async {
    final snapshot = await cache.get(
      _currency(league),
      valid: (v) => rows(object(v)['lines']).isNotEmpty,
    );
    final data = object(snapshot.data);
    final core = object(data['core']);
    final primary = (core['primary'] ?? data['primary'])?.toString();
    if (primary == null || primary.isEmpty) {
      throw const FormatException('Unknown primary currency');
    }
    final rate = _ratesFor(core, primary, rows(data['lines']));
    final div = rate('divine');
    if (div == null) throw const FormatException('Missing divine rate');
    return DivineRates(
      {
        'divine': 1,
        for (final id in {
          ...DivineRates.choices,
          ...rows(data['lines']).map((l) => l['id']).whereType<String>(),
        })
          if (rate(id) case final value?) id: value / div,
      },
      snapshot.updated,
      stale: snapshot.stale,
    );
  }

  Uri _currency(String league, [String group = 'Currency']) =>
      Uri.https('poe.ninja', '/poe2/api/economy/exchange/current/overview', {
        'league': league,
        'type': group,
      });

  /// Read each visible market category once, using the checker's cache.
  /// Unsupported and unpriced assets are deliberately absent.
  Future<Map<String, Quote>> rewards(
    Iterable<TradeAsset> assets,
    String league,
  ) async {
    final groups = <String, Map<String, TradeAsset>>{};
    for (final asset in assets) {
      if (asset.group == 'Base') continue;
      (groups[asset.ninjaGroup] ??= {})[asset.id] = asset;
    }
    final result = <String, Quote>{};
    await Future.wait(
      groups.entries.map((group) async {
        try {
          final snapshot = await cache.get(
            group.value.values.first.uniqueBase == null
                ? _currency(league, group.key)
                : Uri.https(
                    'poe.ninja',
                    '/poe2/api/economy/stash/current/item/overview',
                    {'league': league, 'type': group.key},
                  ),
            valid: (v) => rows(object(v)['lines']).isNotEmpty,
          );
          final data = object(snapshot.data);
          final core = object(data['core']);
          final primary = core['primary'] ?? data['primary'];
          if (primary is! String || primary.isEmpty) return;
          final lines = rows(data['lines']);
          final rate = _ratesFor(core, primary, lines);
          for (final item in group.value.values) {
            final id = item.id;
            if (item.uniqueBase != null) {
              // No tooltip: use the reference price for an ordinary uncorrupted
              // example. Accept a name-only listing only if the base is absent.
              final name = keyOf(item.en);
              final base = keyOf(item.uniqueBase!);
              final candidates = lines.where(
                (r) => keyOf('${r['name']}') == name && r['corrupted'] != true,
              );
              final line =
                  candidates
                      .where((r) => keyOf('${r['baseType']}') == base)
                      .singleOrNull ??
                  (candidates.singleOrNull?['baseType'] == null
                      ? candidates.singleOrNull
                      : null);
              final price = number(line?['primaryValue']);
              if (price != null && price > 0) {
                result[id] = Quote(
                  price,
                  primary,
                  snapshot.updated,
                  stale: snapshot.stale,
                  cleanOnly: true,
                );
              }
              continue;
            }
            final ratio = rate(id);
            if (ratio == null || !ratio.isFinite || ratio <= 0) continue;
            result[id] = Quote(
              1 / ratio,
              primary,
              snapshot.updated,
              stale: snapshot.stale,
            );
          }
        } on Exception {
          // A missing overview must not hide prices from other categories.
        }
      }),
    );
    return result;
  }

  Future<List<String>> leagues() async {
    final s = await cache.get(
      Uri.https('poe.ninja', '/poe2/api/economy/leagues'),
      valid: (v) => rows(v).any((l) => l['id'] is String),
    );
    return rows(s.data)
        .map((r) => r['id'])
        .whereType<String>()
        .where((s) => s.trim().isNotEmpty)
        .toSet()
        .toList();
  }

  /// Rares have no category price. The header only shows the league FX rate.
  Future<Quote?> quote(
    PriceCheck check,
    String league,
    Future<String?> Function() translate, {
    String? section,
    Future<String?> Function()? translateBase,
  }) async {
    final uri = check.overview(league, section: section);
    final rateOnly = uri == null;
    final target = uri ?? _currency(league);
    final snapshot = await cache.get(
      target,
      valid: (v) => rows(object(v)['lines']).isNotEmpty,
    );
    final name = rateOnly ? 'Divine Orb' : await translate();
    if (name == null) return null;
    final data = object(snapshot.data);
    final core = object(data['core']);
    final lines = rows(data['lines']);
    final primary = (core['primary'] ?? data['primary'])?.toString();
    if (primary == null || primary.isEmpty) return null;
    final nameKey = keyOf(name);
    final exchange = rateOnly || check.exchange;
    Json? line;
    var cleanOnly = false;
    String? id;
    if (exchange) {
      final metadata = [
        ...rows(data['items']),
        ...rows(core['items']),
        ...lines,
      ];
      id = rateOnly ? null : check.asset?.id;
      id ??= metadata
          .where((r) => keyOf('${r['name']}') == nameKey)
          .map((r) => r['id'])
          .whereType<String>()
          .toSet()
          .singleOrNull;
      id ??= switch (nameKey) {
        'divine orb' => 'divine',
        'exalted orb' => 'exalted',
        'chaos orb' => 'chaos',
        'mirror of kalandra' => 'mirror',
        _ => null,
      };
      if (id == null) return null;
      line = lines.where((r) => r['id'] == id).singleOrNull;
    } else {
      final corrupted = check.item.flags.contains(ItemFlag.corrupted);
      final base =
          check.unique?.base ??
          check.match?.baseName ??
          await translateBase?.call() ??
          check.item.baseType;
      final compareBase = base != null && !RegExp('[А-Яа-яЁё]').hasMatch(base);
      final candidates = lines.where(
        (r) =>
            keyOf('${r['name']}') == nameKey &&
            (!compareBase ||
                r['baseType'] == null ||
                keyOf('${r['baseType']}') == keyOf(base)),
      );
      line = candidates
          .where((r) => (r['corrupted'] ?? false) == corrupted)
          .singleOrNull;
      if (line == null &&
          corrupted &&
          candidates.every((r) => r['corrupted'] != true)) {
        line = candidates.singleOrNull;
        cleanOnly = true;
      }
      if (line == null) return null;
    }
    final rate = _ratesFor(core, primary, lines);
    final raw = exchange && id == primary ? 1 : number(line?['primaryValue']);
    if (raw == null || raw <= 0) return null;
    final preferred = id == 'exalted' ? 'divine' : 'exalted';
    final ratio = rate(preferred);
    final convert =
        ratio != null && (id == primary || raw < 1 && primary == 'divine');
    if (!convert && id == primary) return null;
    final value = convert ? raw * ratio : raw;
    final spark = object(line?['sparkline'] ?? line?['sparkLine']);
    return Quote(
      value,
      convert ? preferred : primary,
      snapshot.updated,
      stale: snapshot.stale,
      rateOnly: rateOnly,
      cleanOnly: cleanOnly,
      count: number(line?['listingCount']),
      change: convert ? null : number(spark['totalChange']),
    );
  }
}
