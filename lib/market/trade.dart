import 'categories.dart';
import 'dart:convert';
import 'dart:io';
import 'stat_aliases.dart';

import '../catalog/base_names.dart';
import '../catalog/item_catalog.dart';
import '../parser/lexicon.dart';
import '../parser/item.dart';
import 'filters.dart';
import 'market_http.dart';
import 'ninja.dart';
import 'price_check.dart';
import 'waystones.dart';

typedef LotMod = ({
  String text,
  String source,
  String id,
  String tier,
  String ranges,
  String? name,
});

class Listing {
  const Listing(
    this.price,
    this.currency,
    this.seller,
    this.indexed,
    this.item, {
    this.stock,
    this.pay,
    this.receive,
  });
  final num price;
  final String currency, seller;
  final DateTime? indexed;
  final Json item;
  final num? stock, pay, receive;
  num? converted(DivineRates? rates, String target) =>
      target.isEmpty || target == currency
      ? price
      : rates?.exchange(price, currency, target);

  String get label => '${amount(price)} ${unit(currency)}';
  String get name => _clean(item['name']?.toString() ?? '');
  String get base =>
      _clean((item['typeLine'] ?? item['baseType'] ?? '').toString());
  Uri? get icon {
    final url = Uri.tryParse(item['icon']?.toString() ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'web.poecdn.com' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        !url.path.startsWith('/gen/image/')) {
      return null;
    }
    return url;
  }

  String get title => [
    item['name'],
    item['typeLine'] ?? item['baseType'],
  ].whereType<String>().where((s) => s.isNotEmpty).map(_clean).join(' · ');

  static String _clean(String text) => text.replaceAllMapped(
    RegExp(r'\[([^\[\]]+)\]'),
    (match) => match[1]!.split('|').last,
  );

  Iterable<LotMod> get modifiers sync* {
    for (final key in [
      'sanctumMods',
      'enchantMods',
      'runeMods',
      'implicitMods',
      'explicitMods',
      'fracturedMods',
      'craftedMods',
      'desecratedMods',
      'mutatedMods',
      'scourgeMods',
      'sanctifiedMods',
      'veiledMods',
    ]) {
      final entries = item[key];
      if (entries is! List) continue;
      for (final entry in entries) {
        final data = object(entry);
        final text = entry is String ? entry : data['description'];
        if (text is! String || text.isEmpty) continue;
        final mods = rows(data['mods']);
        final tags = mods.map((m) => m['tier']).whereType<String>().toSet();
        final ranges = [
          for (final m in mods)
            for (final r in rows(m['magnitudes']))
              if (r['min'] != null && r['max'] != null && r['min'] != r['max'])
                '${r['min']}–${r['max']}',
        ];
        // Trade can put fractured and desecrated lines inside explicitMods.
        final id = (data['hash']?.toString() ?? '').replaceFirst('stat.', '');
        final source = id.split('.').first;
        yield (
          text: _clean(text).replaceAll(RegExp(r'\s*\r?\n\s*'), ' '),
          source: const {'fractured', 'desecrated', 'crafted'}.contains(source)
              ? source
              : key.replaceFirst('Mods', ''),
          id: id,
          tier: tags.join('/'),
          ranges: ranges.join(' · '),
          name: mods.singleOrNull?['name']?.toString(),
        );
      }
    }
  }

  num? indexedValue(String id) => number(object(item['extended'])[id]);

  int? get gemLevel {
    final level = number(item['gemLevel']);
    if (level != null) return level.toInt();
    for (final p in rows(item['properties'])) {
      if (fieldForKey(keyOf(_clean('${p['name']}'))) == Field.level) {
        return int.tryParse(
          RegExp(r'\d+').firstMatch(_values(p['values']))?[0] ?? '',
        );
      }
    }
    return null;
  }

