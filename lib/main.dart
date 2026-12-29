import 'dart:async';
import 'dart:io' show exit;
import 'services/diagnostics.dart';
import 'services/release_updates.dart';
import 'services/update_controller.dart';
import 'services/update_package.dart';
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

void main(List<String> args) async {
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
    uniques: await rootBundle.loadString('assets/uniques.json'),
  );
  final assets = TradeAssets.fromJson(
    await rootBundle.loadString('assets/artwork/trade.json'),
  );
  runApp(
    App(
      catalog: catalog,
      assets: assets,
      launch: UpdateLaunch.parse(args),
      updates: TrayManager.updates,
      changeTray: TrayManager.language,
    ),
  );
}

final class TrayManager implements TrayListener {
  static final updates = UpdateController(_restart);
  static bool _en = false;
  static Timer? _timer;
  static Future<void> _restart() async {
    diagnostics.event('exit-update');
    _timer?.cancel();
    try {
      await trayManager.destroy().timeout(const Duration(seconds: 2));
    } catch (error, stack) {
      diagnostics.error('update-tray', error, stack);
    } finally {
      // The helper has already accepted the hand-off and the session is
      // flushed. A WM_QUIT alone can leave Flutter holding the old files.
      diagnostics.event('update-handoff');
      exit(0);
    }
  }

  static bool _wasInstalling = false;
  static void _refreshMenu() {
    if (_wasInstalling == updates.installing) return;
    _wasInstalling = updates.installing;
    unawaited(language(_en));
  }

  static Future<void> setupTray() async {
    await trayManager.setIcon('assets/ico/icon.ico');
    await trayManager.setToolTip('Exile Check');

    await language(false);
    trayManager.addListener(TrayManager());
    updates.addListener(_refreshMenu);
    _timer = Timer.periodic(
      ReleaseUpdates.interval,
      (_) => unawaited(updates.check()),
    );
    unawaited(updates.check());
  }

  static Future<void> language(bool en) async {
    _en = en;
    final appMenu = Menu(
      items: [
        MenuItem(
          key: 'open',
          label: en ? 'Open Exile Check' : 'Открыть Exile Check',
        ),
        MenuItem.separator(),
        MenuItem(
          key: 'exit',
          disabled: updates.installing,
          label: en ? 'Exit' : 'Выход',
        ),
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
    if (menuItem.key == 'exit' && !updates.installing) {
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
