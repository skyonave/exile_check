import 'dart:async';
import 'dart:io';
import 'divine_rate.dart';
import 'desktop.dart';
import 'overlay_layout.dart';
import 'ui.dart';
import 'package:flutter/material.dart';
import '../market/filters.dart';
import '../market/categories.dart';
import '../market/market.dart';
import '../market/market_http.dart';
import '../market/ninja.dart';
import '../market/price_check.dart';
import '../market/trade.dart';
import '../parser/item.dart';
import '../services/browser.dart';
import '../services/bug_report.dart';
import 'report_bar.dart';
import '../services/update_controller.dart';
import 'item_visuals.dart';
import 'listings.dart';
import 'trade_filters.dart';
import 'update_button.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xffa3abb9);
const _panel = Color(0xff202328);

class ItemScreen extends StatefulWidget {
  const ItemScreen({
    super.key,
    required this.check,
    this.layout,
    this.onMenu,
    this.onLeague,
    this.menuTip,
    this.updates,
    this.resume,
    this.onTradeOpen,
    required this.market,
    this.artwork,
    this.uniqueArtwork,
    this.copyFailed = false,
    this.currency = 'exalted',
    this.onCurrency,
    this.display = '',
    this.onDisplay,
    this.hotkey = 'Ctrl + Ё',
    this.onBind,
    this.onChat,
    this.recording = false,
    required this.error,
    required this.onClose,
    required this.onPaste,
    required this.onDrag,
  });
  final PriceCheck? check;
  final OverlayLayout? layout;
  final VoidCallback? onMenu;
  final VoidCallback? onLeague;
  final String? menuTip;
  final UpdateController? updates;
  final Map<String, dynamic>? resume;
  final ValueChanged<bool>? onTradeOpen;
  final bool copyFailed;
  final String currency, display, hotkey;
  final VoidCallback? onBind, onChat;
  final ValueChanged<String>? onDisplay;
  final bool recording;
  final ValueChanged<String>? onCurrency;
  final Market market;
  final Future<Uri?>? artwork;
  final Future<Uri?> Function(PriceCheck)? uniqueArtwork;
  final String? error;
  final VoidCallback onClose, onPaste, onDrag;

  @override
  State<ItemScreen> createState() => ItemScreenState();
}

