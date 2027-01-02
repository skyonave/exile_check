import 'dart:io';
import '../catalog/poe_artwork.dart';
import '../catalog/trade_assets.dart';
import '../services/diagnostics.dart';
import 'filters.dart';
import 'market_http.dart';
import 'ninja.dart';
import 'price_check.dart';
import 'trade.dart';

abstract interface class Market {
  String get league;
  Future<List<String>> uniqueNames(PriceCheck check);
  Future<List<String>> leagues();
  void select(String league);
  Future<DivineRates> rates();
  Future<Quote?> quote(PriceCheck check);
  Future<Results> search(
    PriceCheck check,
    List<Criterion> filters, {
    Corruption? corruption,
    Identification identification = Identification.any,
    bool exactBase = false,
  });
}

class LiveMarket implements Market {
  LiveMarket(this.artwork);
  final PoeArtwork artwork;
  final _http = MarketHttp();
  late final _cache = MarketCache(_http.send);
  late final _ninja = Ninja(_cache);
  late final _trade = Trade(_cache, localBases: artwork.localBases);
  late final _preference = File('${_cache.root.path}/league.txt');
  late String _selected = _savedLeague();

  String _savedLeague() {
    try {
      if (_preference.existsSync()) {
        final saved = _preference.readAsStringSync().trim();
        if (saved.isNotEmpty) return saved;
      }
    } on IOException {
      // The preference is optional.
    }
    return 'Conquerors of Wraeclast';
  }

  @override
  String get league => _selected;

  @override
  Future<List<String>> uniqueNames(PriceCheck check) =>
      _trade.uniqueNames(check.item, variants: check.variants);

  @override
  Future<List<String>> leagues() async {
    try {
      final available = await _ninja.leagues();
      if (available.isNotEmpty && !available.contains(_selected)) {
        _selected = available.first;
      }
      return available;
    } on Exception {
      return {
        league,
        'Conquerors of Wraeclast',
        'Standard',
        'Hardcore',
      }.toList();
    }
  }

  @override
  void select(String league) {
    _selected = league;
    try {
      _preference.parent.createSync(recursive: true);
      _preference.writeAsStringSync(league);
    } on IOException {
      /* keep the session selection */
    }
  }

  @override
  Future<Quote?> quote(PriceCheck check) async => _ninja.quote(
    check,
    league,
    () async => check.asset?.en ?? await artwork.englishName(check),
    section: check.asset == null ? await artwork.sectionFor(check) : null,
    translateBase: () => artwork.englishName(check, baseOnly: true),
  );

  @override
  Future<DivineRates> rates() => _ninja.rates(league);

  Future<Map<String, Quote>> rewards(Iterable<TradeAsset> items) =>
      _ninja.rewards(items, league);

  @override
  Future<Results> search(
    PriceCheck check,
    List<Criterion> filters, {
    Corruption? corruption,
    Identification identification = Identification.any,
    bool exactBase = false,
  }) async {
    try {
      return await _trade.search(
        check,
        league,
        filters,
        corruption: corruption,
        identification: identification,
        exactBase: exactBase,
      );
    } on MarketError catch (error) {
      if (error.status != null && !(error is MarketPause && error.blocked)) {
        final item = check.item;
        final detail = switch (error) {
          TradeFailure() => ' ${error.phase} ${error.reason ?? "failed"}',
          TradePause() => ' ${error.phase}',
          _ => '',
        };
        diagnostics.event(
          'trade HTTP ${error.status}$detail '
          '${item.english ? 'en' : 'ru'} ${item.rarity.name} exact=$exactBase '
          'ilvl=${item.itemLevel} sockets=${item.sockets.length}',
        );
      }
      rethrow;
    }
  }

  void close() => _http.close();
}
