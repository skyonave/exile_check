import 'package:flutter/material.dart';
import '../services/shortcut.dart';
import '../services/update_controller.dart';
import '../services/release_updates.dart';
import '../expedition/expedition.dart';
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
    required this.onBind,
    required this.menuKey,
    required this.itemKey,
    required this.scanKey,
    required this.league,
    required this.onConfigure,
    required this.ritual,
    required this.vendor,
    required this.onRitual,
    required this.onVendor,
  });
  final Expedition expedition;
  final bool ritual, vendor;
  final ValueChanged<bool> onRitual, onVendor;
  final UpdateController updates;
  final VoidCallback onClose, onDrag, onChat, onStash;
  final ValueChanged<ShortcutTarget> onBind;
  final void Function(bool, String) onConfigure;
  final String menuKey, itemKey, scanKey, league;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    Widget row(String title, Widget action) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
          action,
        ],
      ),
    );
    Widget toggle(
      String id,
      String label,
      bool enabled,
      ValueChanged<bool> change,
    ) => row(
      label,
      DeskButton(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              enabled ? Icons.check_box : Icons.check_box_outline_blank,
              size: 20,
              color: enabled ? _teal : _muted,
            ),
            const SizedBox(width: 7),
            Text(
              enabled ? t('Включено', 'Enabled') : t('Выключено', 'Disabled'),
              style: TextStyle(
                color: enabled ? _teal : _muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        () => change(!enabled),
        key: ValueKey(id),
      ),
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
    return Material(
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
                    'Захват экрана выключен',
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
                    'Нет котировок для этих наград',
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
                    'Установи распознавание текста RU или EN в Windows',
                    'Install Russian or English OCR in Windows',
                  ),
                  ExpeditionStatus.error => t(
                    'Ошибка сканирования. Повторяю…',
                    'Scan failed. Retrying…',
                  ),
                };
                return ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    section(t('Горячие клавиши', 'Shortcuts')),
                    row(
                      t('Проверка цены', 'Price check'),
                      key(itemKey, ShortcutTarget.item),
                    ),
                    row(t('Меню', 'Menu'), key(menuKey, ShortcutTarget.menu)),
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
                    section(
                      t(
                        'Тайник, торговцы и ритуал',
                        'Stash, vendors and Ritual',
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
                    section(t('Автоматические цены', 'Automatic prices')),
                    toggle(
                      'auto-expedition',
                      t('Экспедиция · реликт', 'Expedition · remnant'),
                      on,
                      (value) => onConfigure(value, expedition.currency),
                    ),
                    toggle(
                      'auto-ritual',
                      t('Ритуал · дары', 'Ritual · favours'),
                      ritual,
                      onRitual,
                    ),
                    toggle(
                      'auto-vendor',
                      t('Торговец', 'Vendor'),
                      vendor,
                      onVendor,
                    ),
                    row(
                      t('Валюта', 'Currency'),
                      DeskMenu(
                        expedition.currency,
                        {
                          'exalted': t('Экзальты', 'Exalted'),
                          'chaos': t('Хаосы', 'Chaos'),
                          'divine': t('Диваны', 'Divine'),
                        },
                        (v) => onConfigure(on, v),
                        icon: (id) => Image.asset(
                          context.ui!.assets.byId(id)!.asset,
                          width: 22,
                          height: 22,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                      child: Text(
                        t(
                          'Цены обновляются без хоткея, пока PoE 2 в фокусе. Кадры обрабатываются локально.',
                          'Prices refresh automatically while PoE 2 has focus. Frames are processed locally.',
                        ),
                        style: const TextStyle(color: _muted, fontSize: 14),
                      ),
                    ),
                    if (on || !ritual && !vendor)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 5,
                        ),
                        child: Text(
                          on
                              ? t(
                                  'Экспедиция · $status',
                                  'Expedition · $status',
                                )
                              : status,
                          style: TextStyle(
                            fontSize: 14,
                            color: on ? _teal : _muted,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Container(
            height: 32,
            color: const Color(0xff1d2027),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            child: Text(
              'poe.ninja    ·    $league',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
