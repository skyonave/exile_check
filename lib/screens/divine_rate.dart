import 'package:flutter/material.dart';
import '../market/ninja.dart';
import 'listings.dart' show age;
import 'ui.dart';

const _muted = Color(0xffa3abb9);
const _gold = TextStyle(
  color: Color(0xffe7c487),
  fontSize: 17,
  fontWeight: FontWeight.w700,
);

String _amount(BuildContext context, num n) {
  if (n.abs() >= .01 || n == 0) return context.fmt(n);
  final s = n.toStringAsPrecision(4);
  return context.en ? s : s.replaceAll('.', ',');
}

class DivineRate extends StatelessWidget {
  const DivineRate(this.rates, this.selected, this.onChanged, {super.key});
  final Future<DivineRates> rates;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => FutureBuilder<DivineRates>(
    future: rates,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final rate = data?.perDiv[selected];
      return Tooltip(
        message:
            'poe.ninja · ${data == null ? '—' : age(context, data.updated)}${data?.stale == true ? context.tr(' · Устарело', ' · Stale') : ''}',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Money('divine', '1', style: _gold),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('≈', style: TextStyle(color: _muted)),
            ),
            PopupMenuButton<String>(
              tooltip: context.tr('Валюта сравнения', 'Compare with'),
              menuPadding: EdgeInsets.zero,
              popUpAnimationStyle: AnimationStyle.noAnimation,
              position: PopupMenuPosition.under,
              onSelected: onChanged,
              itemBuilder: (context) => [
                for (final id in DivineRates.choices)
                  PopupMenuItem(
                    value: id,
                    height: 36,
                    child: Money(
                      id,
                      data?.perDiv[id] == null
                          ? '—'
                          : _amount(context, data!.perDiv[id]!),
                      style: _gold,
                    ),
                  ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Money(
                      selected,
                      rate == null ? '—' : _amount(context, rate),
                      style: _gold,
                    ),
                    const Icon(Icons.expand_more, size: 18, color: _muted),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class CurrencySummary extends StatelessWidget {
  const CurrencySummary(
    this.rates,
    this.quote,
    this.stack,
    this.currency, {
    super.key,
  });
  final Future<DivineRates> rates;
  final Future<Quote?> quote;
  final int stack;
  final String? currency;

  @override
  Widget build(BuildContext context) => FutureBuilder<Quote?>(
    future: quote,
    builder: (context, q) => FutureBuilder<DivineRates>(
      future: rates,
      builder: (context, r) {
        final price = q.data;
        final data = r.data;
        if (q.connectionState != ConnectionState.done ||
            r.connectionState != ConnectionState.done) {
          return const Center(child: LinearProgressIndicator(minHeight: 2));
        }
        if (price == null || price.rateOnly) {
          return Center(
            child: Text(
              context.tr('Нет цены на poe.ninja', 'No price on poe.ninja'),
            ),
          );
        }
        final own = data?.perDiv[currency];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    'poe.ninja   ·   ${price.stale ? context.tr('Устарело', 'Stale') : age(context, price.updated)}',
                    style: const TextStyle(fontSize: 15, color: _muted),
                  ),
                  const Spacer(),
                  if (price.change case final delta?)
                    Text(
                      '${delta >= 0 ? "+" : ""}${context.fmt(delta)}%  /  ${context.tr("7 дн", "7d")}',
                      style: TextStyle(
                        fontSize: 15,
                        color: delta >= 0
                            ? const Color(0xff8adbc0)
                            : Colors.redAccent,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 29,
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontSize: 15, color: _muted),
                  child: Row(
                    children: [
                      Expanded(child: Text(context.tr('Валюта', 'Currency'))),
                      Expanded(child: Text(context.tr('За штуку', 'Per unit'))),
                      if (stack > 1)
                        Expanded(
                          child: Text(
                            context.tr('Стопка × $stack', 'Stack × $stack'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              for (final id in ['exalted', 'chaos', 'divine'])
                if (id != currency &&
                    (data?.perDiv[id] != null || id == price.currency))
                  Flexible(
                    child: _row(
                      context,
                      id,
                      own == null || data?.perDiv[id] == null
                          ? id == price.currency
                                ? price.value
                                : data?.convert(price, id)
                          : data!.perDiv[id]! / own,
                    ),
                  ),
            ],
          ),
        );
      },
    ),
  );

  Widget _row(BuildContext context, String id, num? n) {
    String format(num value) => value > 0 && value < .01
        ? '1 / ${context.fmt(1 / value)}'
        : _amount(context, value);
    final icon = context.ui?.assets.byId(id);
    return Container(
      height: 39,
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xff292e37))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Money(
              id,
              icon == null ? '' : context.tr(icon.ru, icon.en),
              style: const TextStyle(fontSize: 15),
            ),
          ),
          Expanded(
            child: Text(n == null ? '—' : format(n), style: _gold),
          ),
          if (stack > 1)
            Expanded(
              child: Text(
                n == null ? '—' : format(n * stack),
                style: _gold.copyWith(color: const Color(0xff8adbc0)),
              ),
            ),
        ],
      ),
    );
  }
}