  // extended may include projected quality. Compare the displayed rolls.
  Map<String, num> get displayed {
    final values = <String, num>{
      'map_tier': ?waystoneTier(base),
    };
    num? aps;
    final damage = <String, num>{};
    for (final p in rows(item['properties'])) {
      final field = fieldForKey(keyOf(_clean('${p['name']}')));
      final raw = _values(p['values']);
      final value = num.tryParse(raw.replaceAll('%', '').replaceAll(',', '.'));
      final id =
          waystoneFilters[field] ??
          const {
            Field.armour: 'ar',
            Field.evasion: 'ev',
            Field.energyShield: 'es',
            Field.ward: 'ward',
            Field.criticalChance: 'crit',
            Field.attacksPerSecond: 'aps',
            Field.quality: 'quality',
          }[field];
      if (id != null && value != null) values[id] = value;
      if (field == Field.attacksPerSecond) aps = value;
      final key = switch (field) {
        Field.physical => 'pdps',
        Field.elemental ||
        Field.cold ||
        Field.lightning ||
        Field.fire => 'edps',
        Field.chaos => 'chaos',
        _ => null,
      };
      if (key == null) continue;
      for (final hit in RegExp(r'(\d+)\s*[-–]\s*(\d+)').allMatches(raw)) {
        damage[key] =
            (damage[key] ?? 0) + (num.parse(hit[1]!) + num.parse(hit[2]!)) / 2;
      }
    }
    if (aps != null && damage.isNotEmpty) {
      num total = 0;
      for (final e in damage.entries) {
        final dps = e.value * aps;
        values[e.key] = (dps * 100).round() / 100;
        total += dps;
      }
      values['dps'] = (total * 100).round() / 100;
    }
    return values;
  }

  String properties(String key, {bool omitDefences = false}) => [
    for (final p in rows(item[key]))
      if ((!omitDefences ||
              !const {
                Field.armour,
                Field.evasion,
                Field.energyShield,
                Field.ward,
              }.contains(fieldForKey(keyOf(_clean('${p['name']}'))))) &&
          p['name'] is String &&
          _values(p['values']).isNotEmpty)
        _clean('${p['name']} ${_values(p['values'])}'),
  ].join('   ·   ');

  List<String> get details => [
    if (stock != null)
      'Запас $stock  ·  ${amount(pay!)} ${unit(currency)} за ${amount(receive!)} шт.',
    if (item['ilvl'] != null) 'Уровень предмета ${item['ilvl']}',
    if (rows(item['sockets']).isNotEmpty)
      'Гнёзда ${rows(item['sockets']).length}',
    for (final key in ['dps', 'pdps', 'edps'])
      if (number(object(item['extended'])[key]) case final dps? when dps > 0)
        '${key.toUpperCase()}  ${amount(dps)}',
    for (final key in ['properties', 'requirements', 'grantedSkills'])
      if (properties(key) case final line when line.isNotEmpty) line,
    for (final m in modifiers)
      [
        m.text,
        [m.tier, m.ranges].where((v) => v.isNotEmpty).join(' '),
      ].where((v) => v.isNotEmpty).join('  ·  '),
    if (item['corrupted'] == true) 'Осквернено',
  ];

  static String _values(Object? data) => data is List
      ? data.whereType<List>().map((v) => v.firstOrNull).nonNulls.join(', ')
      : '';

  static Listing? parse(Json row, {String? want, String? have}) {
    final listing = object(row['listing']);
    final item = object(row['item']);
    final seller = object(listing['account'])['name']?.toString() ?? '—';
    final time = DateTime.tryParse('${listing['indexed']}');
    if (want != null) {
      for (final offer in rows(listing['offers'])) {
        final ex = object(offer['exchange']), it = object(offer['item']);
        final pay = number(ex['amount']),
            get = number(it['amount']),
            stock = number(it['stock']);
        if (ex['currency'] != have ||
            it['currency'] != want ||
            pay == null ||
            get == null ||
            pay <= 0 ||
            get <= 0 ||
            stock == null ||
            stock < get) {
          continue;
        }
        return Listing(
          pay / get,
          have!,
          seller,
          time,
          item,
          stock: stock,
          pay: pay,
          receive: get,
        );
      }
      return null;
    }
    final price = object(listing['price']);
    final cost = number(price['amount']), currency = price['currency'];
    if (item.isEmpty || cost == null || cost <= 0 || currency is! String) {
      return null;
    }
    return Listing(cost, currency, seller, time, item);
  }
}

/// Additional rows are fetched only on demand. They never enter the price sample.
class LotPages {
  static const pageSize = 10;

