import '../market/filters.dart' show contributesToPseudo, StatIndex;
import 'dart:io';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import '../market/market_http.dart';
import 'ui.dart';
import 'package:flutter/material.dart';

import '../market/ninja.dart';
import '../market/trade.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xffa3abb9);
const _green = Color(0xff8adbc0);

class TradeCountdown extends StatelessWidget {
  const TradeCountdown(this.pause, {super.key});
  final MarketPause pause;

  @override
  Widget build(BuildContext context) {
    int remaining() =>
        (pause.until.difference(DateTime.now()).inMicroseconds / 1000000)
            .ceil();
    final seconds = remaining();
    return StreamBuilder<int>(
      initialData: seconds,
      stream: seconds <= 0
          ? null
          : Stream.periodic(
              const Duration(seconds: 1),
              (_) => remaining(),
            ).take(seconds),
      builder: (context, tick) {
        final left = tick.data ?? seconds;
        return Text(
          left <= 0
              ? context.tr('Можно повторить запрос', 'Ready to retry')
              : context.tr(
                  '${pause.message} · $left с',
                  '${pause.english} · ${left}s',
                ),
          style: const TextStyle(fontSize: 14, color: _gold),
          textAlign: TextAlign.center,
        );
      },
    );
  }
}

String age(BuildContext context, DateTime? time) {
  if (time == null) return '—';
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return context.tr('сейчас', 'now');
  if (diff.inHours < 1) {
    return context.tr('${diff.inMinutes} мин', '${diff.inMinutes}m');
  }
  if (diff.inDays < 1) {
    return context.tr('${diff.inHours} ч', '${diff.inHours}h');
  }
  return context.tr('${diff.inDays} дн', '${diff.inDays}d');
}

