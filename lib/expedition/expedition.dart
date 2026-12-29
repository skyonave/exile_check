import 'dart:async';
import 'package:flutter/foundation.dart';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../services/diagnostics.dart';
import 'scanner.dart';
import 'ocr.dart';
import 'rewards.dart';

enum ExpeditionStatus {
  off,
  waiting,
  reading,
  priced,
  unknown,
  noPrices,
  noOcr,
  noFrame,
  priceError,
  displayError,
  error,
}

typedef Present =
    Future<void> Function(
      ScanPage page,
      List<PriceTag> tags,
      String currency,
      bool Function() current,
    );

class Expedition extends ChangeNotifier {
  Expedition({
    required TradeAssets assets,
    required this.scan,
    required this.quote,
    required this.rates,
    required this.present,
    required this.clear,
    required this.league,
    this.log,
    OcrSetup? ocr,
  }) : _assets = assets,
       ocr = ocr ?? OcrSetup();

  final OcrSetup ocr;
  final TradeAssets _assets;
  late final _reader = RewardReader(_assets);
  final Future<Scan?> Function(int previous) scan;
  final Future<Map<String, Quote>> Function(Iterable<TradeAsset>) quote;
  final Future<DivineRates> Function() rates;
  final Future<void> Function() clear;
  final Present present;
  final String Function() league;
  final void Function(String)? log;
  String? _lastEvent;

  void _event(String message) {
    if (message == _lastEvent) return;
    _lastEvent = message;
    log?.call('expedition $message');
  }

  ExpeditionStatus status = ExpeditionStatus.off;
  String currency = 'exalted';
  bool _enabled = false, _polling = false;
  bool _missedRows = false;
  bool get enabled => _enabled;
  int _revision = 0;
  Timer? _timer;
  ScanPage? _page;
  String? _lastLeague;
  DateTime? _retry;
  int priced = 0;

  void configure(bool enabled, String unit) {
    if (_enabled == enabled && currency == unit) return;
    if (enabled && !_enabled) unawaited(ocr.check());
    _enabled = enabled;
    currency = unit;
    _timer?.cancel();
    _reset();
    status = enabled ? ExpeditionStatus.waiting : ExpeditionStatus.off;
    _event(enabled ? 'enabled $unit' : 'off');
    notifyListeners();
    if (enabled) unawaited(_poll());
  }

  Future<void> installOcr(OcrLanguage language) async {
    if (!await ocr.add(language) || !_enabled) return;
    _timer?.cancel();
    _reset();
    _status(ExpeditionStatus.waiting);
    unawaited(_poll());
  }

  void _reset({bool keepOverlay = false}) {
    ++_revision;
    _missedRows = false;
    _retry = null;
    if (_page != null && !keepOverlay) unawaited(clear());
    _page = null;
  }

  void _status(ExpeditionStatus next) {
    if (next == status) return;
    status = next;
    notifyListeners();
  }

  Future<void> _poll() async {
    if (!_enabled || _polling) return;
    _polling = true;
    if (_lastLeague != league()) {
      _reset();
      _lastLeague = league();
    }
    final run = _revision;
    try {
      final refresh = _retry?.isBefore(DateTime.now()) ?? false;
      final result = await scan(refresh ? 0 : _page?.hash ?? 0);
      if (!_enabled || _revision != run) return;
      // A single unreadable OCR frame during hover isn't a closed window.
      // Losing focus (null) still removes the labels immediately.
      if (result != null &&
          result.data.isEmpty &&
          result.window == _page?.window &&
          status == ExpeditionStatus.priced &&
          !_missedRows) {
        _missedRows = true;
        return;
      }
      _missedRows = false;
      if (result == null || result.data.isEmpty) {
        _event(result == null ? 'waiting for game' : 'frame without rows');
        _reset();
        // Keep the last result visible in settings after the game loses focus.
        if (status == ExpeditionStatus.reading ||
            (status == ExpeditionStatus.noFrame && result != null)) {
          _status(ExpeditionStatus.waiting);
        }
      } else if (result.data != 'same') {
        if (status == ExpeditionStatus.noOcr) unawaited(ocr.check());
        final page = parsePage(result, _reader);
        final previous = _page;
        _reset(
          keepOverlay:
              page.lines.isNotEmpty &&
              previous != null &&
              previous.window == page.window &&
              previous.height == page.height &&
              previous.edge == page.edge &&
              previous.lines.length == page.lines.length &&
              page.lines.indexed.every(
                (entry) =>
                    (entry.$2.y - previous.lines[entry.$1].y).abs() <=
                    page.height ~/ 300,
              ),
        );
        _page = page;
        final rows = '\n'.allMatches(result.data).length;
        _event('rows=$rows matched=${page.lines.length}');
        if (page.lines.isEmpty) {
          priced = 0;
          _status(
            page.skippedGems > 0
                ? ExpeditionStatus.noPrices
                : ExpeditionStatus.unknown,
          );
        } else {
          _status(ExpeditionStatus.reading);
          unawaited(_price(page, _revision));
        }
      }
    } on MissingFrame catch (error) {
      if (_revision == run) {
        _reset();
        _event('capture unavailable: ${error.reason}');
        _status(ExpeditionStatus.noFrame);
      }
    } on MissingOcr {
      if (_revision == run) {
        _reset();
        _event('OCR unavailable');
        ocr.unavailable();
        _status(ExpeditionStatus.noOcr);
      }
    } catch (error, stack) {
      if (_enabled && status != ExpeditionStatus.error) {
        _reset();
        diagnostics.error('expedition-scan', error, stack);
        _status(ExpeditionStatus.error);
      }
    } finally {
      _polling = false;
      if (_enabled) {
        final delay = switch (status) {
          ExpeditionStatus.error ||
          ExpeditionStatus.priceError ||
          ExpeditionStatus.displayError ||
          ExpeditionStatus.noOcr => 5000,
          ExpeditionStatus.noFrame => 1500,
          _ => _page == null ? 750 : 420,
        };
        _timer = Timer(Duration(milliseconds: delay), _poll);
      }
    }
  }

  Future<void> _price(ScanPage page, int run) async {
    bool current() => _enabled && _revision == run && _lastLeague == league();
    var displaying = false;
    try {
      final assets = page.lines
          .expand((r) => r.rewards.map((e) => e.asset))
          .toSet();
      final quotes = await quote(assets);
      if (!current()) return;
      DivineRates? fx;
      if (quotes.values.any((q) => q.currency != currency)) {
        try {
          fx = await rates();
        } on Exception {
          // Still render direct quotes.
        }
      }
      if (!current()) return;
      final tags = priceRewards(page.lines, quotes, fx, currency);
      _retry = DateTime.now().add(
        tags.length == page.lines.length
            ? const Duration(hours: 4)
            : const Duration(minutes: 2),
      );
      if (tags.isEmpty) {
        unawaited(clear());
        _event('no quotes');
        _status(ExpeditionStatus.noPrices);
        return;
      }
      displaying = true;
      await present(page, tags, currency, current);
      if (current()) {
        priced = tags.length;
        _event('displayed=$priced/${page.lines.length}');
        _status(ExpeditionStatus.priced);
      }
    } catch (error, stack) {
      if (!current()) return;
      unawaited(clear());
      diagnostics.error(
        displaying ? 'expedition-display' : 'expedition-price',
        error,
        stack,
      );
      _status(
        displaying
            ? ExpeditionStatus.displayError
            : ExpeditionStatus.priceError,
      );
      _retry = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  @override
  void dispose() {
    _enabled = false;
    ocr.dispose();
    _timer?.cancel();
    _reset();
    super.dispose();
  }
}
