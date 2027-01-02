import 'dart:async';
import 'package:flutter/foundation.dart';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../services/bug_report.dart';
import '../services/diagnostics.dart';
import '../services/report_image.dart';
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
    required this.showReport,
    required this.hideReport,
    required this.league,
    this.log,
    OcrSetup? ocr,
  }) : _assets = assets,
       ocr = ocr ?? OcrSetup();

  final OcrSetup ocr;
  final TradeAssets _assets;
  late final _reader = RewardReader(_assets);
  final Future<BookScan?> Function(int previous) scan;
  final Future<void> Function(
    ScanPage page,
    int? viewportWidth,
    int id,
    String status,
    bool Function() current,
  )
  showReport;
  final Future<void> Function() hideReport;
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
  // Keep the last result and bounded crop when opening settings drops focus.
  ReportCrop? _crop;
  ReportCrop? get reportCrop => _lastLeague == league() ? _crop : null;
  Map<String, Object>? _recognition;
  Map<String, Object>? get recognition =>
      _lastLeague == league() ? _recognition : null;
  String _reportStatus = '';
  DateTime? _blockedUntil;
  bool _buttonFailed = false;

  void _forget() {
    _recognition = null;
    _crop = null;
  }

  Future<void> _button(int id, String value) async {
    final page = _page;
    if (page == null || _revision != id || _lastLeague != league()) return;
    _reportStatus = value;
    if (_missedRows) return;
    bool current() =>
        !_missedRows &&
        _revision == id &&
        _reportStatus == value &&
        _lastLeague == league();
    try {
      await showReport(
        page,
        _crop?.geometry['viewportWidth'],
        id,
        value,
        current,
      );
      if (current()) _buttonFailed = false;
    } catch (error, stack) {
      if (!current()) return;
      if (!_buttonFailed) diagnostics.error('book-button', error, stack);
      _buttonFailed = true;
    }
  }

  Future<void> report(
    int id,
    bool en, {
    Future<ReportReceipt> Function(BugReport, bool) send = sendBugReport,
    Diagnostics? journal,
  }) async {
    final data = recognition, crop = reportCrop;
    if (_page == null ||
        _missedRows ||
        id != _revision ||
        data == null ||
        _reportStatus == 'sending' ||
        _reportStatus.startsWith('EC-')) {
      return;
    }
    if (_blockedUntil?.isAfter(DateTime.now()) ?? false) {
      return _button(id, 'limited');
    }
    final report = BugReport(
      'expedition',
      'Expedition; status=${status.name}; rows=${data['rows']}; matched=${data['matched']}; priced=$priced',
      league: _lastLeague,
      error: partial
          ? 'partial'
          : switch (status) {
              ExpeditionStatus.priced || ExpeditionStatus.reading => null,
              _ => status.name,
            },
      recognition: {...data, 'status': status.name, 'displayed': priced},
    );
    unawaited(_button(id, 'sending'));
    try {
      final ready = await prepareReport(
        report,
        crop?.image,
        'rewards',
        journal: journal,
      );
      final receipt = await send(ready, en);
      await _button(id, 'EC-${receipt.id.substring(0, 8)}');
    } on ReportLimit catch (e) {
      _blockedUntil = DateTime.now().add(e.delay);
      await _button(id, 'limited');
    } on Exception {
      await _button(id, 'failed');
    }
  }

  bool get partial =>
      status == ExpeditionStatus.priced &&
      _recognition != null &&
      ((_recognition!['unmatched'] as int) > 0 ||
          priced < (_recognition!['matched'] as int));

  void configure(bool enabled, String unit) {
    if (_enabled == enabled && currency == unit) return;
    if (enabled && !_enabled) unawaited(ocr.check());
    _enabled = enabled;
    _forget();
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
    _reportStatus = '';
    _buttonFailed = false;
    if (_page != null && !keepOverlay) {
      unawaited(clear());
      unawaited(hideReport());
    }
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
      _forget();
      _reset();
      _lastLeague = league();
    }
    final run = _revision;
    try {
      final refresh = _retry?.isBefore(DateTime.now()) ?? false;
      final book = await scan(refresh ? 0 : _page?.hash ?? 0);
      final result = book?.scan;
      if (!_enabled || _revision != run) return;
      // A single unreadable OCR frame during hover isn't a closed window.
      // Losing focus (null) still removes the labels immediately.
      if (result != null &&
          result.data.isEmpty &&
          result.window == _page?.window &&
          _page != null &&
          !_missedRows) {
        _missedRows = true;
        // Price labels can tolerate one missed frame. A stale clickable
        // target over gameplay must disappear on the first miss.
        unawaited(hideReport());
        return;
      }
      final restoreButton = _missedRows;
      _missedRows = false;
      if (result == null || result.data.isEmpty) {
        _event(result == null ? 'waiting for game' : 'frame without rows');
        if (result != null) _forget();
        _reset();
        // Keep the last result visible in settings after the game loses focus.
        if (status == ExpeditionStatus.reading ||
            (status == ExpeditionStatus.noFrame && result != null)) {
          _status(ExpeditionStatus.waiting);
        }
      } else if (result.data == 'same') {
        if (restoreButton || _buttonFailed) {
          unawaited(_button(_revision, _reportStatus));
        }
      } else {
        final missing = result.data.startsWith('missing ');
        if (!missing && status == ExpeditionStatus.noOcr) {
          unawaited(ocr.check());
        }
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
        priced = 0;
        _crop = book!.crop;
        final rows = '\n'.allMatches(result.data).length;
        _recognition = {
          'source': 'expedition',
          'currency': currency,
          'crop': ?_crop?.geometry,
          'rowY': [
            for (final row in result.data.split('\n').skip(1))
              int.parse(row.split('\t').first),
          ],
          'height': page.height,
          'edge': page.edge,
          'rows': rows,
          'matched': page.lines.length,
          'skippedGems': page.skippedGems,
          'verisiumPiles': page.verisiumPiles,
          'unmatched':
              (rows - page.lines.length - page.skippedGems - page.verisiumPiles)
                  .clamp(
                    0,
                    rows,
                  ),
          'lines': [
            for (final row in page.lines)
              {
                'y': row.y,
                'rewards': [
                  for (final reward in row.rewards)
                    {'id': reward.asset.id, 'count': reward.count},
                ],
              },
          ],
        };
        _event('rows=$rows matched=${page.lines.length}');
        unawaited(_button(_revision, ''));
        if (missing) {
          ocr.unavailable();
          _status(ExpeditionStatus.noOcr);
        } else if (page.lines.isEmpty) {
          _status(
            page.skippedGems > 0 || page.verisiumPiles > 0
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
        _forget();
        _reset();
        _event('capture unavailable: ${error.reason}');
        _status(ExpeditionStatus.noFrame);
      }
    } on MissingOcr {
      if (_revision == run) {
        _forget();
        _reset();
        _event('OCR unavailable');
        ocr.unavailable();
        _status(ExpeditionStatus.noOcr);
      }
    } catch (error, stack) {
      if (_enabled && status != ExpeditionStatus.error) {
        _forget();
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
          ExpeditionStatus.noOcr => _page == null ? 5000 : 420,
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
      _recognition = {
        ..._recognition!,
        'quotes': [
          for (final asset in assets)
            if (quotes[asset.id] case final q?)
              {
                'id': asset.id,
                'value': q.value,
                'currency': q.currency,
                'stale': q.stale,
              }
            else
              {'id': asset.id, 'missing': true},
        ],
        'prices': [
          for (final tag in tags)
            {'y': tag.y, 'total': tag.total, 'stale': tag.stale},
        ],
      };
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
    _forget();
    ocr.dispose();
    _timer?.cancel();
    _reset();
    super.dispose();
  }
}
