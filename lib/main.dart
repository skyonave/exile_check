import 'dart:async';
import 'services/diagnostics.dart';
import 'services/release_updates.dart';
import 'dart:ffi' hide Size;
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart'
    show HWND, DwmSetWindowAttribute, DWMWA_BORDER_COLOR, WindowsException;
import 'dart:math' show min;
import 'package:screen_retriever/screen_retriever.dart';
import 'catalog/trade_assets.dart';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/screens/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  diagnostics.install();
  await windowManager.ensureInitialized();

  await TrayManager.setupTray();

  final display = await screenRetriever.getPrimaryDisplay();
  final area = display.visibleSize ?? display.size;
  final windowOption = WindowOptions(
    size: Size(min(564.0, area.width - 28), min(310.0, area.height - 32)),
    minimumSize: Size(
      min(420.0, area.width - 28),
      min(300.0, area.height - 32),
    ),
    backgroundColor: Colors.transparent,
    center: true,
    titleBarStyle: TitleBarStyle.hidden,
    skipTaskbar: true,
    alwaysOnTop: true,
  );

  await windowManager.waitUntilReadyToShow(windowOption);
  // Otherwise the DWM paints a continuous outline across the transparent gap.
  await windowManager.setAsFrameless();
  await windowManager.setHasShadow(false);
  final hwnd = HWND(Pointer.fromAddress(await windowManager.getId()));
  final color = calloc<Uint32>()..value = 0xfffffffe; // DWMWA_COLOR_NONE
  try {
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, color, sizeOf<Uint32>());
  } on WindowsException {
    // Older Windows builds only support the frameless style.
  } finally {
    calloc.free(color);
  }

  final catalog = ItemCatalog.fromJson(
    await rootBundle.loadString('assets/catalog.json'),
  );
  final assets = TradeAssets.fromJson(
    await rootBundle.loadString('assets/artwork/trade.json'),
  );
  runApp(
    App(catalog: catalog, assets: assets, changeTray: TrayManager.language),
  );
}

final class TrayManager implements TrayListener {
  static final _updates = ReleaseUpdates();
  static Release? _new;
  static bool _en = false, _busy = false, _failed = false, _checked = false;
  static Timer? _timer;
  static Future<void> setupTray() async {
    await trayManager.setIcon('assets/ico/icon.ico');
    await trayManager.setToolTip('Exile Check');

    await language(false);
    trayManager.addListener(TrayManager());
    _timer = Timer.periodic(
      ReleaseUpdates.interval,
      (_) => unawaited(_check()),
    );
    unawaited(_check());
  }

  static String _status(bool en) {
    if (_busy) {
      return _new == null
          ? (en ? 'Checking…' : 'Проверка…')
          : (en ? 'Downloading…' : 'Загрузка…');
    }
    if (_failed) {
      return en ? 'Update failed · retry' : 'Ошибка обновления · повторить';
    }
    if (_new case final release?) {
      return en
          ? 'Install ${release.version} and exit'
          : 'Установить ${release.version} и выйти';
    }
    if (_checked) {
      return en ? 'v$appVersion · up to date' : 'v$appVersion · обновлений нет';
    }
    return en ? 'Check for updates' : 'Проверить обновления';
  }

  static Future<void> _check({bool install = false}) async {
    if (_busy) return;
    _busy = true;
    _failed = false;
    final selected = _new;
    await language(_en);
    try {
      _new = await _updates.check();
      _checked = true;
      if (install &&
          selected != null &&
          _new?.version == selected.version &&
          _new?.digest == selected.digest) {
        await _updates.install(_new!);
        diagnostics.event('exit-update');
        _timer?.cancel();
        await trayManager.destroy();
        await windowManager.destroy();
        return;
      }
    } on Exception {
      _failed = true;
      _new = null;
    } finally {
      _busy = false;
    }
    await language(_en);
  }

  static Future<void> language(bool en) async {
    _en = en;
    final appMenu = Menu(
      items: [
        MenuItem(
          key: 'open',
          label: en ? 'Open Exile Check' : 'Открыть Exile Check',
        ),
        MenuItem(key: 'update', label: _status(en), disabled: _busy),
        MenuItem.separator(),
        MenuItem(key: 'exit', label: en ? 'Exit' : 'Выход'),
      ],
    );

    await trayManager.setContextMenu(appMenu);
  }

  @override
  void onTrayIconMouseDown() async => windowManager.show();

  @override
  void onTrayIconMouseUp() async => null;

  @override
  void onTrayIconRightMouseDown() async => await trayManager.popUpContextMenu();

  @override
  void onTrayIconRightMouseUp() async => null;

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'update') {
      await _check(install: _new != null);
      return;
    }
    if (menuItem.key == 'exit') {
      diagnostics.event('exit-tray');
      _timer?.cancel();
      await trayManager.destroy();
      await windowManager.destroy();
    }

    if (menuItem.key == 'open') {
      await windowManager.show();
    }
  }
}
