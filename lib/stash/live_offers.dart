import 'dart:async';
import 'package:flutter/foundation.dart' show listEquals;
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../services/diagnostics.dart';
import '../services/bug_report.dart';
import '../services/report_image.dart';
import 'scan_report.dart';
import 'reader.dart';
import 'scanner.dart';
import 'summary.dart';

typedef PricedOffer = ({
  String id,
  int quantity,
  num? value,
  StashSlot area,
  bool valuable,
});

List<PricedOffer> priceOffers(
  StashRead read,
  Map<String, Quote> quotes,
  DivineRates? fx,
  String currency,
  num minimum, {
  String minimumCurrency = 'chaos',
}) {
  final rows = <PricedOffer>[];
  for (final entry in read.positions.entries) {
    final id = entry.key;
    final unit = stashUnit(id, quotes[id], fx, currency);
    final comparison = stashUnit(id, quotes[id], fx, minimumCurrency);
    for (final area in entry.value) {
      final quantity = read.stackSizes[area.slot]!;
      rows.add((
        id: id,
        quantity: quantity,
        area: area,
        value: unit == null ? null : unit * quantity,
        valuable:
            minimum > 0 &&
            comparison != null &&
            comparison * quantity >= minimum,
      ));
    }
  }
  rows.sort((a, b) {
    final price = (b.value ?? -1).compareTo(a.value ?? -1);
    return price != 0 ? price : a.area.slot.compareTo(b.area.slot);
  });
  return rows;
}

typedef OfferPrices = ({
  StashViewport viewport,
  StashTab tab,
  TradeAssets assets,
  List<PricedOffer> rows,
  int dx,
  int dy,
  String currency,
  bool stale,
  int pending,
  num minimum,
  String minimumCurrency,
});