  LotPages(this._ids, Future<List<Listing>> Function(List<String>) fetch)
    : _fetch = fetch,
      _pages = null;
  LotPages.combined(List<LotPages> pages)
    : _ids = const [],
      _fetch = null,
      _pages = pages;
  final List<LotPages>? _pages;
  final List<String> _ids;
  final Future<List<Listing>> Function(List<String>)? _fetch;
  final extra = <Listing>[];
  int _offset = 0;
  bool get available =>
      _pages?.any((p) => p.available) ?? _offset < _ids.length;
  Future<void>? _pending;
  Future<void> next() =>
      _pending ??= _load().whenComplete(() => _pending = null);
  Future<void> _load() async {
    if (!available) return;
    if (_pages case final pages?) {
      final page = pages.firstWhere((p) => p.available);
      final start = page.extra.length;
      await page.next();
      extra.addAll(page.extra.skip(start));
      return;
    }
    final chunk = _ids.skip(_offset).take(pageSize).toList();
    extra.addAll(await _fetch!(chunk));
    _offset += chunk.length;
  }
}

// A query belongs to the result or failure, never to a global "last search".
class TradeFailure extends MarketError {
  TradeFailure(this.cause, this.request, this.phase)
    : super(cause.message, cause.status, cause.english);
  final MarketError cause;
  final Json request;
  final String phase;

  String? get reason => switch (cause) {
    MarketError.unknownBase => 'unknown_base',
    MarketError.tooComplex => 'query_too_complex',
    MarketError(status: 400) => 'rejected',
    _ => null,
  };
}

// Preserve the countdown while recording the query for the failed step.
class TradePause extends MarketPause {
  TradePause(MarketPause cause, Json body, this.phase)
    : request = cause.blocked && phase != 'fetch' ? null : body,
      super(
        cause.source,
        cause.until,
        status: cause.status,
        preventive: cause.preventive,
        blocked: cause.blocked,
      );
  final Json? request;
  final String phase;
}

class Results {
  const Results(
    this.total,
    this.lots, {
    this.link,
    this.legacyLinks = const {},
    this.statIds = const {},
    this.request,
    this.more,
  });

  ({num value, String currency, int count})? average(
    DivineRates? rates, [
    String display = '',
  ]) {
    final prices = lots
        .take(LotPages.pageSize)
        .where((l) => l.price.isFinite && l.price > 0 && l.currency.isNotEmpty)
        .toList();
    if (prices.isEmpty) return null;
    final target = display.isNotEmpty
        ? display
        : prices.map((l) => l.currency).toSet().singleOrNull ??
              (rates == null ? prices.first.currency : 'divine');
    num sum = 0;
    var n = 0;
    for (final l in prices) {
      final v = l.converted(rates, target);
      if (v == null) continue;
      sum += v;
      n++;
    }
    if (n == 0) return null;
    final mean = sum / n;
    final ex = rates?.perDiv['exalted'];
    if (display.isEmpty &&
        target == 'divine' &&
        mean < 1 &&
        ex != null &&
        ex > 0) {
      return (value: mean * ex, currency: 'exalted', count: n);
    }
    return (value: mean, currency: target, count: n);
  }

  final LotPages? more;
  bool get hasListings =>
      lots.isNotEmpty ||
      more?.available == true ||
      more?.extra.isNotEmpty == true;
  final Set<String> statIds;
  final Json? request;
  final int total;
  final List<Listing> lots;
  final Uri? link;
  final Map<String, Uri> legacyLinks;
}

class Trade {
  Trade(this.cache, {this.localBases});
  final MarketCache cache;
  final Future<Set<String>> Function(PoeItem)? localBases;
  final _aliases = <String, StatAliases>{};
  final _probes = <String, DateTime>{};
  final _learning = <String, Future<void>>{};
  int _revision = 0;

  // A base-specific reference is useful for guaranteed implicit/unique mods.
  // Its prices and link must never escape into the user's results.
  Future<void> _learnBase(
    Uri url,
    String league,
    Json reference,
    StatAliases aliases,
  ) async {
    final key = '$url ${jsonEncode(reference)}';
    final active = _learning[key];
    if (active != null) return active;
    _probes.removeWhere((_, until) => !until.isAfter(cache.now()));
    if (_probes.containsKey(key)) return;
    final task = _request(url, reference, league, paginate: false).then((
      sample,
    ) async {
      await _remember(sample, aliases);
      _probes[key] = cache.now().add(MarketCache.ttl);
    });
    _learning[key] = task;
    try {
      await task;
    } finally {
      _learning.remove(key);
    }
  }

