import 'dart:io';
import 'package:flutter/material.dart';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';
import '../parser/lexicon.dart' show keyOf;
import '../services/diagnostics.dart';
import '../services/bug_report.dart';
import '../services/report_image.dart';
import '../stash/scan_report.dart';
import 'report_bar.dart';
import '../stash/reader.dart';
import '../stash/scanner.dart';
import '../stash/summary.dart';
import 'desktop.dart';
import 'stash_editor.dart';
import 'ui.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xffaeb7c5);
const _line = Color(0xff292e37);
const _teal = Color(0xff88dac4);

class StashPanel extends StatefulWidget {
  const StashPanel({
    super.key,
    required this.onBack,
    required this.onDrag,
    required this.onClose,
    required this.file,
    required this.league,
    required this.scan,
    required this.rates,
    required this.quotes,
    required this.assets,
    this.highlight,
    this.scanRequests,
    this.takeReportCrop,
  });
  final Listenable? scanRequests;
  final ReportCrop? Function()? takeReportCrop;
  final void Function(List<StashSlot>, StashTab tab)? highlight;
  final VoidCallback onBack, onDrag, onClose;
  final File Function(StashTab tab) file;
  final String league;
  final TradeAssets assets;
  final Future<StashScan> Function() scan;
  final Future<DivineRates> Function() rates;
  final Future<Map<String, Quote>> Function(Iterable<TradeAsset>) quotes;
  @override
  State<StashPanel> createState() => _StashPanelState();
}

class _StashPanelState extends State<StashPanel> {
  final _saved = <StashTab, StashSnapshot>{};
  final _unsaved = <StashTab>{};
  StashTab _tab = StashTab.currency;
  StashSnapshot? get _snapshot => _saved[_tab];
  Map<String, Quote> _quotes = {};
  DivineRates? _rates;
  String _currency = 'divine';
  bool _reading = false, _pricing = false;
  StashError? _error;
  int _revision = 0;
  StashTab? _liveTab;
  ReportCrop? _crop;
  StashRead? _original;
  final _choices = <StashTab, Map<int, Map<String, dynamic>>>{};
  Object? _shown;
  bool _pinned = false;

  void _highlight(Object? target) {
    if (_pinned || _shown == target || target != null && _liveTab != _tab) {
      return;
    }
    final areas = switch (target) {
      Unresolved p => [p.area],
      String id => _snapshot?.read.positions[id] ?? const <StashSlot>[],
      _ => const <StashSlot>[],
    };
    _shown = target;
    widget.highlight?.call(areas, _tab);
  }

  Widget _hover(Object target, Widget child) => MouseRegion(
    key: ValueKey(target),
    onEnter: (_) => _highlight(target),
    onHover: (_) => _highlight(target),
    onExit: (_) {
      if (_shown == target) _highlight(null);
    },
    child: child,
  );

