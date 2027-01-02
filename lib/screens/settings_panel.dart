import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/shortcut.dart';
import '../services/bug_report.dart';
import '../services/diagnostics.dart';
import 'report_bar.dart';
import '../services/update_controller.dart';
import '../services/release_updates.dart';
import '../expedition/expedition.dart';
import '../expedition/ocr.dart';
import 'desktop.dart';
import 'ui.dart';
import 'update_button.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xffaeb7c5);
const _teal = Color(0xff88dac4);

class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.expedition,
    required this.updates,
    required this.onClose,
    required this.onDrag,
    required this.onChat,
    required this.onStash,
    this.onAtlas,
    required this.onBind,
    required this.menuKey,
    required this.itemKey,
    required this.scanKey,
    required this.league,
    required this.onConfigure,
    required this.ritual,
    required this.vendor,
    required this.inventory,
    required this.onInventory,
    required this.onRitual,
    required this.onVendor,
    required this.minimum,
    required this.minimumCurrency,
    required this.onMinimum,
  });
  final Expedition expedition;
  final bool ritual, vendor, inventory;
  final ValueChanged<bool> onRitual, onVendor, onInventory;
  final num minimum;
  final String minimumCurrency;
  final void Function(num, String) onMinimum;
  final UpdateController updates;
  final VoidCallback onClose, onDrag, onChat, onStash;
  final VoidCallback? onAtlas;
  final ValueChanged<ShortcutTarget> onBind;
  final void Function(bool, String) onConfigure;
  final String menuKey, itemKey, scanKey, league;

  static final _number = RegExp(r'^\d{0,6}([.,]\d{0,4})?$');
  static num _parse(String text) =>
      num.tryParse(text.replaceAll(',', '.')) ?? 0;

  Widget _thresholdField() => SizedBox(
    width: 100,
    height: 36,
    child: TextFormField(
      key: const ValueKey('offer-minimum'),
      initialValue: minimum.toString().replaceAll('.', ','),
      textAlign: TextAlign.right,
      style: const TextStyle(
        fontSize: 16,
        color: _gold,
      ),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
      ),
      inputFormatters: [
        TextInputFormatter.withFunction(
          (old, next) =>
              _number.hasMatch(next.text) && _parse(next.text) <= 999999
              ? next
              : old,
        ),
      ],
      decoration: const InputDecoration(
        isDense: true,
        hintText: '0',
        filled: true,
        fillColor: Color(0xff0f1217),
        contentPadding: EdgeInsets.symmetric(
          horizontal: 9,
          vertical: 9,
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(
            color: Color(0xff525c6a),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: _gold),
        ),
      ),
      onChanged: (v) => onMinimum(
        _parse(v),
        minimumCurrency,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    Widget row(String title, Widget action) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
          action,
        ],
      ),
    );
    const units = {'divine': 'Div', 'chaos': 'Chaos', 'exalted': 'Ex'};
    Widget toggle(
      String id,
      String label,
      bool enabled,
      ValueChanged<bool> change,
    ) => Expanded(
      child: Semantics(
        checked: enabled,
        child: DeskButton(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                enabled ? Icons.check_box : Icons.check_box_outline_blank,
                size: 19,
                color: enabled ? _teal : _muted,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      color: enabled ? _teal : _muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
          () => change(!enabled),
          key: ValueKey(id),
        ),
      ),
    );
    Widget currencyPicker(
      String selected,
      String prefix,
      ValueChanged<String> choose,
    ) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final entry in units.entries)
          Semantics(
            selected: selected == entry.key,
            child: Container(
              width: 78,
              decoration: BoxDecoration(
                color: selected == entry.key
                    ? const Color(0xff393226)
                    : const Color(0xff1d222b),
                border: Border(
                  bottom: BorderSide(
                    width: 2,
                    color: selected == entry.key
                        ? _gold
                        : const Color(0xff333a44),
                  ),
                ),
              ),
              child: DeskButton(
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Image.asset(
                      context.ui!.assets.byId(entry.key)!.asset,
                      width: 18,
                      height: 18,
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          entry.value,
                          style: TextStyle(
                            color: selected == entry.key ? _gold : _muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                () => choose(entry.key),
                key: ValueKey('$prefix-${entry.key}'),
              ),
            ),
          ),
      ],
    );
    Widget section(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: const Color(0xff222932),
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xffabc3e2),
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
    );
    Widget key(String label, ShortcutTarget target) => DeskButton(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(color: _gold, fontSize: 15)),
          const SizedBox(width: 8),
          const Icon(Icons.edit_outlined, color: _muted, size: 15),
        ],
      ),
      () => onBind(target),
      tip: t('Изменить сочетание клавиш', 'Change shortcut'),
    );
    bool scanIssue() =>
        expedition.partial ||
        switch (expedition.status) {
          ExpeditionStatus.off ||
          ExpeditionStatus.reading ||
          ExpeditionStatus.waiting ||
          ExpeditionStatus.priced => false,
          _ => true,
        };
    Widget report() => ReportBar(
      urgent: updates.failed || scanIssue(),
      key: ValueKey((expedition.status, updates.stage, expedition.recognition)),
      crop: updates.failed ? null : expedition.reportCrop,
      rewards: true,
      details: t(
        'состояние сканеров, обновления и код последней ошибки сеанса',
        'scanner and update status, plus the last error code of this session',
      ),
      report: () => BugReport(
        updates.failed
            ? 'update'
            : expedition.enabled
            ? 'expedition'
            : 'other',
        [
          'Menu',
          'expedition=${expedition.status.name}',
          'ritual=$ritual',
          'vendor=$vendor',
          'inventory=$inventory',
          if (diagnostics.lastErrorCode case final code?) 'lastError=$code',
          if (updates.failed || updates.installing)
            'update=${updates.stage.name}',
        ].join('; '),
        league: league,
        recognition: updates.failed ? null : expedition.recognition,
        error: updates.failed
            ? 'update_failed'
            : expedition.partial
            ? 'partial'
            : scanIssue()
            ? expedition.status.name
            : null,
      ),
    );
    final panel = Material(
      clipBehavior: Clip.antiAlias,
      color: const Color(0xff14171d),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: Color(0xff535965)),
      ),
      child: Column(
        children: [
          Container(
            height: 39,
            color: const Color(0xff202328),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => onDrag(),
                    child: const Padding(
                      padding: EdgeInsets.only(left: 14, top: 8, bottom: 8),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'EXILE CHECK',
                          style: TextStyle(
                            color: _gold,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (onAtlas != null)
                  DeskButton(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.map_outlined, color: _gold, size: 17),
                        const SizedBox(width: 5),
                        Text(
                          t('Атлас', 'Atlas'),
                          style: const TextStyle(color: _gold),
                        ),
                      ],
                    ),
                    onAtlas,
                  ),
                const Text(
                  'v$appVersion',
                  style: TextStyle(color: _muted, fontSize: 13),
                ),
                UpdateButton(updates),
                DeskButton(
                  Text(context.en ? 'EN' : 'RU'),
                  context.ui?.switchLanguage,
                ),
                DeskButton(
                  const Icon(Icons.close, color: _muted, size: 20),
                  onClose,
                  tip: t('Закрыть', 'Close'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: expedition,
              builder: (context, _) {
                final on = expedition.enabled;
                final status = switch (expedition.status) {
                  ExpeditionStatus.off => t(
                    'Автоматические цены выключены',
                    'Screen capture is off',
                  ),
                  ExpeditionStatus.waiting => t(
                    'Открой список наград реликта в игре',
                    'Open the remnant rewards in game',
                  ),
                  ExpeditionStatus.reading => t(
                    'Получаю цены…',
                    'Loading prices…',
                  ),
                  ExpeditionStatus.priced => t(
                    'Последний просмотр · цен: ${expedition.priced}',
                    'Last scan · ${expedition.priced} priced',
                  ),
                  ExpeditionStatus.noPrices => t(
                    'Для видимых наград нет цен на poe.ninja',
                    'No quotes for these rewards',
                  ),
                  ExpeditionStatus.unknown => t(
                    'Не удалось распознать награды',
                    'Rewards not recognised',
                  ),
                  ExpeditionStatus.noFrame => t(
                    'Нет изображения игры. Попробуй оконный режим без рамки',
                    'No game image. Try borderless windowed mode',
                  ),
                  ExpeditionStatus.noOcr => t(
                    'Нет распознавания текста на русском или английском',
                    'Russian and English text recognition unavailable',
                  ),
                  ExpeditionStatus.priceError => t(
                    'Не удалось получить цены. Повторяю…',
                    'Price lookup failed. Retrying…',
                  ),
                  ExpeditionStatus.displayError => t(
                    'Не удалось показать цены. Повторяю…',
                    'Price overlay failed. Retrying…',
                  ),
                  ExpeditionStatus.error => t(
                    'Ошибка сканирования. Повторяю…',
                    'Scan failed. Retrying…',
                  ),
                };
                return LayoutBuilder(
                  builder: (_, box) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: box.maxWidth.clamp(450.0, double.infinity),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          section(t('Горячие клавиши', 'Shortcuts')),
                          row(
                            t('Проверка цены', 'Price check'),
                            key(itemKey, ShortcutTarget.item),
                          ),
                          row(
                            t('Меню', 'Menu'),
                            key(menuKey, ShortcutTarget.menu),
                          ),
                          row(
                            t('Команды чата', 'Chat commands'),
                            DeskButton(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(t('Настроить', 'Configure')),
                                  const Icon(
                                    Icons.chevron_right,
                                    size: 18,
                                    color: _muted,
                                  ),
                                ],
                              ),
                              onChat,
                            ),
                          ),
                          row(
                            t('Сканирование', 'Scanning'),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                key(scanKey, ShortcutTarget.scan),
                                DeskButton(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        t('Открыть', 'Open'),
                                        style: const TextStyle(color: _gold),
                                      ),
                                      const Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                        color: _muted,
                                      ),
                                    ],
                                  ),
                                  onStash,
                                ),
                              ],
                            ),
                          ),
                          section(
                            t('Автоматические цены', 'Automatic prices'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                toggle(
                                  'auto-expedition',
                                  t('Экспедиция', 'Expedition'),
                                  on,
                                  (value) =>
                                      onConfigure(value, expedition.currency),
                                ),
                                toggle(
                                  'auto-ritual',
                                  t('Ритуал', 'Ritual'),
                                  ritual,
                                  onRitual,
                                ),
                                toggle(
                                  'auto-vendor',
                                  t('Торговец', 'Vendor'),
                                  vendor,
                                  onVendor,
                                ),
                                toggle(
                                  'auto-inventory',
                                  t('Инвентарь', 'Inventory'),
                                  inventory,
                                  onInventory,
                                ),
                              ],
                            ),
                          ),
                          if (on) OcrControls(expedition),
                          row(
                            t('Цены в игре', 'Display prices in'),
                            currencyPicker(
                              expedition.currency,
                              'auto',
                              (id) => onConfigure(on, id),
                            ),
                          ),
                          const SizedBox(height: 6),
                          section(
                            t(
                              'Подсветка в Ритуале и у торговца',
                              'Ritual and vendor highlights',
                            ),
                          ),
                          const SizedBox(height: 5),
                          row(
                            t('Лоты от', 'Offers from'),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _thresholdField(),
                                const SizedBox(width: 10),
                                currencyPicker(
                                  minimumCurrency,
                                  'threshold',
                                  (id) => onMinimum(minimum, id),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 5, 14, 6),
                            child: Text(
                              t(
                                'Валюта порога выбирается отдельно. 0 отключает подсветку.',
                                'Threshold currency is independent. Set 0 to disable highlights.',
                              ),
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: Text(
                              on
                                  ? t(
                                      'Экспедиция · $status',
                                      'Expedition · $status',
                                    )
                                  : ritual || vendor || inventory
                                  ? t(
                                      'Цены появятся после закрытия меню.',
                                      'Close settings to see prices.',
                                    )
                                  : status,
                              style: TextStyle(
                                fontSize: 13,
                                color: on ? _teal : _muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          ListenableBuilder(
            listenable: Listenable.merge([expedition, updates]),
            builder: (_, _) => report(),
          ),
        ],
      ),
    );
    return ReportSurface(child: panel);
  }
}