  Future<void> _remember(Results result, StatAliases aliases) async {
    await aliases.ready;
    for (final lot in result.lots) {
      for (final m in lot.modifiers) {
        aliases.observe(m.text, m.id);
      }
    }
    await aliases.flush();
  }

  final _recent = <String, ({DateTime expires, Results result})>{};
  final _pending = <String, Future<Results>>{};
  DateTime? _lastPost;
  int _scheduled = 0;
  static const _api = '/api/trade2';

  Future<List<Json>> _entries(String host, String type, {String? group}) async {
    final s = await cache.get(
      Uri.https(host, '$_api/data/$type'),
      valid: (v) =>
          rows(object(v)['result']).any((g) => rows(g['entries']).isNotEmpty),
    );
    return rows(object(s.data)['result'])
        .where((g) => group == null || g['id'] == null || g['id'] == group)
        .expand((g) => rows(g['entries']))
        .toList();
  }

  Future<List<String>> uniqueNames(
    PoeItem item, {
    List<UniqueVariant> variants = const [],
  }) async {
    final host = item.english ? 'www.pathofexile.com' : 'ru.pathofexile.com';
    final base = uniqueKey(item.baseType ?? item.title);
    final local = variants.map((v) => v.name(item.english)).toSet().toList()
      ..sort();
    List<Json> entries;
    try {
      entries = await _entries(host, 'items');
    } on Exception {
      if (local.isEmpty) rethrow;
      return local;
    }
    final names =
        entries
            .where(
              (e) =>
                  e['type'] is String &&
                  uniqueKey(e['type'] as String) == base &&
                  object(e['flags'])['unique'] == true,
            )
            .map((e) => e['name'])
            .whereType<String>()
            .map((name) => name.trim())
            .where((s) => s.isNotEmpty && s != 'INCOMPLETE' && s != 'НЕ ГОТОВО')
            .toSet()
            .toList()
          ..sort();
    return names.isEmpty ? local : names;
  }

  Future<String> _resolveBase(PoeItem item, String host) async {
    final parsed = item.baseType;
    final local = await localBases?.call(item) ?? const <String>{};
    if (parsed != null) {
      // Avoid any extra HTTP request on a recognised normal base.
      if (local.contains(keyOf(item.title))) return item.title;
      if (local.contains(keyOf(parsed)) ||
          (local.isEmpty && parsed != item.title)) {
        return parsed;
      }
    }
    final group = item.isTablet ? 'map' : tradeCategory(item)?.split('.').first;
    final types = (await _entries(
      host,
      'items',
      group: group,
    )).map((r) => r['type']).whereType<String>().toSet();
    // The local index can lag a league. An exact Trade type always wins.
    if (types.contains(item.title)) return item.title;
    if (parsed != null && types.contains(parsed)) return parsed;
    final candidate = local.isEmpty ? null : matchBase(item, local);
    // A shorter type may represent a different item (e.g. Runeforged).
    // Do not silently downgrade if the two dictionaries disagree.
    final base = matchBase(
      item,
      types.where((name) {
        if (local.isEmpty) return true;
        if (candidate == null) return false;
        return ' ${keyOf(name)} '.contains(' $candidate ');
      }),
    );
    if (base == null) {
      throw const MarketError(
        'Не удалось однозначно определить базу',
        null,
        'Cannot identify the item base',
      );
    }
    return base;
  }

