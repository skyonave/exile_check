import 'dart:async';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../services/diagnostics.dart';
import 'reader.dart';
import 'scanner.dart';
import 'summary.dart';

typedef OfferPrices = ({
  StashViewport viewport,
  StashTab tab,
  TradeAssets assets,
  List<StashRow> rows,
  String currency,
  bool stale,
  int pending,
});

// One foreground poll for both icon grids. OCR and the manual review's
// viewport, corrections and saved snapshots have separate lifetimes.
class LiveOffers {
  LiveOffers({
    required this.scan,
    required this.catalog,
    required this.read,
    required this.quote,
    required this.rates,
    required this.league,
    required this.paint,
    required this.clear,
    required this.visible,
  });

  final Future<OfferProbe?> Function(Set<StashTab>, OfferSignature?) scan;
  final Future<TradeAssets> Function() catalog;
  final Future<StashRead> Function(StashCapture, TradeAssets) read;
  final Future<Map<String, Quote>> Function(Iterable<TradeAsset>) quote;
  final Future<DivineRates> Function() rates;
  final String Function() league;
  final Future<void> Function(OfferPrices, bool Function()) paint;
  final Future<void> Function() clear;
  final Future<bool> Function() visible;

  Set<StashTab> _enabled = const {};
  String _currency = 'exalted';
  String? _league;
  OfferSignature? _page;
  DateTime? _retry;
  Timer? _timer;
  bool _polling = false, _shown = false;
  int _revision = 0;

  bool enabled(StashTab tab) => _enabled.contains(tab);

  void configure({
    required bool ritual,
    required bool vendor,
    required String currency,
  }) {
    if (enabled(StashTab.favours) == ritual &&
        enabled(StashTab.vendor) == vendor &&
        _currency == currency) {
      return;
    }
    _enabled = {if (ritual) StashTab.favours, if (vendor) StashTab.vendor};
    _currency = currency;
    _timer?.cancel();
    _reset();
    if (_enabled.isNotEmpty) unawaited(_poll());
  }

  void _reset() {
    _revision++;
    _retry = null;
    if (_page != null) unawaited(clear());
    _page = null;
    _shown = false;
  }

  Future<void> _poll() async {
    if (_enabled.isEmpty || _polling) return;
    _polling = true;
    var delay = const Duration(milliseconds: 750);
    final run = _revision;
    try {
      final refresh =
          _league != league() ||
          (_retry?.isBefore(DateTime.now()) ?? false) ||
          (_shown && !await visible());
      if (run != _revision) return;
      final result = await scan(_enabled, refresh ? null : _page);
      if (run != _revision) return;
      if (result == null || !enabled(result.signature.tab)) {
        if (_page != null) _reset();
        return;
      }
      delay = const Duration(milliseconds: 420);
      final capture = result.capture;
      if (capture == null) return;
      _reset();
      _league = league();
      _page = result.signature;
      unawaited(_update(capture, _revision));
    } catch (error, stack) {
      if (_revision != run) return;
      _reset();
      delay = const Duration(milliseconds: 1500);
      if (error is! StashError) diagnostics.error('offers-scan', error, stack);
    } finally {
      _polling = false;
      if (_enabled.isNotEmpty) _timer = Timer(delay, _poll);
    }
  }

  Future<void> _update(StashCapture capture, int run) async {
    bool current() => _revision == run && _league == league();
    try {
      final assets = await catalog();
      if (!current()) return;
      final result = await read(capture, assets);
      if (!current() || result.counts.isEmpty && result.pending.isEmpty) return;
      final items = result.counts.keys.map(assets.byId).whereType<TradeAsset>();
      final quotes = await quote(items);
      if (!current()) return;
      DivineRates? fx;
      if (quotes.values.any((q) => q.currency != _currency)) {
        try {
          fx = await rates();
        } on Exception {
          // Direct quotes remain usable without a conversion rate.
        }
      }
      if (!current()) return;
      final summary = StashSummary(result.counts, quotes, fx, _currency);
      _retry = DateTime.now().add(
        summary.missing == 0
            ? const Duration(hours: 4)
            : const Duration(minutes: 2),
      );
      await paint((
        viewport: capture.viewport,
        tab: capture.tab,
        assets: assets,
        rows: summary.rows,
        currency: _currency,
        stale: quotes.values.any((q) => q.stale) || fx?.stale == true,
        pending: result.pending.length,
      ), current);
      if (current()) _shown = true;
    } catch (error, stack) {
      if (!current()) return;
      diagnostics.error('offers-prices', error, stack);
      _retry = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  void dispose() {
    _enabled = const {};
    _timer?.cancel();
    _reset();
  }
}