class OcrControls extends StatelessWidget {
  const OcrControls(this.expedition, {super.key});
  final Expedition expedition;

  @override
  Widget build(BuildContext context) {
    final ocr = expedition.ocr;
    final t = context.tr;
    return ListenableBuilder(
      listenable: ocr,
      builder: (context, _) {
        final missing = OcrLanguage.values.where(ocr.missing);
        final busy = ocr.installing;
        if (missing.isEmpty && ocr.result == null) {
          return const SizedBox.shrink();
        }
        final label = busy != null
            ? t('Установка OCR ${busy.label}…', 'Installing OCR ${busy.label}…')
            : switch (ocr.result) {
                OcrResult.installed => t('OCR работает', 'OCR ready'),
                OcrResult.cancelled => t(
                  'Установка OCR отменена',
                  'OCR installation cancelled',
                ),
                OcrResult.restart => t(
                  'Для OCR перезагрузи Windows',
                  'Restart Windows to enable OCR',
                ),
                OcrResult.failed => t(
                  'Ошибка OCR · проверь Центр обновления Windows',
                  'OCR failed · check Windows Update',
                ),
                null => t(
                  'Экспедиция · OCR Windows',
                  'Expedition · Windows OCR',
                ),
              };
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              if (busy != null) ...[
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _teal,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    color: ocr.result == OcrResult.failed
                        ? const Color(0xffffa38b)
                        : _teal,
                  ),
                ),
              ),
              if (busy == null && ocr.result != OcrResult.restart)
                for (final language in missing)
                  DeskButton(
                    Text(
                      t(
                        'Установить ${language.label}',
                        'Install ${language.label}',
                      ),
                      style: const TextStyle(color: _gold),
                    ),
                    () => expedition.installOcr(language),
                    key: ValueKey('install-ocr-${language.name}'),
                    tip: t(
                      'Распознавание текста через Центр обновления Windows. Потребуется подтверждение администратора.',
                      'Install text recognition through Windows Update. Requires administrator approval.',
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}