  Future<Results> search(
    PriceCheck check,
    String league,
    List<Criterion> filters, {
    Corruption? corruption,
    Identification identification = Identification.any,
    bool exactBase = false,
  }) async {
    if (check.ninjaOnly) return const Results(0, []);
    final revision = ++_revision;
    filters = [
      for (final f in filters)
        if (f.enabled && f.visibleFor(identification)) f.selectedCopy(),
    ];
    final item = check.item;
    final ru = !item.english;
    final host = ru ? 'ru.pathofexile.com' : 'www.pathofexile.com';
    final variant = check.unique;
    final uniqueName =
        variant?.name(item.english) ??
        (item.needsUniqueChoice ? check.uniqueFilter : null);
    var base = variant?.type(item.english) ?? item.baseType;
    final category = tradeCategory(item);
    if ((exactBase || category == null) &&
        (base == null || (item.rarity == Rarity.normal && category != null))) {
      base = await _resolveBase(item, host);
    }
    final url = Uri.https(host, '$_api/search/poe2/$league');
    final aliases = _aliases.putIfAbsent(
      host,
      () =>
          StatAliases(File('${cache.root.path}/aliases-$host.json'), cache.now),
    );
    await aliases.ready;
    final stats = filters.any((f) => f.line != null)
        ? StatIndex(await _entries(host, 'stats'), aliases: aliases)
        : null;
    final selections = legacySearches(filters);
    Future<Json> query(List<Criterion> selection) async {
      try {
        return buildQuery(
          item,
          base ?? item.title,
          selection,
          stats,
          corruption: corruption,
          identification: identification,
          exactBase: exactBase,
          uniqueName: uniqueName,
        );
      } on AmbiguousPassive catch (error) {
        // Distinct passives can have one translated name. Resolve labels by
        // their exact IDs in the other locale only when a choice is needed.
        final other = ru ? 'www.pathofexile.com' : 'ru.pathofexile.com';
        final entries = await _entries(other, 'stats');
        final names = <String, String>{
          for (final entry in entries)
            if (entry case {'id': String id, 'text': String text})
              if (error.options.contains(id) && text.isNotEmpty) id: text,
        };
        if (names.values.toSet().length != error.options.length) rethrow;
        throw AmbiguousPassive(error.filter, error.options, names: names);
      }
    }

    List<Json> bodies;
    try {
      bodies = [for (final selection in selections) await query(selection)];
    } on UnknownStat catch (error) {
      if (base == null ||
          identification == Identification.unidentified ||
          (error.filter.id != 'implicit' && item.rarity != Rarity.unique)) {
        rethrow;
      }
      final reference = buildQuery(
        item,
        base,
        const [],
        null,
        exactBase: true,
        identification: Identification.identified,
        corruption: Corruption.any,
        uniqueName: uniqueName,
      );
      await _learnBase(url, league, reference, aliases);
      if (revision != _revision) {
        throw const MarketError(
          'Поиск заменён новым запросом',
          null,
          'Superseded by another search',
        );
      }
      bodies = [for (final selection in selections) await query(selection)];
    }
    final key = '$url ${jsonEncode(bodies)}';
    final now = cache.now();
    _recent.removeWhere((_, entry) => !now.isBefore(entry.expires));
    if (_recent[key] case final entry?) {
      return entry.result;
    }
    if (_pending[key] case final future?) {
      return future;
    }
    final task = bodies.length == 1
        ? _request(url, bodies.single, league)
        : _legacyResults(url, bodies, league, selections);
    _pending[key] = task;
    try {
      final result = await task;
      await _remember(result, aliases);
      _recent[key] = (
        expires: cache.now().add(const Duration(seconds: 45)),
        result: result,
      );
      return result;
    } finally {
      _pending.remove(key);
    }
  }

  Future<Results> _legacyResults(
    Uri url,
    List<Json> bodies,
    String league,
    List<List<Criterion>> selections,
  ) async {
    final ticket = ++_scheduled;
    var total = 0;
    final lots = <Listing>[];
    final links = <String, Uri>{};
    final pages = <LotPages>[];
    final ids = <String>{};
    for (final (i, body) in bodies.indexed) {
      // Share the ten-listing budget between the disjoint searches.
      final limit = ((LotPages.pageSize - lots.length) / (bodies.length - i))
          .ceil();
      final result = await _request(
        url,
        body,
        league,
        groupTicket: ticket,
        sampleSize: limit,
      );
      if (ticket != _scheduled) {
        throw const MarketError(
          'Поиск заменён новым запросом',
          null,
          'Superseded by another search',
        );
      }
      total += result.total;
      lots.addAll(result.lots);
      ids.addAll(result.statIds);
      if (result.more case final page?) pages.add(page);
      if (result.link case final link?) {
        final label = selections[i]
            .where((f) => f.legacy)
            .map((f) => '${f.legacyName} ×${f.min.isEmpty ? "1" : f.min}')
            .join(' · ');
        links[label] = link;
      }
    }
    if (lots.map((l) => l.currency).toSet().length == 1) {
      lots.sort((a, b) => a.price.compareTo(b.price));
    }
    return Results(
      total,
      lots,
      legacyLinks: links,
      request: {'searches': bodies},
      statIds: ids,
      more: pages.isEmpty ? null : LotPages.combined(pages),
    );
  }

