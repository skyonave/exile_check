import 'dart:async';
import 'package:flutter/foundation.dart';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../services/diagnostics.dart';
import 'scanner.dart';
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
  }) : _assets = assets;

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
  bool get enabled => _enabled;
  int _revision = 0;
  Timer? _timer;
  ScanPage? _page;
  String? _lastLeague;
  DateTime? _retry;
  int priced = 0;

  void configure(bool enabled, String unit) {
    if (_enabled == enabled && currency == unit) return;
    _enabled = enabled;
    currency = unit;
    _timer?.cancel();
    _reset();
    status = enabled ? ExpeditionStatus.waiting : ExpeditionStatus.off;
    _event(enabled ? 'enabled $unit' : 'off');
    notifyListeners();
    if (enabled) unawaited(_poll());
  }

  void _reset() {
    ++_revision;
    _retry = null;
    if (_page != null) unawaited(clear());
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
    if (_lastLeague != league() ||
        (_retry?.isBefore(DateTime.now()) ?? false)) {
      _reset();
      _lastLeague = league();
    }
    final run = _revision;
    try {
      final result = await scan(_page?.hash ?? 0);
      if (!_enabled || _revision != run) return;
      if (result == null || result.data.isEmpty) {
        _event(result == null ? 'waiting for game' : 'frame without rows');
        _reset();
        // Keep the last result visible in settings after the game loses focus.
        if (status == ExpeditionStatus.reading ||
            (status == ExpeditionStatus.noFrame && result != null)) {
          _status(ExpeditionStatus.waiting);
        }
      } else if (result.data != 'same') {
        _reset();
        final page = _page = parsePage(result, _reader);
        final rows = '\n'.allMatches(result.data).length;
        _event('rows=$rows matched=${page.lines.length}');
        if (page.lines.isEmpty) {
          _status(ExpeditionStatus.unknown);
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
          ExpeditionStatus.error || ExpeditionStatus.noOcr => 5000,
          ExpeditionStatus.noFrame => 1500,
          _ => _page == null ? 750 : 420,
        };
        _timer = Timer(Duration(milliseconds: delay), _poll);
      }
    }
  }

  Future<void> _price(ScanPage page, int run) async {
    bool current() => _enabled && _revision == run && _lastLeague == league();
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
        _event('no quotes');
        _status(ExpeditionStatus.noPrices);
        return;
      }
      await present(page, tags, currency, current);
      if (current()) {
        priced = tags.length;
        _event('displayed=$priced/${page.lines.length}');
        _status(ExpeditionStatus.priced);
      }
    } catch (error, stack) {
      if (!current()) return;
      diagnostics.error('expedition-price', error, stack);
      _status(ExpeditionStatus.error);
      _retry = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  @override
  void dispose() {
    _enabled = false;
    _timer?.cancel();
    _reset();
    super.dispose();
  }
}