class ItemScreenState extends State<ItemScreen> {
  List<Criterion> _filters = [];
  List<String> _leagues = [];
  List<String>? _names;
  final _uniqueIcons = <String, Future<Uri?>>{};
  String? _uniqueName;
  bool get _hiddenName => widget.check?.item.needsUniqueChoice ?? false;
  bool get _choosing =>
      _hiddenName && !(_names?.contains(_uniqueName) ?? false);
  bool _busy = false;
  late String _display;
  Identification _identification = Identification.identified;
  bool get _unique => widget.check?.item.rarity == Rarity.unique;
  List<Criterion> get _visible =>
      _filters.where((f) => f.visibleFor(_identification)).toList();
  Future<Quote?>? _quote;
  Results? _results;
  MarketError? _error;
  MarketError? _pageError;
  int _revision = 0;
  final _reportSurface = GlobalKey();
  Market get market => widget.market;
  int get _count => _visible.where((f) => f.enabled).length;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(ItemScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.check != oldWidget.check) _init();
  }

  Timer? _hover;
  Timer? _retryTimer;
  MarketPause? _cooldown;
  bool _exactBase = false;
  bool get _baseItem =>
      widget.check?.item.isWombgift == true ||
      widget.check?.item.rarity == Rarity.normal ||
      widget.check?.item.rarity == Rarity.magic;
  late Corruption _corruption;
  late Future<DivineRates> _rates;

  bool get _ready =>
      widget.check != null &&
      !widget.check!.ninjaOnly &&
      !_choosing &&
      !_busy &&
      _cooldown == null &&
      !widget.recording &&
      (_unique ||
          widget.check!.item.isGem ||
          widget.check!.item.isTablet ||
          (_baseItem && _exactBase) ||
          _count > 0 ||
          _identification == Identification.unidentified);

  @override
  void dispose() {
    _hover?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }

  void _ninja(PriceCheck check) {
    _rates = market.rates()..ignore();
    _quote =
        check.exchange ||
            (check.item.rarity == Rarity.unique &&
                !check.item.needsUniqueChoice)
        ? (market.quote(check)..ignore())
        : null;
  }

  Future<void> _init() async {
    _hover?.cancel();
    ++_revision;
    _results = null;
    _pageError = null;
    _error = null;
    _quote = null;
    _leagues = [];
    _uniqueName = null;
    _uniqueIcons.clear();
    _names = null;
    _busy = false;
    _display = widget.display;
    final check = widget.check;
    if (check == null) return;
    _corruption = Corruption.of(check.item);
    _identification =
        _hiddenName || check.item.flags.contains(ItemFlag.unidentified)
        ? Identification.unidentified
        : Identification.identified;
    final category = tradeCategory(check.item) ?? '';
    _exactBase =
        !check.item.isWaystone &&
        (_baseItem || check.item.isTablet || category.isEmpty);
    _filters = check.ninjaOnly ? [] : Criterion.forSearch(check.item);
    if (widget.resume case final saved?) _restore(saved);
    if (_hiddenName) unawaited(_lookupNames(check));
    final initial = market.league;
    _leagues = [initial];
    _ninja(check);

    final leagues = await market.leagues();
    if (!mounted || widget.check != check) return;
    setState(() => _leagues = leagues);
    if (initial != market.league) _leagueChanged();
  }

  Map<String, dynamic>? snapshot() {
    final check = widget.check;
    if (check == null) return null;
    return {
      'item': check.item.raw,
      'exactBase': _exactBase,
      'corruption': _corruption.name,
      'identification': _identification.name,
      'unique': _uniqueName,
      'filters': [
        for (final f in _filters)
          {
            'label': f.label,
            'id': f.id,
            'enabled': f.enabled,
            'bounds': [
              for (final p in f.parts) [p.min, p.max],
            ],
          },
      ],
    };
  }

  void _restore(Map<String, dynamic> saved) {
    _exactBase = saved['exactBase'] == true && !widget.check!.item.isWaystone;
    _corruption =
        Corruption.values
            .where((v) => v.name == saved['corruption'])
            .firstOrNull ??
        _corruption;
    _identification =
        Identification.values
            .where((v) => v.name == saved['identification'])
            .firstOrNull ??
        _identification;
    if (saved['unique'] case final String name) _uniqueName = name;
    if (saved['filters'] case final List filters) {
      for (final (i, f) in _filters.indexed) {
        if (i >= filters.length) break;
        final row = filters[i];
        if (row is! Map || row['label'] != f.label) continue;
        final source = f.sourceChoices
            .where((v) => v.name == row['id'])
            .firstOrNull;
        if (source != null) f.setSource(source, true);
        if (row['id'] == 'explicit' && f.sourceChoices.isNotEmpty) {
          f.setSource(f.sourceChoices.first, false);
        }
        if (row['id'] != f.id) continue;
        f.enabled = row['enabled'] == true;
        if (row['bounds'] case final List bounds) {
          for (final (j, p) in f.parts.indexed) {
            if (j >= bounds.length) break;
            if (bounds[j] case [String low, String high]) {
              p.min = low;
              p.max = high;
            }
          }
        }
      }
    }
  }

  Future<void> _lookupNames(PriceCheck check) async {
    try {
      final names = await market.uniqueNames(check);
      if (!mounted || check != widget.check) return;
      setState(() {
        _names = names;
        if (!names.contains(_uniqueName)) _uniqueName = names.singleOrNull;
      });
    } on Exception {
      if (mounted && check == widget.check) setState(() => _names = []);
    }
  }

  Future<Uri?>? _choiceArtwork(String name) {
    final load = widget.uniqueArtwork;
    final check = widget.check;
    if (load == null || check == null) return null;
    return _uniqueIcons.putIfAbsent(
      name,
      () => load(check.selectUnique(name)),
    );
  }

  Widget _choiceIcon(String name) => SizedBox.square(
    dimension: 32,
    child: FutureBuilder<Uri?>(
      future: _choiceArtwork(name),
      builder: (context, snapshot) {
        const fallback = Icon(Icons.diamond_outlined, color: _gold, size: 18);
        final uri = snapshot.data;
        if (uri == null) return fallback;
        return Image(
          image: uri.isScheme('file')
              ? FileImage(File.fromUri(uri))
              : NetworkImage(uri.toString()),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => fallback,
        );
      },
    ),
  );

  void _selectUnique(String name) {
    _uniqueName = name;
    _edit();
  }

  Widget _uniquePicker() {
    final names = _names;
    if (names == null) return const LinearProgressIndicator(minHeight: 2);
    if (names.isEmpty) {
      return DeskButton(
        Text(
          context.tr(
            'Обновить список уникальных предметов',
            'Reload unique items',
          ),
        ),
        () {
          setState(() => _names = null);
          unawaited(_lookupNames(widget.check!));
        },
      );
    }
    if (_choosing) {
      return Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          itemCount: names.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  context.tr(
                    'Выбери уникальный предмет',
                    'Choose a unique item',
                  ),
                  style: const TextStyle(fontSize: 15, color: _muted),
                ),
              );
            }
            final name = names[i - 1];
            return Material(
              color: i.isOdd ? _panel : const Color(0xff191d23),
              child: InkWell(
                onTap: () => _selectUnique(name),
                hoverColor: const Color(0xff353b43),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      _choiceIcon(name),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          name,
                          style: const TextStyle(
                            fontSize: 16,
                            color: Color(0xffed9759),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: _muted, size: 18),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    }
    if (names.length == 1) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          names.single,
          style: const TextStyle(color: _gold, fontSize: 16),
        ),
      );
    }
    return DeskMenu<String>(
      _uniqueName ?? '',
      {for (final n in names) n: n},
      _selectUnique,
      icon: _choiceIcon,
    );
  }

  void _hoverSearch() {
    if ((_hover?.isActive ?? false) ||
        !_ready ||
        _results != null ||
        _error != null) {
      return;
    }
    _hover?.cancel();
    _hover = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _ready && ModalRoute.of(context)?.isCurrent != false) {
        _search();
      }
    });
  }

  Future<void> _search() async {
    _hover?.cancel();
    if (!_ready) return;
    final revision = ++_revision;
    final check = widget.check!;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _pageError = null;
      _error = null;
      _results = null;
    });
    try {
      final results = await market.search(
        _uniqueName == null ? check : check.selectUnique(_uniqueName!),
        _visible,
        identification: _identification,
        corruption: _corruption,
        exactBase: _exactBase,
      );
      if (mounted && revision == _revision) {
        setState(() => _results = results);
      }
    } catch (error) {
      if (mounted && revision == _revision) {
        if (error is MarketPause && error.status == 429) {
          _cooldown = error;
          _retryTimer?.cancel();
          _retryTimer = Timer(error.until.difference(DateTime.now()), () {
            if (mounted) setState(() => _cooldown = null);
          });
        }
        setState(
          () => _error = error is MarketError
              ? error
              : const MarketError(
                  'Trade недоступен. Повтори поиск позже.',
                  null,
                  'Trade unavailable. Try again later.',
                ),
        );
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  void _edit() => setState(() {
    _hover?.cancel();
    ++_revision;

    _error = null;
    _results = null;
    _pageError = null;
    _busy = false;
    widget.onTradeOpen?.call(false);
  });

  void _leagueChanged() {
    widget.onLeague?.call();
    _edit();
    final check = widget.check!;
    _ninja(check);
  }

  void _changeLeague(String? name) {
    if (name == null || name == market.league) return;
    market.select(name);
    _leagueChanged();
  }

  static final _tradeStat = RegExp(r'^[a-z_]{1,24}\.stat_[0-9]{1,12}$');

  BugReport _report() {
    final check = widget.check;
    if (widget.copyFailed || check == null) {
      // A failed refresh leaves the previous item visible, not the failed one.
      return BugReport(
        'price',
        'Price check: no current item',
        error: widget.copyFailed
            ? 'copy_failed'
            : widget.error != null
            ? 'parse_failed'
            : null,
      );
    }
    final item = check.item;
    final trade = _busy || _error != null || _results != null;
    final error = _pageError ?? _error;
    final failure = error is TradeFailure ? error : null;
    final pause = error is TradePause ? error : null;
    final stats = _results?.statIds.where(_tradeStat.hasMatch).take(24);
    final code = switch (error) {
      null => null,
      UnknownStat() => 'unknown_stat',
      AmbiguousPassive() => 'ambiguous_passive',
      MarketPause(preventive: true) => 'trade_preventive',
      MarketPause(status: null) => 'trade_pause',
      MarketError(status: final status?) => 'trade_$status',
      _ => 'trade_failed',
    };
    return BugReport(
      trade ? 'trade' : 'price',
      [
        'Price check',
        'itemLocale=${item.english ? "en" : "ru"}',
        'rarity=${item.rarity.name}',
        if (check.match?.baseId case final id?) 'base=$id',
        if (check.asset?.id case final id?) 'asset=$id',
        if (tradeCategory(item) case final category?) 'type=$category',
        if (item.itemLevel case final level?) 'ilvl=$level',
        'modifiers=${item.modifiers.length}',
        if (!check.ninjaOnly) ...[
          'filters=$_count/${_visible.length}',
          'exactBase=$_exactBase',
          'identification=${_identification.name}',
          'corruption=${_corruption.name}',
        ],
        if (_busy) 'searching',
        if (failure != null) 'phase=${failure.phase}',
        if (pause != null) 'phase=${pause.phase}',
        if (error is MarketPause) ...[
          'blockedLocally=${error.blocked}',
          'retryAfter=${error.until.difference(DateTime.now()).inSeconds.clamp(0, 86400)}',
        ],
        if (_pageError != null) 'pagination=true',
        if (failure?.reason case final reason?) 'reason=$reason',
        if (_results case final results?) ...[
          'total=${results.total}',
          'loaded=${results.lots.length}',
          if (stats != null && stats.isNotEmpty) 'stats=${stats.join(",")}',
        ],
      ].join('; '),
      error: code,
      itemText: reportItem(item.raw),
      league: market.league,
      recognition: switch (error) {
        UnknownStat(:final filter) => {
          'source': 'unknown_stat',
          'filter': filter.label,
          'id': filter.id,
        },
        AmbiguousPassive(:final filter, :final options, :final names) => {
          'source': 'ambiguous_passive',
          'filter': filter.label,
          'options': options,
          'names': names,
        },
        _ => null,
      },
      tradeRequest: failure?.request ?? pause?.request ?? _results?.request,
    );
  }

  bool get _tradeIssue =>
      !widget.copyFailed &&
      (_pageError != null || _error != null || _results?.hasListings == false);
  Widget _reportButton() => ReportBar(
    key: ValueKey((widget.check, widget.copyFailed, _revision)),
    surface: _reportSurface,
    urgent: _tradeIssue || widget.copyFailed || widget.error != null,
    panel: !widget.copyFailed || widget.check == null,
    report: _report,
    details: context.tr(
      'текст проверяемого предмета, запрос Trade и результат проверки',
      'checked item text, Trade search request and price check status',
    ),
  );

  Widget _header(double width) => Container(
    height: 39,
    color: _panel,
    child: Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => widget.onDrag(),
            child: const Padding(
              padding: EdgeInsets.only(left: 12, top: 6, bottom: 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'EXILE CHECK',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 14,
                    letterSpacing: 1.4,
                    color: _gold,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.onMenu != null)
          DeskButton(
            const Icon(Icons.tune, size: 19, color: _muted),
            widget.onMenu,
            tip: widget.menuTip,
          ),
        if (_leagues.contains(market.league))
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth:
                  (width -
                          (widget.onChat == null ? 294 : 334) -
                          (widget.onMenu == null ? 0 : 35))
                      .clamp(56, 310),
            ),
            child: DeskMenu(
              market.league,
              {for (final name in _leagues) name: name},
              _changeLeague,
              tip: context.tr('Лига', 'League'),
            ),
          ),
        if (widget.onBind != null)
          DeskButton(
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width < 500 ? 70 : 128),
              child: Text(
                widget.hotkey,
                style: TextStyle(color: widget.recording ? _gold : _muted),
              ),
            ),
            widget.onBind,
            tip: context.tr('Изменить сочетание клавиш', 'Change shortcut'),
          ),
        if (widget.onChat != null)
          DeskButton(
            const Icon(Icons.chat_outlined, size: 17, color: _muted),
            widget.onChat,
            tip: context.tr('Команды чата', 'Chat shortcuts'),
          ),
        if (context.ui case final ui?)
          DeskButton(Text(context.en ? 'EN' : 'RU'), ui.switchLanguage),
        DeskButton(
          const Icon(Icons.close, size: 20, color: _muted),
          widget.onClose,
          tip: context.tr('Скрыть (Esc)', 'Hide (Esc)'),
        ),
      ],
    ),
  );

  Widget _filterBar(PoeItem item) {
    final sockets = _filters.where((f) => f.sockets).singleOrNull;
    final count = int.tryParse(sockets?.min ?? '') ?? 0;
    Widget adjust(int delta) {
      final next = count + delta;
      return InkWell(
        key: ValueKey(delta > 0 ? 'socket-plus' : 'socket-minus'),
        onTap: next < 0 || next > 6
            ? null
            : () {
                sockets!.min = '$next';
                sockets.max = next == 0 ? '0' : '';
                sockets.enabled = true;
                _edit();
              },
        child: SizedBox(
          width: 25,
          height: 34,
          child: Icon(
            delta > 0 ? Icons.add : Icons.remove,
            size: 17,
            color: next < 0 || next > 6
                ? const Color(0xff636974)
                : const Color(0xff82ddc6),
          ),
        ),
      );
    }

    final corrupted = _corruption == Corruption.corrupted;
    final unidentified = _identification == Identification.unidentified;
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 4, 11, 11),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  if (tradeCategory(item) != null &&
                      !_unique &&
                      !item.isWaystone) ...[
                    FilterToggle(
                      label: context.tr('Точная база', 'Exact base'),
                      active: _exactBase,
                      tip: context.tr('Точная база', 'Exact base'),
                      color: const Color(0xff9ec4ff),
                      icon: Icons.layers_outlined,
                      onTap: () {
                        _exactBase = !_exactBase;
                        _edit();
                      },
                    ),
                    const SizedBox(width: 12),
                  ],
                  FilterToggle(
                    label: context.tr('Осквернено', 'Corrupted'),
                    tip: context.tr('Осквернение', 'Corruption'),
                    active: corrupted,
                    color: const Color(0xffff837c),
                    icon: Icons.bloodtype_outlined,
                    onTap: () {
                      _corruption = corrupted
                          ? Corruption.clean
                          : Corruption.corrupted;
                      _edit();
                    },
                  ),
                  const SizedBox(width: 12),
                  if (item.rarity != Rarity.normal && !item.isGem)
                    FilterToggle(
                      label: context.tr('Не опознано', 'Unidentified'),
                      tip: context.tr('Опознание', 'Identification'),
                      active: unidentified,
                      color: const Color(0xffc7a6ff),
                      icon: Icons.help_outline,
                      onTap: () {
                        _identification = unidentified
                            ? Identification.identified
                            : Identification.unidentified;
                        _edit();
                      },
                    ),
                  if (sockets != null) ...[
                    const SizedBox(width: 10),
                    FilterToggle(
                      label: '${context.tr("Гнёзда", "Sockets")} · $count',
                      tip: count == 0
                          ? context.tr('Без гнёзд', 'No sockets')
                          : context.tr(
                              'Минимум гнёзд · $count',
                              'Minimum sockets · $count',
                            ),
                      leading: adjust(-1),
                      trailing: adjust(1),
                      active: sockets.enabled,
                      color: const Color(0xff82ddc6),
                      icon: Icons.adjust,
                      onTap: () {
                        sockets.enabled = !sockets.enabled;
                        _edit();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_count > 0)
            DeskButton(
              Text(context.tr('Снять · $_count', 'Clear · $_count')),
              () {
                for (final f in _visible) {
                  f.enabled = false;
                }
                _edit();
              },
            ),
        ],
      ),
    );
  }

  Widget _marketBar(DivineRates? rates) {
    final results = _results;
    final link = results?.link;
    final avg = results?.average(rates, _display);
    final headline = <Widget>[
      if (avg != null) ...[
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: context.tr(
                'Средняя цена по ${avg.count} из ${results!.lots.length} лотов. Найдено ${results.total}',
                'Average of ${avg.count} of ${results.lots.length} listings. Found ${results.total}',
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('Средняя', 'Average'),
                    style: const TextStyle(color: _muted, fontSize: 14),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Money(
                      avg.currency,
                      context.price(avg.value),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                        color: _gold,
                      ),
                    ),
                  ),
                  Text(
                    '  ·  ${avg.count}/${results.total}${results.total >= 10000 ? "+" : ""}',
                    style: const TextStyle(color: _muted, fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
      ] else
        Expanded(
          child: Text(
            _busy
                ? context.tr('Поиск…', 'Searching…')
                : results == null
                ? context.tr('Предложения', 'Offers')
                : context.tr(
                    'Найдено ${results.total}',
                    'Found ${results.total}',
                  ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _muted, fontSize: 16),
          ),
        ),
    ];
    final controls = <Widget>[
      if (results != null && results.hasListings)
        DeskMenu(
          _display,
          {
            '': context.tr('Как есть', 'Original'),
            'chaos': context.tr('Хаосы', 'Chaos'),
            'divine': context.tr('Диваны', 'Divine'),
            'exalted': context.tr('Экзальты', 'Exalted'),
          },
          (v) {
            setState(() => _display = v);
            widget.onDisplay?.call(v);
          },
          icon: (id) {
            final icon = context.ui?.assets.byId(id);
            if (icon == null) {
              return const Icon(
                Icons.currency_exchange,
                size: 17,
                color: _muted,
              );
            }
            return Image.asset(
              icon.asset,
              width: 21,
              height: 21,
              fit: BoxFit.contain,
              semanticLabel: context.tr(icon.ru, icon.en),
            );
          },
          tip: context.tr('Валюта лотов', 'Listing currency'),
        ),
      if (results != null && results.legacyLinks.isNotEmpty)
        DeskMenu<String>(
          '',
          {for (final label in results.legacyLinks.keys) label: label},
          (label) => openSource(results.legacyLinks[label]!),
          placeholder: 'Trade',
          tip: context.tr(
            'Открыть сочетание в Trade',
            'Open combination in Trade',
          ),
        )
      else if (link != null)
        DeskButton(
          const Icon(Icons.open_in_new, size: 18, color: _muted),
          () => openSource(link),
          tip: 'Trade',
        ),
      DeskButton(
        results == null
            ? Text(
                _count > 0
                    ? context.tr('Найти · $_count', 'Search · $_count')
                    : context.tr('Найти', 'Search'),
                style: TextStyle(
                  fontSize: 16,
                  color: _ready ? _gold : _muted,
                  fontWeight: FontWeight.w600,
                ),
              )
            : const Icon(Icons.refresh, size: 16, color: _muted),
        _ready ? _search : null,
        key: const ValueKey('submit'),
      ),
    ];
    return ColoredBox(
      color: _panel,
      child: Padding(
        padding: const EdgeInsets.only(left: 10),
        child: LayoutBuilder(
          builder: (_, box) {
            if (avg != null && box.maxWidth < 414) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(height: 35, child: Row(children: headline)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: controls,
                  ),
                ],
              );
            }
            return SizedBox(
              height: 43,
              child: Row(children: [...headline, ...controls]),
            );
          },
        ),
      ),
    );
  }

  Widget _compact(DivineRates? rates) {
    final result = _results;
    final average = result?.average(rates, _display);
    final label = _count > 0
        ? context.tr('Найти · $_count', 'Search · $_count')
        : context.tr('Найти', 'Search');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        widget.onTradeOpen?.call(true);
        if (result == null && _ready) _search();
      },
      child: Column(
        children: [
          Container(
            height: 39,
            color: const Color(0xff222b35),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'TRADE',
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: TextStyle(
                      fontSize: 14,
                      color: Color(0xffb3c9df),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_double_arrow_right,
                  size: 19,
                  color: _muted,
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2, color: _gold),
          if (average != null) ...[
            const SizedBox(height: 12),
            Text(
              context.tr('Средняя', 'Average'),
              style: const TextStyle(fontSize: 14, color: _muted),
            ),
            const SizedBox(height: 4),
            Money(
              average.currency,
              context.price(average.value),
              size: 26,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: _gold,
              ),
            ),
            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0xff343b45)),
            Expanded(
              child: ListView.builder(
                primary: false,
                padding: EdgeInsets.zero,
                itemCount: result!.lots.length,
                itemBuilder: (_, i) {
                  final lot = result.lots[i];
                  final value = lot.converted(rates, _display);
                  final converted = _display.isNotEmpty && value != null;
                  return Container(
                    height: 32,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(left: 14),
                    color: i.isEven ? const Color(0xff1d232c) : null,
                    child: Money(
                      converted ? _display : lot.currency,
                      converted ? context.price(value) : context.fmt(lot.price),
                      style: const TextStyle(
                        color: Color(0xffdfd6c6),
                        fontSize: 16,
                      ),
                    ),
                  );
                },
              ),
            ),
          ] else
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.manage_search,
                      size: 34,
                      color: _ready ? _gold : _muted,
                    ),
                    const SizedBox(height: 9),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _busy
                            ? context.tr('Поиск…', 'Searching…')
                            : result != null
                            ? context.tr(
                                'Найдено ${result.total}',
                                'Found ${result.total}',
                              )
                            : label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _ready ? _gold : _muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _marketPane({bool compact = false}) => FutureBuilder<DivineRates>(
    future: _rates,
    key: ObjectKey(_rates),
    builder: (_, snapshot) {
      return MouseRegion(
        key: const ValueKey('search-area'),
        cursor: compact ? SystemMouseCursors.click : MouseCursor.defer,
        onHover: (_) {
          if (ModalRoute.of(context)?.isCurrent == false) return;
          if (compact) widget.onTradeOpen?.call(true);
          _hoverSearch();
        },
        onExit: (_) => _hover?.cancel(),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xff495363)),
            color: const Color(0xff12161c),
          ),
          child: compact
              ? _compact(snapshot.data)
              : Column(
                  children: [
                    _marketBar(snapshot.data),
                    Expanded(
                      child: SizedBox.expand(child: _offers(snapshot.data)),
                    ),
                    if (_tradeIssue) _reportButton(),
                  ],
                ),
        ),
      );
    },
  );
  Widget _offers(DivineRates? rates) {
    if (_error ?? _cooldown case MarketPause pause) {
      return Center(child: TradeCountdown(pause));
    }
    if (_busy) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2, color: _gold),
      );
    }
    final result = _results;
    if (_error case AmbiguousPassive(
      :final filter,
      :final names,
    ) when names.isNotEmpty) {
      final part = _visible
          .expand((f) => f.parts)
          .where((p) => identical(p.line, filter.line))
          .firstOrNull;
      if (part != null) {
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  filter.label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _gold, fontSize: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr(
                    'Выбери пассивное умение',
                    'Choose the passive skill',
                  ),
                  style: const TextStyle(color: _muted, fontSize: 14),
                ),
                for (final choice in names.entries)
                  DeskButton(Text(choice.value), () {
                    part.passiveChoice = choice;
                    _search();
                  }),
              ],
            ),
          ),
        );
      }
    }
    if (result != null && result.hasListings) {
      return LotTable(
        result.lots,
        _uniqueName ?? widget.check!.item.title,
        gem: widget.check!.item.isGem,
        display: _display,
        rates: rates,
        key: ObjectKey(result),
        more: result.more,
        onPageError: (error) {
          if (mounted && identical(_results, result) && error != _pageError) {
            setState(() => _pageError = error);
          }
        },
        selected: {
          ...result.statIds,
          for (final f in _visible.where((f) => f.enabled && f.line == null))
            f.id,
        },
        original: {
          for (final f in _filters)
            if (f.value != null && f.line == null) f.id: f.value!,
        },
        artwork: widget.artwork,
      );
    }
    if (result == null && _error == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _ready ? _search : null,
        child: Center(
          child: Icon(
            Icons.search,
            size: 25,
            color: _ready ? const Color(0xff515966) : const Color(0xff303641),
          ),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Text(
          (context.en ? _error?.english ?? _error?.message : _error?.message) ??
              (result?.total == 0
                  ? context.tr(
                      'Нет предложений. Сними часть галочек или снизь минимум.',
                      'No listings. Clear some filters or lower the minimum.',
                    )
                  : context.tr(
                      'Нет доступных лотов с ценой',
                      'No priced listings available',
                    )),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            color: _error == null ? _muted : const Color(0xffffb193),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.check?.item;
    return Theme(
      data: Theme.of(context).copyWith(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        splashFactory: NoSplash.splashFactory,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LayoutBuilder(
          builder: (_, box) {
            final gear = item != null && !widget.check!.ninjaOnly;
            final layout = widget.layout;
            final side =
                gear &&
                (layout == null
                    ? box.maxWidth >= 790
                    : layout.tradeWidth > 0 &&
                          box.maxWidth >=
                              layout.editor.width + OverlayLayout.gap + 65);
            final editorWidth = side
                ? (layout?.editor.width ??
                      (box.maxWidth * .555).clamp(445, 636))
                : box.maxWidth;
            final compact =
                side &&
                layout != null &&
                box.maxWidth - editorWidth - OverlayLayout.gap <
                    layout.tradeWidth * .66;
            final editor = MouseRegion(
              onHover: (_) {
                if (side &&
                    !compact &&
                    ModalRoute.of(context)?.isCurrent != false) {
                  widget.onTradeOpen?.call(false);
                }
              },
              child: ReportSurface(
                key: _reportSurface,
                child: Material(
                  key: const ValueKey('editor'),
                  clipBehavior: Clip.antiAlias,
                  color: const Color(0xff14171d),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: const BorderSide(color: Color(0xff535965)),
                  ),
                  child: Column(
                    children: [
                      _header(editorWidth.toDouble()),
                      if (widget.updates case final updates?)
                        UpdateButton.banner(updates),
                      if (widget.copyFailed && item != null)
                        Text(
                          context.tr(
                            'Копирование не удалось. Показан предыдущий предмет.',
                            'Copy failed. Showing the previous item.',
                          ),
                          style: const TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 14,
                          ),
                        ),
                      if (item == null)
                        Expanded(
                          child: Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.inventory_2_outlined,
                                    color: _gold,
                                    size: 38,
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    widget.error ??
                                        context.tr(
                                          'Наведи курсор на предмет и нажми ${widget.hotkey}',
                                          'Hover over an item and press ${widget.hotkey}',
                                        ),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 16),
                                  ),
                                  const SizedBox(height: 10),
                                  TextButton(
                                    onPressed: widget.onPaste,
                                    child: Text(
                                      context.tr(
                                        'Вставить из буфера',
                                        'Paste from clipboard',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else if (!gear) ...[
                        _heading(item),
                        Expanded(
                          child: CurrencySummary(
                            _rates,
                            _quote!,
                            item.value(Field.stack)?.toInt() ?? 1,
                            widget.check!.asset?.id ??
                                context.ui?.assets.forItem(item)?.id,
                            key: ObjectKey(_quote),
                          ),
                        ),
                      ] else
                        Expanded(child: _editor(item)),
                      if (!_tradeIssue ||
                          !gear ||
                          compact ||
                          box.maxHeight < 410)
                        _reportButton(),
                    ],
                  ),
                ),
              ),
            );
            if (!gear || box.maxHeight < 410) return editor;
            if (!side) {
              final left = (box.maxHeight - 160).clamp(
                130.0,
                _choosing
                    ? 428.0
                    : 258.0 +
                          _visible.fold<int>(0, (n, f) => n + f.parts.length) *
                              38,
              );
              return Column(
                children: [
                  SizedBox(height: left, child: editor),
                  const SizedBox(height: 10),
                  Expanded(child: _marketPane()),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: editorWidth, child: editor),
                const SizedBox(width: OverlayLayout.gap),
                Expanded(child: _marketPane(compact: compact)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _heading(PoeItem item) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    child: Row(
      children: [
        Expanded(
          child: ItemHeading(
            item,
            _hiddenName && !_choosing
                ? _choiceArtwork(_uniqueName!) ?? widget.artwork
                : widget.artwork,
          ),
        ),
        if (!widget.check!.ninjaOnly)
          DivineRate(
            _rates,
            widget.currency,
            widget.onCurrency ?? (_) {},
            key: ObjectKey(_rates),
          ),
      ],
    ),
  );
  Widget _editor(PoeItem item) => Column(
    children: [
      _heading(item),
      if (_quote != null &&
          _identification != Identification.unidentified &&
          !item.flags.contains(ItemFlag.unidentified))
        QuoteStrip(_quote!, 1, key: ObjectKey(_quote)),
      if (!item.isWombgift) _filterBar(item),
      if (_hiddenName) _uniquePicker(),
      if (!_choosing)
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) => ItemFilters(
              _visible.where((f) => !f.sockets).toList(),
              _edit,
              box.maxHeight,
              key: ObjectKey(item),
              item: item,
              damage: item.isGem
                  ? const []
                  : item.properties.where(
                      (p) => const {
                        Field.physical,
                        Field.elemental,
                        Field.fire,
                        Field.cold,
                        Field.lightning,
                        Field.chaos,
                      }.contains(p.field),
                    ),
            ),
          ),
        ),
    ],
  );
}