  Future<Results> _request(
    Uri url,
    Json body,
    String league, {
    bool paginate = true,
    int? groupTicket,
    int sampleSize = LotPages.pageSize,
  }) async {
    final ticket = groupTicket ?? ++_scheduled;
    if (_lastPost case final last?) {
      final delay = last
          .add(const Duration(seconds: 2))
          .difference(cache.now());
      if (!delay.isNegative) await Future<void>.delayed(delay);
    }
    if (ticket != _scheduled) {
      throw const MarketError(
        'Поиск заменён новым запросом',
        null,
        'Superseded by another search',
      );
    }
    _lastPost = cache.now();
    final Json reply;
    try {
      reply = object((await cache.send(url, body: body)).data);
    } on MarketPause catch (pause) {
      throw TradePause(pause, body, paginate ? 'search' : 'reference');
    } on MarketError catch (error) {
      throw TradeFailure(error, body, paginate ? 'search' : 'reference');
    }
    final data = reply['result'];
    final id = reply['id'];
    final total = number(reply['total'])?.toInt();
    if (data == null || total == null) {
      throw const MarketError(
        'Не удалось прочитать ответ Trade',
        null,
        'Invalid Trade response',
      );
    }
    final link = id is String && id.isNotEmpty
        ? Uri(
            scheme: 'https',
            host: 'pathofexile2.com',
            pathSegments: [
              if (url.host.startsWith('ru.')) 'ru',
              'trade',
              'search',
              'poe2',
              league,
              id,
            ],
          )
        : null;
    if (id is! String || data is! List) {
      throw const MarketError(
        'Не удалось получить ID поиска',
        null,
        'Missing search ID',
      );
    }
    final ids = data
        .take(paginate ? 100 : LotPages.pageSize)
        .whereType<String>()
        .where((s) => RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(s))
        .toSet()
        .toList();
    Future<List<Listing>> fetchBatch(List<String> chunk) async {
      final fetch = Uri.https(url.host, '$_api/fetch/${chunk.join(',')}', {
        'query': id,
        'realm': 'poe2',
      });

      final Json fetched;
      try {
        fetched = object((await cache.send(fetch)).data);
      } on MarketPause catch (pause) {
        throw TradePause(pause, body, 'fetch');
      } on MarketError catch (error) {
        throw TradeFailure(error, body, 'fetch');
      }
      if (fetched['result'] is! List) {
        throw const MarketError(
          'Trade не вернул карточки лотов',
          null,
          'Invalid Trade response',
        );
      }
      final batch = rows(fetched['result']);
      final byId = {
        for (final r in batch)
          if (r['id'] is String) r['id']: r,
      };
      final ordered = byId.isEmpty ? batch : chunk.map((k) => byId[k]).nonNulls;
      return (ordered
          .take(chunk.length)
          .map((r) => Listing.parse(r))
          .nonNulls
          .toList());
    }

    final first = ids.take(sampleSize).toList();
    final lots = first.isEmpty || ticket != _scheduled
        ? <Listing>[]
        : await fetchBatch(first);
    return Results(
      total,
      lots,
      link: link,
      request: body,
      more: paginate && ticket == _scheduled && first.length < ids.length
          ? LotPages(ids.skip(first.length).toList(), fetchBatch)
          : null,
      statIds: rows(object(body['query'])['stats'])
          .where(
            (g) =>
                g['type'] == 'and' ||
                (g['type'] == 'count' && object(g['value'])['max'] == null),
          )
          .expand((g) => rows(g['filters']))
          .map((r) => r['id'])
          .whereType<String>()
          .toSet(),
    );
  }
}