  @override
  void didUpdateWidget(StashPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scanRequests != widget.scanRequests) {
      oldWidget.scanRequests?.removeListener(_scan);
      widget.scanRequests?.addListener(_scan);
    }
  }

  @override
  void dispose() {
    widget.scanRequests?.removeListener(_scan);
    if (_shown != null) widget.highlight?.call(const [], _tab);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.scanRequests?.addListener(_scan);
    for (final tab in StashTab.values) {
      final saved = StashSnapshot.load(
        widget.file(tab),
        tab: tab,
        canonical: (id) => widget.assets.byId(id)?.id ?? id,
      );
      if (saved == null) continue;
      if (_snapshot == null || saved.time.isAfter(_snapshot!.time)) {
        _tab = tab;
      }
      _saved[tab] = saved;
    }
    if (_snapshot != null) _price();
  }

  void _view(StashTab tab) {
    if (_reading || _tab == tab || !_saved.containsKey(tab)) return;
    if (_editing != null) _cancelEdit();
    _highlight(null);
    setState(() {
      _tab = tab;
      _error = null;
      _quotes = {};
    });
    _price();
  }

  Future<void> _price() async {
    final revision = ++_revision;
    if (_snapshot!.read.counts.isEmpty) {
      _pricing = false;
      _quotes = {};
      _rates = null;
      return;
    }
    _pricing = true;
    final assets = _snapshot!.read.counts.keys
        .map(widget.assets.byId)
        .whereType<TradeAsset>();
    DivineRates? rates;
    Map<String, Quote> quotes = {};
    await Future.wait([
      () async {
        try {
          rates = await widget.rates();
        } on Exception catch (e, st) {
          diagnostics.error('stash-rates', e, st);
        }
      }(),
      () async {
        try {
          quotes = await widget.quotes(assets);
        } on Exception catch (e, st) {
          diagnostics.error('stash-quotes', e, st);
        }
      }(),
    ]);
    if (!mounted || revision != _revision) return;
    setState(() {
      _pricing = false;
      _quotes = quotes;
      _rates = rates;
    });
  }

  void _replace(StashSnapshot snapshot, {required StashTab tab}) {
    try {
      snapshot.save(widget.file(tab));
      _unsaved.remove(tab);
    } on IOException {
      _unsaved.add(tab);
    }
    setState(() {
      if (_tab != tab) _quotes = {};
      _tab = tab;
      _saved[tab] = snapshot;
      _error = null;
    });
    _price();
  }

  Future<void> _scan() async {
    if (_reading) return;
    if (_editing != null) _cancelEdit();
    _highlight(null);
    _liveTab = null;
    widget.takeReportCrop?.call();
    _crop = null;
    _original = null;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final result = await widget.scan();
      if (!mounted) return;
      _liveTab = result.tab;
      _crop = widget.takeReportCrop?.call();
      _original = result.read;
      _choices.remove(result.tab);
      _replace(StashSnapshot(DateTime.now(), result.read), tab: result.tab);
    } on StashError catch (e) {
      _crop = widget.takeReportCrop?.call();
      _error = e;
    } catch (e, st) {
      diagnostics.error('stash', e, st);
      _error = StashError.failed;
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  String _name(String id) {
    final asset = widget.assets.byId(id);
    return asset == null ? id : context.tr(asset.ru, asset.en);
  }

  Widget _icon(String id) {
    final asset = widget.assets.byId(id);
    if (asset == null) return const SizedBox(width: 24);
    return Image.asset(
      asset.asset,
      width: 24,
      height: 24,
      errorBuilder: (_, _, _) => const SizedBox.square(dimension: 24),
    );
  }

  String _location(Unresolved slot) {
    final t = context.tr;
    final index = slot.slot;
    if (_tab.grid) {
      return t(
        'Ряд ${index ~/ _tab.cells + 1}, столбец ${index % _tab.cells + 1}',
        'Row ${index ~/ _tab.cells + 1}, column ${index % _tab.cells + 1}',
      );
    }
    final free = index - slots.length + 14;
    if (_tab == StashTab.currency && free >= 0) {
      return t(
        'Внизу · ряд ${free ~/ 7 + 1}, ячейка ${free % 7 + 1}',
        'Bottom · row ${free ~/ 7 + 1}, slot ${free % 7 + 1}',
      );
    }
    return t('Ячейка ${index + 1}', 'Slot ${index + 1}');
  }

  Widget _reviewRow(Unresolved p) {
    final t = context.tr;
    final location = _location(p);
    final active = _editing?.slot == p;
    return _hover(
      p,
      DeskButton(
        Row(
          children: [
            const Icon(Icons.gps_fixed, size: 16, color: _gold),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.candidates.length == 1
                    ? '${_name(p.candidates.first)}  ·  $location'
                    : location,
                style: active ? const TextStyle(color: _gold) : null,
              ),
            ),
            if (p.count != null) Text('× ${p.count}     '),
            Text(
              p.candidates.isEmpty
                  ? t('Выбрать ›', 'Select ›')
                  : t('Уточнить ›', 'Review ›'),
              style: const TextStyle(color: _gold),
            ),
          ],
        ),
        () => _edit(p.candidates, p.count, slot: p),
      ),
    );
  }

  ({List<String> choices, int? count, Unresolved? slot})? _editing;

  void _edit(List<String> choices, int? count, {Unresolved? slot}) {
    if (_reading) return;
    _pinned = false;
    _highlight(slot ?? choices.single);
    _pinned = true;
    // Include all lookalikes, including when opening an older saved scan.
    final options = {
      ...choices,
      if (slot != null && choices.any((id) => id.startsWith('bloodvial-of-')))
        for (final a in widget.assets.all)
          if (a.id.startsWith('bloodvial-of-')) a.id,
    }.toList();
    if (slot != null) {
      (_choices[_tab] ??= {})[slot.slot] = {
        'slot': slot.slot,
        'suggested': options,
        'count': slot.count,
        'candidates': slot.candidates,
      };
    }
    setState(() => _editing = (choices: options, count: count, slot: slot));
  }

  List<String> _search(String text) {
    final query = keyOf(text);
    return [
      for (final a in widget.assets.all)
        if (a.group != 'Base' &&
            a.group != 'Waystones' &&
            (_tab.grid || a.uniqueBase == null) &&
            (keyOf(a.ru).contains(query) || keyOf(a.en).contains(query)))
          a.id,
    ];
  }

  void _cancelEdit() {
    _pinned = false;
    _highlight(null);
    setState(() => _editing = null);
  }

  Widget _editor() {
    final edit = _editing!;
    return StashEditor(
      key: ObjectKey(edit.choices),
      choices: edit.choices,
      search: _search,
      count: edit.count,
      slot: edit.slot,
      location: edit.slot == null ? null : _location(edit.slot!),
      name: _name,
      icon: _icon,
      tab: _tab,
      onCancel: _cancelEdit,
      onChoose: (id) {
        if (edit.slot case final slot?) {
          final review = _choices[_tab]![slot.slot]!;
          if (id == null) {
            review.remove('picked');
          } else {
            review['picked'] = id;
          }
        }
      },
      onSave: (id, n) {
        if (edit.slot case final slot?) {
          _choices[_tab]![slot.slot]!.addAll({'selected': id, 'quantity': n});
        }
        _cancelEdit();
        _replace(_snapshot!.correct(id, n, slot: edit.slot), tab: _tab);
      },
    );
  }

  String _timestamp(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(time.day)}.${two(time.month)}  ${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final snapshot = _snapshot;
    final titles = {for (final tab in _saved.keys) tab: t(tab.ru, tab.en)};
    final counts = snapshot?.read.counts ?? const <String, int>{};
    final summary = StashSummary(
      _tab.grid
          ? {
              for (final e in counts.entries)
                if (_quotes.containsKey(e.key) ||
                    _rates?.perDiv.containsKey(e.key) == true)
                  e.key: e.value,
            }
          : counts,
      _quotes,
      _rates,
      _currency,
    );
    final pending = snapshot?.read.pending ?? [];
    final missing = summary.missing + counts.length - summary.rows.length;
    final stale = _rates?.stale == true || _quotes.values.any((q) => q.stale);
    final error = switch (_error) {
      StashError.game => t(
        'Вернись в PoE 2 и повтори сканирование',
        'Return to PoE 2 and scan again',
      ),
      StashError.frame => t(
        'Нет кадра игры. Попробуй оконный режим без рамки',
        'No game image. Try borderless windowed mode',
      ),
      StashError.artwork => t(
        'Не удалось загрузить иконки. Перезапусти Exile Check.',
        'Could not load item icons. Restart Exile Check.',
      ),
      StashError.failed => t(
        'Ошибка сканирования. Повтори попытку.',
        'Scan failed. Try again.',
      ),
      StashError.tooltip => t(
        'Убери курсор с предмета и повтори сканирование',
        'Move the cursor off the item and scan again',
      ),
      StashError.tab => t(
        'Вкладка не распознана. Открой тайник, торговца или дары ритуала и убери подсказки с ячеек.',
        'Tab not recognized. Open the stash, a vendor or Ritual Favours and move tooltips off the slots.',
      ),
      null => null,
    };
    final status = [
      if (_unsaved.contains(_tab)) t('Не сохранено', 'Not saved'),
      if (_pricing)
        t('Обновляю цены…', 'Pricing…')
      else ...[
        if (stale) t('Курсы устарели', 'Stale rates'),
        if (missing > 0) t('Без цены · $missing', 'Unpriced · $missing'),
      ],
      if (pending.isNotEmpty)
        t('Пропущено · ${pending.length}', 'Skipped · ${pending.length}'),
    ];
    final issue =
        error != null ||
        pending.isNotEmpty ||
        _editing != null ||
        (_choices[_tab]?.isNotEmpty ?? false) ||
        (!_pricing && missing > 0);
    final crop = (_tab == _liveTab || error != null) && !_reading
        ? _crop
        : null;
    final report = ReportBar(
      key: ValueKey((_tab, snapshot, _error, _reading, _editing?.slot?.slot)),
      urgent: issue,
      panel:
          _editing == null && (_error == null || snapshot == null) && !_reading,
      crop: crop,
      details: t(
        'результат сканирования, ячейки, варианты и выбор',
        'scan result, slots, candidates and selections',
      ),
      report: () {
        if (_error != null || _reading || snapshot == null) {
          return BugReport(
            'stash',
            _reading ? 'Scan in progress' : 'No current scan',
            error: _error?.name,
            league: widget.league,
            recognition: crop == null
                ? null
                : {
                    'grid': crop.geometry,
                    'decisions': crop.decisions,
                    'source': 'failed',
                  },
          );
        }
        return BugReport(
          switch (_tab) {
            StashTab.favours => 'ritual',
            StashTab.vendor => 'vendor',
            _ => 'stash',
          },
          [
            _tab == _liveTab ? 'Live scan' : 'Saved scan',
            'types=${counts.length}',
            'pending=${pending.length}',
            if (pending.isNotEmpty)
              'slots=${pending.take(32).map((p) => p.slot).join(",")}',
            if (_pricing) 'pricing' else 'unpriced=$missing',
            if (stale) 'stale',
          ].join('; '),
          tab: _tab.name,
          league: widget.league,
          recognition: {
            ...recognitionData(
              _tab == _liveTab ? _original! : snapshot.read,
              crop,
            ),
            if (_choices[_tab] case final reviews?)
              'reviewed': [
                for (final row in reviews.values) {...row},
              ],
            'activeSlot': ?_editing?.slot?.slot,
            'currentCounts': counts,
            'currency': _currency,
            if (!_pricing)
              'prices': {for (final row in summary.rows) row.id: row.unit},
            'scanTime': snapshot.time.toUtc().toIso8601String(),
            'source': _tab == _liveTab ? 'live' : 'saved',
          },
        );
      },
    );
    final panel = Material(
      color: const Color(0xff14171d),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: Color(0xff535965)),
      ),
      child: Column(
        children: [
          Container(
            color: const Color(0xff202328),
            height: 40,
            child: Row(
              children: [
                DeskButton(
                  const Icon(Icons.arrow_back, size: 19),
                  _reading ? null : widget.onBack,
                  tip: t('Меню', 'Menu'),
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => widget.onDrag(),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _saved.length > 1 && !_reading
                          ? DeskMenu(
                              _tab,
                              titles,
                              _view,
                              tip: t('Сохранённые сканы', 'Saved scans'),
                            )
                          : Text(
                              snapshot == null
                                  ? t('Сканирование', 'Scanning')
                                  : titles[_tab]!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                    ),
                  ),
                ),
                DeskButton(
                  Text(
                    _reading
                        ? t('Читаю…', 'Reading…')
                        : t('Сканировать', 'Scan'),
                    style: const TextStyle(
                      color: _gold,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _reading ? null : _scan,
                ),
                DeskButton(
                  const Icon(Icons.close, size: 20),
                  _reading ? null : widget.onClose,
                ),
              ],
            ),
          ),
          if (error != null && _editing == null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                error,
                style: const TextStyle(color: Color(0xffffb598)),
              ),
            ),
          if (error != null) report,
          if (snapshot == null)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    t(
                      'Открой тайник, «Купить / продать» или дары ритуала и нажми «Сканировать».\n\nРезультаты сохраняются отдельно.',
                      'Open the stash, Buy / Sell or Ritual Favours and click Scan.\n\nResults are saved separately.',
                    ),
                    style: const TextStyle(
                      fontSize: 16,
                      color: _muted,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            )
          else ...[
            if (_editing != null)
              _editor()
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 10, 6, 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error == null
                                ? t(
                                    'Оценка · ${summary.items} шт.',
                                    'Estimated · ${summary.items} items',
                                  )
                                : t(
                                    'Прошлый скан · ${summary.items} шт.',
                                    'Previous scan · ${summary.items} items',
                                  ),
                            style: const TextStyle(color: _muted),
                          ),
                          Money(
                            _currency,
                            summary.total == null
                                ? '—'
                                : '≈ ${context.price(summary.total!)}',
                            size: 30,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _gold,
                              fontSize: 24,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        DeskMenu(
                          _currency,
                          {
                            'divine': t('Диваны', 'Divine'),
                            'exalted': t('Экзальты', 'Exalted'),
                            'chaos': t('Хаосы', 'Chaos'),
                          },
                          (v) => setState(() => _currency = v),
                          icon: _icon,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 11),
                          child: Text(
                            _timestamp(snapshot.time),
                            style: const TextStyle(color: _muted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    status.join('    '),
                    style: const TextStyle(color: _gold, fontSize: 13),
                  ),
                ),
            ],
            if (issue && error == null) report,
            Container(
              color: const Color(0xff222932),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 5,
              ),
              child: DefaultTextStyle(
                style: const TextStyle(color: _muted, fontSize: 13),
                child: _columns(
                  Text(
                    t('Предмет', 'Item'),
                  ),
                  t('Кол-во', 'Qty'),
                  t('За штуку', 'Each'),
                  t('Сумма', 'Value'),
                ),
              ),
            ),
            Expanded(
              child: summary.rows.isEmpty && pending.isEmpty
                  ? Center(
                      child: Text(
                        _pricing
                            ? t('Получаю цены…', 'Loading prices…')
                            : t(
                                'Предметов с оценкой poe.ninja не найдено',
                                'No items with poe.ninja estimates found',
                              ),
                        style: const TextStyle(color: _muted),
                      ),
                    )
                  : NotificationListener<ScrollStartNotification>(
                      onNotification: (_) {
                        _highlight(null);
                        return false;
                      },
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        itemCount: pending.length + summary.rows.length,
                        itemBuilder: (ctx, i) {
                          if (i < pending.length) {
                            final p = pending[i];
                            return _reviewRow(p);
                          }
                          final row = summary.rows[i - pending.length];
                          return _hover(
                            row.id,
                            InkWell(
                              hoverColor: _line,
                              onTap: () => _edit([row.id], row.quantity),
                              child: Container(
                                height: 35,
                                decoration: const BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(color: _line),
                                  ),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: _columns(
                                  Row(
                                    children: [
                                      _icon(row.id),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Tooltip(
                                          message: _name(row.id),
                                          child: Text(
                                            _name(row.id),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  row.quantity.toString(),
                                  row.unit == null
                                      ? '—'
                                      : context.fmt(row.unit!),
                                  row.value == null
                                      ? '—'
                                      : context.price(row.value!),
                                  highlight: true,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
          if (!issue || (snapshot == null && error == null)) report,
        ],
      ),
    );
    return ReportSurface(child: panel);
  }

  Widget _columns(
    Widget name,
    String qty,
    String unit,
    String value, {
    bool highlight = false,
  }) => Row(
    children: [
      Expanded(flex: 48, child: name),
      for (final (text, flex, color) in [
        (qty, 13, null),
        (unit, 18, _muted),
        (value, 21, _teal),
      ])
        Expanded(
          flex: flex,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                text,
                style: TextStyle(
                  color: highlight ? color : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