// One poll per side of the game. The player's backpack can remain open
// while the left-hand vendor or Ritual grid is rerolled or closed.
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
  static const defaultMinimum = 10;
  String _minimumCurrency = 'chaos';
  String get minimumCurrency => _minimumCurrency;
  num _minimum = defaultMinimum;
  num get minimum => _minimum;
  String? _league;
  OfferSignature? _page;
  DateTime? _retry;
  Timer? _timer;
  bool _polling = false;
  OfferPrices? _shown;
  ({StashRead read, Map<String, Quote> quotes, DivineRates? fx})? _priced;
  int _revision = 0;
  ReportCrop? _crop;
  int _reportId = 0;
  int get reportId => _reportId;
  String _reportStatus = '';
  String get reportStatus => _reportStatus;
  DateTime? _blockedUntil;

  Future<void> report(
    int id,
    bool en, {
    Future<ReportReceipt> Function(BugReport, bool) send = sendBugReport,
    Diagnostics? journal,
  }) async {
    final page = _shown, priced = _priced, crop = _crop;
    if (page == null ||
        !page.tab.offers ||
        priced == null ||
        id != _reportId ||
        _league != league() ||
        _reportStatus == 'sending' ||
        _reportStatus.startsWith('EC-')) {
      return;
    }
    Future<void> status(String value) async {
      final shown = _shown;
      if (shown == null) return;
      bool current() =>
          id == _reportId && identical(shown, _shown) && _priced != null;
      if (!current()) return;
      _reportStatus = value;
      try {
        await paint(shown, current);
      } catch (error, stack) {
        diagnostics.error('offers-status', error, stack);
      }
    }

    if (_blockedUntil?.isAfter(DateTime.now()) ?? false) {
      return status('limited');
    }
    final read = priced.read;
    final report = BugReport(
      page.tab == StashTab.favours ? 'ritual' : 'vendor',
      'Live scan; types=${read.counts.length}; pending=${read.pending.length}; recognized=${page.rows.length}; highlighted=${page.rows.where((row) => row.valuable).length}',
      tab: page.tab.name,
      league: _league,
      recognition: {
        ...recognitionData(read, crop),
        'source': 'overlay',
        'currency': page.currency,
        'threshold': page.minimum,
        'thresholdCurrency': page.minimumCurrency,
        'stale': page.stale,
        'prices': [
          for (final row in page.rows)
            {
              'slot': row.area.slot,
              'value': row.value,
              'highlighted': row.valuable,
            },
        ],
      },
    );
    await status('sending');
    try {
      final ready = await prepareReport(
        report,
        crop?.image,
        'grid',
        journal: journal,
      );
      final receipt = await send(ready, en);
      await status('EC-${receipt.id.substring(0, 8)}');
    } on ReportLimit catch (e) {
      _blockedUntil = DateTime.now().add(e.delay);
      await status('limited');
    } on Exception {
      await status('failed');
    }
  }

  bool enabled(StashTab tab) => _enabled.contains(tab);

  void configureInventory(bool enabled, String currency) => _configure(
    {if (enabled) StashTab.inventory},
    currency,
    0,
    currency,
  );

  void configure({
    required bool ritual,
    required bool vendor,
    required String currency,
    num? minimum,
    String? minimumCurrency,
  }) {
    _configure(
      {if (ritual) StashTab.favours, if (vendor) StashTab.vendor},
      currency,
      minimum ?? _minimum,
      minimumCurrency ?? _minimumCurrency,
    );
  }

  void _configure(
    Set<StashTab> tabs,
    String currency,
    num threshold,
    String unit,
  ) {
    final unchanged =
        _enabled.length == tabs.length &&
        _enabled.containsAll(tabs) &&
        _minimum == threshold &&
        _minimumCurrency == unit;
    if (unchanged && _currency == currency) return;
    final previous = _shown;
    final priced = _priced;
    if (previous != null &&
        priced != null &&
        _league == league() &&
        unchanged) {
      // Changing the unit doesn't change the grid, thresholds or quote age.
      _currency = currency;
      unawaited(
        _render(
          previous.viewport,
          previous.tab,
          previous.dx,
          previous.dy,
          previous.assets,
          priced.read,
          priced.quotes,
          priced.fx,
          ++_revision,
          reprice: true,
          pending: previous.pending,
        ),
      );
      return;
    }
    _enabled = tabs;
    _currency = currency;
    _minimum = threshold;
    _minimumCurrency = unit;
    _timer?.cancel();
    _reset();
    if (_enabled.isNotEmpty) unawaited(_poll());
  }

  bool _paused = false;

  // A desktop capture includes the settings window over the offer grid.
  void pause(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    _timer?.cancel();
    _reset();
    if (!paused && _enabled.isNotEmpty) unawaited(_poll());
  }

  void _hide() {
    _crop = null;
    _reportStatus = '';
    if (_page != null) unawaited(clear());
    _shown = null;
    _priced = null;
  }

  void _reset({bool keepOverlay = false}) {
    _revision++;
    _crop = null;
    _priced = null;
    _retry = null;
    if (!keepOverlay) _hide();
    _page = null;
  }

  Future<void> _poll() async {
    if (_paused || _enabled.isEmpty || _polling) return;
    _polling = true;
    var delay = const Duration(milliseconds: 750);
    var run = _revision;
    try {
      if (_shown != null && !await visible()) {
        if (run != _revision) return;
        // The native window disappeared while a replacement may be pending.
        // Invalidate it before waiting for a fresh capture.
        _reset(keepOverlay: true);
        _shown = null;
        run = _revision;
      }
      final refresh =
          _league != league() || (_retry?.isBefore(DateTime.now()) ?? false);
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
      // Replace the bitmap in place when only the contents have changed.
      // A new revision still invalidates outstanding prices from a reroll.
      _reset(
        keepOverlay:
            result.signature.tab != StashTab.inventory &&
            _league == league() &&
            _page?.viewport == result.signature.viewport &&
            _page?.tab == result.signature.tab,
      );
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
      if (!_paused && _enabled.isNotEmpty) _timer = Timer(delay, _poll);
    }
  }

  Future<void> _update(StashCapture capture, int run) async {
    bool current() => _revision == run && _league == league();
    try {
      final assets = await catalog();
      if (!current()) return;
      final result = await read(capture, assets);
      if (!current()) return;
      _crop = capture.reportCrop;
      final missedGrid =
          capture.tab == StashTab.favours &&
          (_crop?.decisions.any(
                (d) => const {
                  'unmatched',
                  'uncertain_mark',
                  'below_review_threshold',
                  'weak_base',
                }.contains(d['decision']),
              ) ??
              false);
      if (capture.tab != StashTab.inventory &&
          result.counts.isEmpty &&
          result.pending.isEmpty &&
          !missedGrid) {
        _hide();
        return;
      }
      final items = result.counts.keys.map(assets.byId).whereType<TradeAsset>();
      Map<String, Quote> quotes = const {};
      if (items.isNotEmpty) {
        try {
          quotes = await quote(items);
        } on Exception catch (error, stack) {
          if (!current()) return;
          diagnostics.error('offers-prices', error, stack);
        }
      }
      if (!current()) return;
      await _render(
        capture.viewport,
        capture.tab,
        capture.layout!.dx,
        capture.layout!.dy,
        assets,
        result,
        quotes,
        null,
        run,
        pending: capture.inventoryPositions == null
            ? result.pending.length
            : capture.inventoryPositions! - result.stackSizes.length,
      );
    } catch (error, stack) {
      if (!current()) return;
      _hide();
      diagnostics.error('offers-prices', error, stack);
      _retry = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  Future<void> _render(
    StashViewport viewport,
    StashTab tab,
    int dx,
    int dy,
    TradeAssets assets,
    StashRead result,
    Map<String, Quote> quotes,
    DivineRates? fx,
    int run, {
    required int pending,
    bool reprice = false,
  }) async {
    bool current() => _revision == run && _league == league();
    try {
      if (fx == null &&
          ((_minimum > 0 && _currency != _minimumCurrency) ||
              (tab == StashTab.inventory &&
                  result.counts.keys.any(
                    (id) =>
                        id != _currency &&
                        const {'divine', 'exalted', 'chaos'}.contains(id),
                  )) ||
              quotes.values.any((q) => q.currency != _currency))) {
        try {
          fx = await rates();
        } on Exception {
          // Direct quotes remain usable without a conversion rate.
        }
      }
      if (!current()) return;
      final rows = priceOffers(
        result,
        quotes,
        fx,
        _currency,
        _minimum,
        minimumCurrency: _minimumCurrency,
      );
      final missing =
          rows.any((row) => row.value == null) ||
          (_minimum > 0 && _currency != _minimumCurrency && fx == null);
      final retry = DateTime.now().add(
        missing ? const Duration(minutes: 2) : const Duration(hours: 4),
      );
      if (!reprice || _retry == null || retry.isBefore(_retry!)) _retry = retry;
      final OfferPrices page = (
        viewport: viewport,
        tab: tab,
        assets: assets,
        rows: rows,
        dx: dx,
        dy: dy,
        currency: _currency,
        minimum: _minimum,
        minimumCurrency: _minimumCurrency,
        stale: quotes.values.any((q) => q.stale) || fx?.stale == true,
        pending: pending,
      );
      final next = (read: result, quotes: quotes, fx: fx);
      final old = _shown;
      if (old != null &&
          _reportStatus.isEmpty &&
          old.tab == page.tab &&
          old.currency == page.currency &&
          old.dx == page.dx &&
          old.dy == page.dy &&
          old.stale == page.stale &&
          old.pending == page.pending &&
          listEquals(old.rows, page.rows)) {
        _priced = next;
        return;
      }
      if (!reprice) {
        ++_reportId;
        _reportStatus = '';
      }
      await paint(page, current);
      if (current()) {
        _shown = page;
        _priced = next;
      }
    } catch (error, stack) {
      if (!current()) return;
      _hide();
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