class QuoteStrip extends StatelessWidget {
  const QuoteStrip(this.future, this.stack, {super.key});
  final Future<Quote?> future;
  final int stack;
  @override
  Widget build(BuildContext context) => FutureBuilder<Quote?>(
    future: future,
    builder: (_, snapshot) {
      final q = snapshot.data;
      final waiting = snapshot.connectionState != ConnectionState.done;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        color: const Color(0xff1d2026),
        child: Row(
          children: [
            const Text(
              'poe.ninja',
              style: TextStyle(color: _muted, fontSize: 14),
            ),
            const SizedBox(width: 12),
            if (q == null || waiting)
              Expanded(
                child: Text(
                  waiting
                      ? context.tr('Обновляю…', 'Updating…')
                      : snapshot.hasError
                      ? context.tr('Данные недоступны', 'Data unavailable')
                      : context.tr('Нет точного совпадения', 'No exact match'),
                  style: const TextStyle(color: _muted, fontSize: 14),
                ),
              )
            else ...[
              Expanded(
                child: Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Money(
                      q.currency,
                      '≈ ${context.fmt(q.value)}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: _gold,
                      ),
                    ),
                    if (stack > 1)
                      Money(
                        q.currency,
                        '× $stack ≈ ${context.fmt(stack * q.value)}',
                        style: const TextStyle(color: _green, fontSize: 16),
                      ),
                    if (q.cleanOnly)
                      Text(
                        context.tr('Без осквернения', 'Uncorrupted'),
                        style: TextStyle(fontSize: 14, color: _muted),
                      ),
                    if (q.count != null && !q.cleanOnly)
                      Text(
                        context.tr('${q.count} лот.', '${q.count} listings'),
                        style: const TextStyle(color: _muted, fontSize: 14),
                      ),
                    if (q.change case final change?)
                      Text(
                        '${change >= 0 ? "+" : ""}${context.fmt(change)}%',
                        style: TextStyle(
                          fontSize: 14,
                          color: change >= 0 ? _green : const Color(0xffec8a85),
                        ),
                      ),
                  ],
                ),
              ),
              Tooltip(
                message:
                    '${context.tr("Обновлено", "Updated")} ${q.updated.toLocal().toString().split(".").first}',
                child: Text(
                  '${q.stale ? context.tr("Устарело · ", "Stale · ") : ""}${age(context, q.updated)}',
                  style: TextStyle(
                    fontSize: 13,
                    color: q.stale ? Colors.orangeAccent : _muted,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class LotCard extends StatelessWidget {
  const LotCard(
    this.lot,
    this.fallback, {
    super.key,
    required this.selected,
    required this.original,
    this.artwork,
    this.full = false,
  });
  final Listing lot;
  final String fallback;
  final Set<String> selected;
  final Map<String, num> original;
  final Future<Uri?>? artwork;
  final bool full;

  Widget _icon(BuildContext context) {
    final money = context.ui?.assets.named(fallback);
    final placeholder = Icon(
      Icons.inventory_2_outlined,
      color: _gold.withValues(alpha: .5),
    );
    Widget local() => FutureBuilder<Uri?>(
      future: artwork,
      builder: (_, snapshot) {
        final uri = snapshot.data;
        if (uri == null || !uri.isScheme('file')) return placeholder;
        return Image.file(
          File.fromUri(uri),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => placeholder,
        );
      },
    );
    if (money != null) {
      return Image.asset(
        money.asset,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => local(),
      );
    }
    if (lot.icon case final url?) {
      return Image.network(
        url.toString(),
        fit: BoxFit.contain,
        cacheWidth: 108,
        frameBuilder: (_, child, frame, _) => frame == null ? local() : child,
        errorBuilder: (_, _, _) => local(),
      );
    }
    return local();
  }

  Widget _metric(BuildContext context, String id, String title, num value) {
    final mine = original[id];
    final delta = mine == null ? null : ((value - mine) * 100).round() / 100;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: selected.contains(id)
            ? const Color(0xff263c36)
            : const Color(0xff23272f),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text.rich(
        TextSpan(
          style: const TextStyle(fontSize: 14, color: _muted),
          children: [
            TextSpan(text: '$title '),
            TextSpan(
              text: context.fmt(value),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (delta != null && delta != 0)
              TextSpan(
                text: '  ${delta > 0 ? "+" : ""}${context.fmt(delta)}',
                style: TextStyle(
                  color: delta > 0 ? _green : const Color(0xfffa968c),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _affix(BuildContext context, LotMod m, bool joined, String text) {
    final hit =
        selected.contains(m.id) || contributesToPseudo(m.text, selected);
    final tag = switch (m.source) {
      'sanctum' => context.tr('Святилище', 'Sanctum'),
      'rune' => context.tr('Руна', 'Rune'),
      'implicit' => context.tr('Собств.', 'Implicit'),
      'enchant' => context.tr('Чары', 'Enchant'),
      'desecrated' => context.tr('Очерн.', 'Desecr.'),
      'fractured' => context.tr('Расколотое', 'Fractured'),
      'crafted' => context.tr('Крафт', 'Craft'),
      _ => '',
    };
    final tint = hit
        ? _green
        : m.source == 'rune'
        ? const Color(0xff80d2d3)
        : m.source == 'desecrated'
        ? const Color(0xffd2a4ff)
        : const Color(0xffb5c6ff);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 7),
      decoration: BoxDecoration(
        color: hit ? const Color(0xff1a302c) : null,
        border: Border(
          left: BorderSide(width: 2, color: hit ? _green : Colors.transparent),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              joined ? '↳' : m.tier.replaceAll(RegExp(r'[PS](?=\d)'), 'T'),
              style: TextStyle(
                fontSize: 15,
                color: m.tier.startsWith('S') ? _green : _gold,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (tag.isNotEmpty)
            Text(
              '$tag  ',
              style: TextStyle(
                color: m.source == 'fractured' ? _gold : tint,
                fontSize: 14,
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.24,
                    color: tint,
                    fontWeight: hit ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                if (full && !joined && m.name != null)
                  Text(
                    m.name!,
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
              ],
            ),
          ),
          if (m.ranges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                m.ranges,
                style: const TextStyle(color: _muted, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = lot.item;
    final color = switch (item['frameType']) {
      3 => const Color(0xffed9759),
      2 => const Color(0xfff3dd8d),
      1 => const Color(0xffa6bcff),
      _ => _gold,
    };
    final displayed = lot.displayed;
    final armor = context.tr('Броня', 'Armour'),
        ev = context.tr('Уклон.', 'Evasion');
    final fields = {
      'dps': 'DPS',
      'pdps': 'pDPS',
      'edps': 'eDPS',
      'ar': armor,
      'ev': ev,
      'es': 'ES',
      'ward': context.tr('Барьер', 'Ward'),
    };
    final projected = [
      for (final f in fields.entries)
        if (lot.indexedValue(f.key) case final n?
            when n > 0 && n != displayed[f.key])
          '${f.value} ${context.fmt(n)}',
    ];
    final mods = <LotMod>[];
    final legacies = <String, int>{};
    for (final mod in lot.modifiers) {
      if (mod.id.startsWith(StatIndex.legacyPrefix)) {
        final n = legacies.update(
          mod.id,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        if (n > 1) continue;
      }
      mods.add(mod);
    }
    String description(LotMod mod) {
      final count = legacies[mod.id] ?? 1;
      if (count > 1) return '${mod.text} ×$count';
      if (mod.id == StatIndex.legacyEffectId && !full) {
        final duplicates = legacies.values.fold<int>(0, (n, v) => n + v - 1);
        final bonus = int.tryParse(
          RegExp(r'(\d+)%').firstMatch(mod.text)?[1] ?? '',
        );
        if (bonus != null && duplicates > 0) {
          return context.tr(
            '$bonus% × $duplicates дубл.  ·  +${bonus * duplicates}% к эффекту',
            '$bonus% × $duplicates duplicates  ·  +${bonus * duplicates}% effect',
          );
        }
      }
      return mod.text;
    }

    bool joined(int i) =>
        i > 0 &&
        mods[i].name != null &&
        mods[i].name == mods[i - 1].name &&
        mods[i].tier == mods[i - 1].tier;
    final sockets = rows(item['sockets']).length;
    final base = lot.base;
    final unnamed =
        item['identified'] == false &&
        item['frameType'] == 3 &&
        lot.name.isEmpty;
    final title = unnamed
        ? fallback
        : lot.name.isNotEmpty
        ? lot.name
        : base.isNotEmpty
        ? base
        : fallback;
    final props = lot.properties('properties', omitDefences: true),
        requirements = lot.properties('requirements'),
        skills = lot.properties('grantedSkills');
    final exchange = lot.stock != null;
    return Material(
      color: const Color(0xff101318),
      borderRadius: BorderRadius.circular(7),
      elevation: 10,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: .7)),
          borderRadius: BorderRadius.circular(7),
        ),
        padding: const EdgeInsets.all(1),
        child: SingleChildScrollView(
          primary: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                color: color.withValues(alpha: .075),
                child: Row(
                  children: [
                    SizedBox(width: 48, height: 52, child: _icon(context)),
                    const SizedBox(width: 11),
                    Expanded(
                      flex: 2,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: color,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (title != base && base.isNotEmpty)
                            Text(
                              base,
                              style: const TextStyle(
                                fontSize: 16,
                                color: Colors.white,
                              ),
                            ),
                          Text(
                            [
                              if (item['identified'] == false)
                                context.tr('Не опознано', 'Unidentified'),
                              if (lot.gemLevel case final level?)
                                context.tr('Уровень $level', 'Level $level')
                              else if (item['ilvl'] != null &&
                                  item['frameType'] != 4)
                                'ilvl ${item['ilvl']}',
                              if (sockets > 0)
                                context.tr(
                                  'Гнёзд $sockets',
                                  '$sockets sockets',
                                ),
                              lot.seller,
                            ].join('  ·  '),
                            style: const TextStyle(color: _muted, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      fit: FlexFit.loose,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Money(
                            lot.currency,
                            context.fmt(lot.price),
                            size: 24,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _gold,
                              fontSize: 18,
                            ),
                          ),
                          if (item['corrupted'] == true)
                            Text(
                              context.tr('Осквернено', 'Corrupted'),
                              style: const TextStyle(
                                color: Color(0xfffc8b80),
                                fontSize: 14,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (exchange)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      Money(
                        lot.currency,
                        '${context.fmt(lot.pay!)} ${context.tr("за", "for")} ${context.fmt(lot.receive!)} × $fallback',
                        style: const TextStyle(color: _gold, fontSize: 16),
                      ),
                      Text(
                        context.tr('Запас ${lot.stock}', 'Stock ${lot.stock}'),
                        style: const TextStyle(color: _green, fontSize: 16),
                      ),
                    ],
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          for (final f in fields.entries)
                            if (displayed[f.key] case final n? when n > 0)
                              _metric(context, f.key, f.value, n),
                        ],
                      ),
                      if (projected.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            '${context.tr("Поиск Trade", "Trade search")}   ${projected.join("   ·   ")}',
                            style: const TextStyle(color: _gold, fontSize: 13),
                          ),
                        ),
                      if (props.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            props,
                            style: const TextStyle(
                              color: Color(0xffe6e8ed),
                              fontSize: 14,
                            ),
                          ),
                        ),
                      if (requirements.isNotEmpty)
                        Text(
                          requirements,
                          style: const TextStyle(color: _muted, fontSize: 14),
                        ),
                      if (skills.isNotEmpty)
                        Text(
                          skills,
                          style: const TextStyle(color: _green, fontSize: 14),
                        ),
                    ],
                  ),
                ),
                if (mods.isNotEmpty)
                  const Divider(color: Color(0xff343842), height: 1),
                for (final (i, m) in mods.indexed)
                  _affix(context, m, joined(i), description(m)),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class LotTable extends StatefulWidget {
  const LotTable(
    this.lots,
    this.fallback, {
    super.key,
    this.gem = false,
    required this.selected,
    required this.original,
    this.artwork,
    this.more,
    this.onPageError,
    this.display = '',
    this.rates,
  });
  final bool gem;
  final String display;
  final DivineRates? rates;
  final Set<String> selected;
  final Map<String, num> original;
  final Future<Uri?>? artwork;
  final List<Listing> lots;
  final LotPages? more;
  final ValueChanged<MarketError?>? onPageError;
  final String fallback;
  @override
  State<LotTable> createState() => _LotTableState();
}

class _LotTableState extends State<LotTable> {
  final _scroll = ScrollController();
  bool _loading = false, _failed = false;
  MarketPause? _pause;
  Future<void> _next() async {
    final page = widget.more;
    if (page == null || !page.available || _loading) return;
    _hide();
    setState(() {
      _loading = true;
      _failed = false;
      _pause = null;
    });
    try {
      await page.next();
      if (mounted) widget.onPageError?.call(null);
    } on Exception catch (error) {
      if (mounted) {
        widget.onPageError?.call(
          error is MarketError ? error : const MarketError('fetch'),
        );
      }
      if (error is MarketPause) _pause = error;
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Listing? _hover;
  OverlayEntry? _popup;
  void _hide() {
    _popup?.remove();
    _popup?.dispose();
    _popup = null;
    _hover = null;
  }

  @override
  void dispose() {
    _hide();
    _scroll.dispose();
    super.dispose();
  }

  LotCard _card(Listing lot, {bool full = false}) => LotCard(
    lot,
    widget.fallback,
    selected: widget.selected,
    original: widget.original,
    artwork: widget.artwork,
    full: full,
  );

  void _enter(Listing lot, Offset point) {
    if (_hover == lot) return;
    _hide();
    _hover = lot;
    final overlay = Overlay.of(context);
    final box = overlay.context.findRenderObject()! as RenderBox;
    final cursor = box.globalToLocal(point);
    final y = cursor.dy;
    final above = y > box.size.height / 2;
    final side = box.size.width >= 790;
    final pane = context.findRenderObject()! as RenderBox;
    final leftEdge = box.globalToLocal(pane.localToGlobal(Offset.zero)).dx;
    _popup = OverlayEntry(
      builder: (_) => Positioned(
        left: 8,
        right: side && leftEdge > 350 ? box.size.width - leftEdge + 22 : 8,
        top: side || above ? null : y + 15,
        bottom: side
            ? 8
            : above
            ? box.size.height - y + 15
            : null,
        child: IgnorePointer(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: side
                  ? box.size.height - 16
                  : (above ? y : box.size.height - y) - 22,
            ),
            child: _card(lot),
          ),
        ),
      ),
    );
    overlay.insert(_popup!);
  }

  void _open(Listing lot) {
    _hide();
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
        child: _card(lot, full: true),
      ),
    );
  }

  Widget _row(Listing? lot, double width) {
    final first = widget.lots.firstOrNull ?? widget.more?.extra.firstOrNull;
    final exchange = first?.stock != null;
    final waystone = widget.original.containsKey('map_tier');
    final mapLabels = waystone
        ? {
            'map_iir': (
              context.tr('Редк.', 'IIR'),
              context.tr('Редкость предметов', 'Item rarity'),
            ),
            'map_magic_monsters': (
              context.tr('Эфф.', 'Effect.'),
              context.tr('Эффективность монстров', 'Monster effectiveness'),
            ),
            'map_packsize': (
              context.tr('Группы', 'Pack'),
              context.tr('Размер групп монстров', 'Pack size'),
            ),
            'map_rare_monsters': (
              context.tr('Монст.', 'Mob rar.'),
              context.tr('Редкость монстров', 'Monster rarity'),
            ),
            'map_bonus': (
              context.tr('Камни', 'Drops'),
              context.tr(
                'Шанс выпадения путевого камня',
                'Waystone drop chance',
              ),
            ),
            'map_revives': (
              context.tr('Возр.', 'Revives'),
              context.tr('Доступно возрождений', 'Revives available'),
            ),
          }
        : const <String, (String, String)>{};
    // Keep the columns stable across lots, including ones missing a bonus.
    final mapColumns = waystone
        ? {
                ...mapLabels.keys.where(widget.selected.contains),
                ...mapLabels.keys.where(widget.original.containsKey),
              }
              .take(
                width >= 480
                    ? 4
                    : width >= 390
                    ? 3
                    : 2,
              )
              .toList()
        : const <String>[];
    final totals = waystone ? lot?.displayed : null;
    String mapValue(String id) {
      final n = totals?[id];
      if (n == null) return '—';
      return id == 'map_revives' ? context.fmt(n) : '${context.fmt(n)}%';
    }

    final showTime =
        width >= 380 && (!waystone || (width >= 480 && mapColumns.length < 4));
    final showSeller = !waystone || width >= 300;
    final labels = {
      'dps': 'DPS',
      'pdps': 'pDPS',
      'edps': 'eDPS',
      'ar': context.tr('Броня', 'Armour'),
      'ev': context.tr('Уклон.', 'Evasion'),
      'es': 'ES',
      'ward': context.tr('Барьер', 'Ward'),
    };
    final metrics = labels.keys.where(widget.original.containsKey);
    final metric = exchange || width < 335
        ? null
        : metrics.where(widget.selected.contains).firstOrNull ??
              metrics.firstOrNull;
    final value = metric == null ? null : lot?.displayed[metric];
    bool improved(int column) {
      if (column < 2) return false;
      if (column - 2 < mapColumns.length) {
        final id = mapColumns[column - 2];
        final current = totals?[id];
        final original = widget.original[id];
        return current != null && original != null && current > original;
      }
      return column == 2 && value != null && value > widget.original[metric]!;
    }

    final showIndex =
        width >= 470 &&
        metric != null &&
        widget.lots.any((l) => l.indexedValue(metric) != null);
    final indexed = metric == null ? null : lot?.indexedValue(metric);
    final converted = lot?.converted(widget.rates, widget.display);
    final currency = widget.display.isEmpty || converted == null
        ? lot?.currency
        : widget.display;
    final cells = lot == null
        ? [
            context.tr('Цена', 'Price'),
            exchange
                ? context.tr('Запас', 'Stock')
                : waystone
                ? context.tr('Тир', 'Tier')
                : context.tr('Ур.', widget.gem ? 'Lvl' : 'ilvl'),
            for (final id in mapColumns) mapLabels[id]!.$1,
            if (widget.gem) context.tr('Гнёзд', 'Slots'),
            if (widget.gem && width >= 380) context.tr('Кач.', 'Qual.'),
            if (exchange) context.tr('Обмен', 'Ratio'),
            if (metric != null) labels[metric]!,
            if (showIndex) "Trade",
            if (showTime) context.tr('Выставлен', 'Listed'),
            if (showSeller) context.tr('Продавец', 'Seller'),
          ]
        : [
            widget.display.isEmpty || converted == null
                ? context.fmt(lot.price)
                : context.price(converted),
            exchange
                ? '${lot.stock}'
                : waystone
                ? '${totals?['map_tier'] ?? "—"}'
                : '${(widget.gem ? lot.gemLevel : lot.item['ilvl']) ?? "—"}',
            for (final id in mapColumns) mapValue(id),
            if (widget.gem) '${rows(lot.item['sockets']).length}',
            if (widget.gem && width >= 380)
              '${context.fmt(lot.displayed['quality'] ?? 0)}%',
            if (exchange)
              '${context.fmt(lot.pay!)}/${context.fmt(lot.receive!)}',
            if (metric != null) value == null ? '—' : context.fmt(value),
            if (showIndex) indexed == null ? "—" : context.fmt(indexed),
            if (showTime) age(context, lot.indexed),
            if (showSeller) lot.seller,
          ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Row(
        children: [
          for (final e in cells.indexed)
            Expanded(
              flex: e.$1 == 0
                  ? 30
                  : e.$1 == 1
                  ? 10
                  : widget.gem && (e.$1 == 2 || (width >= 380 && e.$1 == 3))
                  ? 14
                  : showIndex && (e.$1 == 2 || e.$1 == 3)
                  ? 16
                  : showSeller && e.$1 == cells.length - 1
                  ? 34
                  : 20,
              child: lot != null && e.$1 == 0
                  ? Money(
                      currency!,
                      e.$2,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : lot == null && e.$1 >= 2 && e.$1 < 2 + mapColumns.length
                  ? Tooltip(
                      message: mapLabels[mapColumns[e.$1 - 2]]!.$2,
                      child: Text(
                        e.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _muted),
                      ),
                    )
                  : Text(
                      e.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: lot == null ? 13 : 16,
                        color: lot == null
                            ? _muted
                            : e.$1 == 0
                            ? _gold
                            : improved(e.$1)
                            ? _green
                            : const Color(0xffe0e3e9),
                        fontWeight: e.$1 == 0
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => Column(
      children: [
        _row(null, box.maxWidth),
        Expanded(
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent &&
                  event.scrollDelta.dy > 0 &&
                  !_failed &&
                  _scroll.hasClients &&
                  _scroll.position.extentAfter <= event.scrollDelta.dy) {
                _next();
              }
            },
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: true,
                interactive: true,
                thickness: 6,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollUpdateNotification) _hide();
                    return false;
                  },
                  child: ListView.builder(
                    primary: false,
                    controller: _scroll,
                    padding: EdgeInsets.zero,
                    itemCount:
                        widget.lots.length +
                        (widget.more?.extra.length ?? 0) +
                        (widget.more?.available == true ? 1 : 0),
                    itemBuilder: (context, index) {
                      final additional = index - widget.lots.length;
                      if (additional >= (widget.more?.extra.length ?? 0)) {
                        return InkWell(
                          key: const ValueKey('more-lots'),
                          onTap: _loading ? null : _next,
                          child: SizedBox(
                            height: 32,
                            child: Center(
                              child: _pause != null
                                  ? TradeCountdown(_pause!)
                                  : Text(
                                      _loading
                                          ? context.tr('Загрузка…', 'Loading…')
                                          : _failed
                                          ? context.tr(
                                              'Повторить загрузку',
                                              'Retry loading',
                                            )
                                          : context.tr(
                                              'Ещё лоты ↓',
                                              'More listings ↓',
                                            ),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        color: _gold,
                                      ),
                                    ),
                            ),
                          ),
                        );
                      }
                      final lot = additional < 0
                          ? widget.lots[index]
                          : widget.more!.extra[additional];
                      return MouseRegion(
                        onEnter: (e) => _enter(lot, e.position),
                        onHover: (e) => _enter(lot, e.position),
                        onExit: (_) {
                          if (_hover == lot) _hide();
                        },
                        child: Material(
                          color: index.isEven
                              ? const Color(0xff1e2127)
                              : const Color(0xff17191e),
                          child: InkWell(
                            hoverColor: const Color(0xff383832),
                            onTap: () => _open(lot),
                            child: _row(lot, box.maxWidth),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
