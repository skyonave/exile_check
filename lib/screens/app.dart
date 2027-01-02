import 'dart:async';
import 'dart:math' as math;
import '../atlas/panel.dart';
import '../atlas/session.dart';
import '../expedition/expedition.dart';
import '../expedition/price_overlay.dart';
import '../expedition/scanner.dart';
import 'settings_panel.dart';
import 'stash_panel.dart';
import '../stash/scanner.dart';
import '../stash/tabs.dart';
import '../stash/quad_catalog.dart';
import '../stash/live_offers.dart';
import '../stash/inventory_overlay.dart';
import '../stash/offer_overlay.dart';
import '../stash/highlight.dart';
import '../services/diagnostics.dart';
import '../services/artwork_bundle.dart';
import '../services/release_updates.dart';
import '../services/update_controller.dart';
import '../services/update_package.dart';
import 'overlay_layout.dart';
import '../services/chat_bindings.dart';
import '../services/game_input.dart';
import 'chat_settings.dart';
import 'dart:convert';
import '../services/shortcut.dart';
import 'package:screen_retriever/screen_retriever.dart';
import '../market/filters.dart';
import '../market/ninja.dart';
import 'dart:io';
import '../catalog/trade_assets.dart';
import 'ui.dart';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/catalog/poe_artwork.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:exile_check/services/clipboard_service.dart';
import 'package:exile_check/services/overlay_auto_hide.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../market/market.dart';
import 'item_screen.dart';

class App extends StatefulWidget {
  const App({
    super.key,
    required this.catalog,
    required this.assets,
    required this.changeTray,
    required this.updates,
    this.launch,
    this.settingsDirectory,
  });
  final TradeAssets assets;
  final UpdateController updates;
  final UpdateLaunch? launch;
  final Directory? settingsDirectory;
  final ValueChanged<bool> changeTray;

  final ItemCatalog catalog;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WindowListener {
  late final _hotkeyFile = File('${_file.parent.path}/hotkey.json');
  late HotKey _key = loadShortcut(_hotkeyFile);
  late final _menuFile = File('${_file.parent.path}/menu-key.json');
  late HotKey _menuKey = loadShortcut(_menuFile, fallback: menuShortcut);
  late final _scanFile = File('${_file.parent.path}/scan-key.json');
  late HotKey _scanKey = loadShortcut(_scanFile, fallback: scanShortcut);
  final _scanRequests = ValueNotifier<int>(0);
  bool _scanBound = false, _openingScan = false;
  late final _features = File('${_file.parent.path}/expedition.json');
  late final _labels = PriceOverlay(widget.assets);
  late final _expedition = Expedition(
    assets: widget.assets,
    scan: scanGame,
    log: diagnostics.event,
    quote: _market.rewards,
    rates: _market.rates,
    league: () => _market.league,
    present: _labels.paint,
    clear: _labels.clear,
    showReport: (page, width, id, status, current) =>
        PriceOverlay.paintReport(page, width, id, status, _en, current),
    hideReport: PriceOverlay.clearReport,
  );
  bool _menu = false, _along = false, _menuBound = false;
  final _gameInput = GameInput();
  Future<void>? _closingMenu;
  ShortcutTarget _target = ShortcutTarget.item;
  final _scanner = StashScanner();
  late final LiveOffers _inventory = LiveOffers(
    scan: scanOffers,
    catalog: _loadCatalog,
    read: (capture, assets) async =>
        (await capture.read(index: await _scanner.prepareQuad(assets))).read,
    quote: _market.rewards,
    rates: _market.rates,
    league: () => _market.league,
    paint: (page, current) => InventoryOverlay.paint(page, current, _en),
    clear: InventoryOverlay.clear,
    visible: InventoryOverlay.visible,
  );
  late final LiveOffers _offers = LiveOffers(
    scan: (enabled, previous) =>
        scanOffers(enabled, previous, marks: StashHighlight.activeMarks),
    catalog: _loadCatalog,
    read: (capture, assets) async =>
        (await capture.read(index: await _scanner.prepareQuad(assets))).read,
    quote: _market.rewards,
    rates: _market.rates,
    league: () => _market.league,
    paint: (page, current) => OfferOverlay.paint(
      page,
      current,
      _en,
      reportId: _offers.reportId,
      reportStatus: _offers.reportStatus,
    ),
    clear: OfferOverlay.clear,
    visible: OfferOverlay.visible,
  );
  bool _stashOpen = false;
  bool _atlasOpen = false;
  AtlasSession? _atlas;

  void _showAtlas(bool open) {
    if (_busy || _binding || !_menu) return;
    if (open) {
      if (_recording) _record(_target);
      _gameInput.stopMenu();
      if (_atlas?.book.league != _market.league) {
        _atlas?.dispose();
        _atlas = AtlasSession(_settings, _market.league);
        unawaited(_atlas!.load());
      }
    }
    setState(() => _atlasOpen = open);
    unawaited(_fit());
  }

  Future<void> _startAtlas() async {
    final session = _atlas!;
    if (session.busy) return;
    await _closeMenu(dismiss: true);
    if (mounted && !_menu && session == _atlas) {
      session.start(_en, _shortcut(ShortcutTarget.menu));
    }
  }

  TradeAssets? _quadAssets;
  Future<TradeAssets>? _catalogLoad;
  Future<TradeAssets> _loadCatalog() async {
    try {
      return _quadAssets ??= await (_catalogLoad ??= quadCatalog(
        widget.assets,
      ));
    } finally {
      _catalogLoad = null;
    }
  }

  double get _panelHeight => _stashOpen ? 620 : 512;

  Future<void> _showStash(bool open) async {
    if (_busy || _binding) return;
    if (_recording) _record(_target);
    if (open) {
      _busy = true;
      try {
        await _loadCatalog();
      } catch (e, st) {
        diagnostics.error('quad-catalog', e, st);
        if (mounted && _menu) await windowManager.show();
        final overlay = _navigator.currentState?.overlay;
        if (mounted && overlay != null) {
          await showDialog<void>(
            context: overlay.context,
            builder: (ctx) => AlertDialog(
              content: Text(
                _en
                    ? 'Could not load item icons'
                    : 'Не удалось загрузить иконки предметов',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
        return;
      } finally {
        _busy = false;
      }
      if (!mounted || !_menu) return;
    }
    _besideOffers = false;
    setState(() => _stashOpen = open);
    await _fit();
  }

  StashCapture? _openingCapture;
  bool _besideOffers = false;
  Future<void> _quickScan() async {
    if (_atlasOpen ||
        _busy ||
        _openingScan ||
        _binding ||
        _chatOpen ||
        _recording ||
        !mounted) {
      return;
    }
    _openingScan = true;
    try {
      if (!_stashOpen) {
        if (_menu) _gameInput.stopMenu();
        await _openMenu(reveal: false);
        if (!mounted || !_menu) return;
        await _showStash(true);
        if (!mounted || !_menu) return;
        // Capture before revealing a hidden panel. Otherwise the first scan
        // flashes the checker and briefly takes focus away from the game.
        if (_stashOpen && !await windowManager.isVisible()) {
          _busy = true;
          try {
            _openingCapture = await _scanner.capture();
          } on StashError {
            // The normal scan below can retry after focus has settled.
          } catch (e, st) {
            diagnostics.error('stash-capture', e, st);
          } finally {
            _busy = false;
          }
        }
        if (!mounted || !_menu) return;
        await windowManager.show();
        await windowManager.focus();
        await WidgetsBinding.instance.endOfFrame;
      }
      if (mounted && _stashOpen) _scanRequests.value++;
    } finally {
      _openingScan = false;
      _openingCapture = null;
    }
  }

  Future<StashScan> _scanStash() async {
    if (_busy) throw StashError.game;
    _busy = true;
    try {
      if (!mounted || !_stashOpen) throw StashError.game;
      final initial = _openingCapture;
      _openingCapture = null;
      if (initial != null) {
        return await _recognizeScan(initial);
      }
      final StashCapture capture;
      try {
        await windowManager.hide();
        capture = await _scanner.capture();
      } finally {
        if (mounted && _menu) {
          await windowManager.show();
          await windowManager.focus();
        }
      }
      return await _recognizeScan(capture);
    } finally {
      _busy = false;
    }
  }

  Future<StashScan> _recognizeScan(StashCapture capture) async {
    final result = await _scanner.recognize(
      capture,
      widget.assets,
      _quadAssets!,
    );
    if (mounted &&
        _menu &&
        _stashOpen &&
        !_along &&
        _besideOffers != result.tab.offers) {
      _besideOffers = result.tab.offers;
      await _fit();
    }
    return result;
  }

  bool _recording = false, _binding = false;
  late final _chatFile = File('${_file.parent.path}/chat.json');
  late GameShortcuts _chat;
  GameShortcuts _gameKeys(List<ChatBinding> commands) => GameShortcuts(
    commands,
    scanKey: _scanBound ? _scanKey : null,
    onScan: (_) => unawaited(_quickScan()),
    onGame: (game) {
      if (mounted && !_recording && !_binding && !_chatOpen) {
        _gameInput.arm(game, _key);
      }
    },
  );
  bool _chatOpen = false;

  Future<void> _configureChat() async {
    if (_chatOpen || _binding) return;
    if (_recording) _record(_target);
    _chatOpen = true;
    _autoHide.reset();
    try {
      final result = await showDialog<List<ChatBinding>>(
        context: _navigator.currentState!.overlay!.context,
        builder: (_) => ChatSettings(
          _chat.bindings,
          _key,
          menuKey: _menuKey,
          scanKey: _scanBound ? _scanKey : null,
        ),
      );
      if (result == null || !mounted) return;
      await _chat.stop();
      if (!mounted) return;
      _save(_chatFile, jsonEncode(result));
      _chat = _gameKeys(result)..start();
    } finally {
      _chatOpen = false;
    }
  }

  bool _badKey = false;
  String _display = '';
  late final _displayFile = File('${_file.parent.path}/display.txt');

  void _save(File file, String value) {
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(value);
    } on IOException {
      /* Session only. */
    }
  }

  void _pressed(HotKey key) {
    if (_chatOpen) return;
    if (_recording) {
      setState(() {
        _recording = false;
        _badKey = false;
      });
    } else if (!_binding && !_busy) {
      unawaited(_priceShortcut());
    }
  }

  Future<void> _priceShortcut() async {
    if (_menu && !_stashOpen) await _closeMenu(dismiss: true);
    if (mounted) await _check(copy: true);
  }

  void _record([ShortcutTarget target = ShortcutTarget.item]) {
    if (_binding) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _badKey = false;
      _recording = !_recording || _target != target;
      _target = target;
    });
  }

  Future<void> _bind(PhysicalKeyboardKey physical) async {
    if (_binding ||
        HotKeyModifier.values.any((m) => m.physicalKeys.contains(physical))) {
      return;
    }
    _binding = true;
    try {
      final candidate = pressedShortcut(physical);
      final target = _target;
      final old = _keyFor(target);
      final name = shortcutLabel(candidate, true);
      if (!_bound(target) || name != shortcutLabel(old, true)) {
        if (ShortcutTarget.values.any(
              (t) =>
                  t != target &&
                  _bound(t) &&
                  shortcutLabel(_keyFor(t), true) == name,
            ) ||
            _chat.bindings.any((b) => shortcutLabel(b.key, true) == name) ||
            !shortcutFree(candidate)) {
          setState(() => _badKey = true);
          return;
        }
        if (target == ShortcutTarget.scan) {
          await _chat.stop();
          if (!mounted) return;
          _scanKey = candidate;
          _scanBound = true;
          _chat = _gameKeys(_chat.bindings)..start();
          _save(_scanFile, jsonEncode(candidate.toJson()));
        } else {
          final menu = target == ShortcutTarget.menu;
          await registerShortcut(candidate, menu ? _menuPressed : _pressed);
          if (!mounted) {
            await hotKeyManager.unregister(candidate);
            return;
          }
          if (_bound(target)) await hotKeyManager.unregister(old);
          if (menu) {
            _menuKey = candidate;
            _menuBound = true;
          } else {
            _gameInput.stopPrice();
            _key = candidate;
          }
          _save(menu ? _menuFile : _hotkeyFile, jsonEncode(candidate.toJson()));
        }
      }
      if (mounted) {
        setState(() {
          _recording = false;
          _badKey = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _badKey = true);
    } finally {
      _binding = false;
    }
  }

  GlobalKey<ItemScreenState> _screen = GlobalKey();
  Map<String, dynamic>? _resume;
  final _navigator = GlobalKey<NavigatorState>();
  final _artwork = PoeArtwork();
  late final _market = LiveMarket(_artwork);
  PriceCheck? _result;
  Future<Uri?>? _icon;
  bool _copyFailed = false;
  bool _checked = false;
  bool? _preference;
  bool get _en => _preference ?? _result?.item.english ?? false;
  late final _settings =
      widget.settingsDirectory ??
      Directory(
        '${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}/ExileCheck',
      );
  late final _file = File('${_settings.path}/language.txt');

  String _currency = 'exalted';
  late final _currencyFile = File('${_file.parent.path}/rate.txt');
  void _chooseCurrency(String id) {
    setState(() => _currency = id);
    try {
      _currencyFile.parent.createSync(recursive: true);
      _currencyFile.writeAsStringSync(id);
    } on IOException {
      /* use the session preference */
    }
  }

  void _switch() {
    setState(() => _preference = !_en);
    widget.changeTray(_en);
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(_en ? 'en' : 'ru');
    } on IOException {
      // The session preference still works without writable local storage.
    }
  }

  bool _busy = false;
  bool _dragging = false;
  late final _autoHide = OverlayAutoHide(
    _close,
    keepOpen: () => keepCheckerOpen(_key),
  );

  void _configure(
    bool enabled,
    String unit, {
    bool? ritual,
    bool? vendor,
    bool? inventory,
    num? minimum,
    String? minimumCurrency,
  }) {
    _expedition.configure(enabled, unit);
    final favours = ritual ?? _offers.enabled(StashTab.favours);
    final shop = vendor ?? _offers.enabled(StashTab.vendor);
    final bag = inventory ?? _inventory.enabled(StashTab.inventory);
    _inventory.configureInventory(bag, unit);
    _offers.configure(
      ritual: favours,
      vendor: shop,
      currency: unit,
      minimum: minimum,
      minimumCurrency: minimumCurrency,
    );
    _save(
      _features,
      jsonEncode({
        'enabled': enabled,
        'currency': unit,
        'ritual': favours,
        'vendor': shop,
        'inventory': bag,
        'minimum': _offers.minimum,
        'minimumCurrency': _offers.minimumCurrency,
      }),
    );
    setState(() {});
  }

  void _menuPressed(HotKey key) {
    if (_chatOpen || _binding) return;
    if (_recording) {
      _record(_target);
      return;
    }
    if (!_menu && _closingMenu == null) {
      unawaited(_openMenu(game: GameInput.game()));
    }
  }

  Future<void> _openMenu({bool reveal = true, int? game}) async {
    if (_chatOpen || _binding || _busy || _closingMenu != null) return;
    _autoHide.reset();
    if (!_menu) {
      _busy = true;
      try {
        final keep = _result != null && await windowManager.isVisible();
        if (!mounted) return;
        final atlas = _atlas?.running == true;
        _atlas?.stop();
        _offers.pause(true);
        _inventory.pause(true);
        setState(() {
          _menu = true;
          _atlasOpen = atlas && reveal;
          _along = keep;
          _recording = false;
          _tradeOpen = false;
          _layout = null;
        });
        await windowManager.setPreventClose(true);
        await _fit();
      } finally {
        _busy = false;
      }
    }
    if (reveal && mounted && _menu && _closingMenu == null) {
      if (!_along && !_atlasOpen && game != null) {
        if (await _gameInput.showMenu(game, _menuKey)) return;
        if (!mounted) return;
        // Never steal focus back after a switch during asynchronous sizing.
        if (GameInput.game() != game) {
          _dismissMenu();
          return;
        }
      }
      if (!mounted || !_menu || _closingMenu != null) return;
      await windowManager.show();
      if (mounted && _menu && _closingMenu == null) await windowManager.focus();
    }
  }

  bool get _dismissibleMenu =>
      _menu &&
      !_atlasOpen &&
      !_stashOpen &&
      !_recording &&
      !_binding &&
      !_chatOpen &&
      !_busy &&
      !_openingScan &&
      !_dragging &&
      _closingMenu == null &&
      !(_navigator.currentState?.canPop() ?? false);

  void _dismissMenu() {
    if (_dismissibleMenu) unawaited(_closeMenu(dismiss: true));
  }

  Future<void> _closeMenu({bool dismiss = false}) {
    if (!_menu || _binding) return Future.value();
    return _closingMenu ??= _finishMenu(_along && !dismiss).whenComplete(() {
      _closingMenu = null;
    });
  }

  Future<void> _finishMenu(bool showItem) async {
    _gameInput.stopMenu();
    if (!showItem) await windowManager.hide();
    await windowManager.setPreventClose(false);
    if (!mounted) return;
    setState(() {
      _menu = _along = _recording = _stashOpen = _atlasOpen = false;
      _target = ShortcutTarget.item;
      _autoHide.reset();
    });
    _offers.pause(false);
    _inventory.pause(false);
    await _fit();
  }

  Future<void> _registerKeys() async {
    await registerShortcut(_key, _pressed);
    final name = shortcutLabel(_menuKey, true);
    if (!mounted ||
        name == shortcutLabel(_key, true) ||
        _chat.bindings.any((b) => shortcutLabel(b.key, true) == name) ||
        !shortcutFree(_menuKey)) {
      return;
    }
    try {
      await registerShortcut(_menuKey, _menuPressed);
      if (mounted) setState(() => _menuBound = true);
    } on PlatformException catch (error, stack) {
      diagnostics.error('menu-shortcut', error, stack);
    }
  }

  @override
  void initState() {
    super.initState();
    _gameInput.listen(
      dismiss: _dismissMenu,
      price: (code) {
        if (mounted && code == GameInput.movementTrigger(_key)) _pressed(_key);
      },
    );
    PriceOverlay.onReport((id) {
      if (mounted && !_menu) unawaited(_expedition.report(id, _en));
    });
    OfferOverlay.onCurrency(
      (unit) {
        if (mounted && !_menu && unit != _expedition.currency) {
          _configure(_expedition.enabled, unit);
        }
      },
      onReport: (id) {
        if (mounted && !_menu) unawaited(_offers.report(id, _en));
      },
    );
    try {
      if (_displayFile.existsSync()) {
        final saved = _displayFile.readAsStringSync().trim();
        if (const {'chaos', 'exalted', 'divine'}.contains(saved)) {
          _display = saved;
        }
      }
      if (_currencyFile.existsSync()) {
        final saved = _currencyFile.readAsStringSync().trim();
        if (DivineRates.choices.contains(saved)) _currency = saved;
      }
      if (_file.existsSync()) {
        _preference = _file.readAsStringSync().trim() == 'en';
        widget.changeTray(_en);
      }
    } on IOException {
      // Default to the clipboard language.
    }
    widget.updates.snapshot = _snapshot;
    try {
      if (_features.existsSync()) {
        final prefs = jsonDecode(_features.readAsStringSync());
        if (prefs case {
          'enabled': bool enabled,
          'currency': String unit,
        } when const {'chaos', 'exalted', 'divine'}.contains(unit)) {
          _expedition.configure(enabled, unit);
          _inventory.configureInventory(
            !prefs.containsKey('inventory') || prefs['inventory'] == true,
            unit,
          );
          _offers.configure(
            ritual: prefs['ritual'] == true,
            vendor: prefs['vendor'] == true,
            minimumCurrency: switch (prefs['minimumCurrency']) {
              'divine' => 'divine',
              'exalted' => 'exalted',
              _ => 'chaos',
            },
            minimum: switch (prefs['minimum'] ?? prefs['minimumChaos']) {
              num n when n >= 0 && n <= 999999 => n,
              _ => LiveOffers.defaultMinimum,
            },
            currency: unit,
          );
        }
      } else {
        _inventory.configureInventory(true, _expedition.currency);
      }
    } on Exception {
      // Damaged settings must never enable capture.
    }
    final scanName = shortcutLabel(_scanKey, true);
    final commands = ChatBinding.load(_chatFile, _key);
    _scanBound =
        scanName != shortcutLabel(_key, true) &&
        scanName != shortcutLabel(_menuKey, true) &&
        !commands.any((b) => shortcutLabel(b.key, true) == scanName) &&
        shortcutFree(_scanKey);
    _chat = _gameKeys(commands)..start();
    windowManager.addListener(this);
    final binding = _registerKeys();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await binding;
      if (!mounted) return;
      final launch = widget.launch;
      if (launch != null) {
        try {
          final raw = launch.readSession();
          if (raw != null) {
            final saved = jsonDecode(raw) as Map<String, dynamic>;
            final item = const ItemParser().tryParse(saved['item'] as String);
            if (item != null) {
              final asset = widget.assets.forItem(item);
              setState(() {
                _screen = GlobalKey();
                _resume = saved;
                _result = PriceCheck.fromCatalog(
                  item,
                  widget.catalog,
                  asset: asset,
                );
                _icon = asset == null ? _artwork.localIcon(_result!) : null;
                _checked = true;
              });
              widget.changeTray(_en);
              await _fit();
              await windowManager.show();
              await WidgetsBinding.instance.endOfFrame;
            }
          }
        } catch (error, stack) {
          diagnostics.error('resume', error, stack);
        }
        if (launch.rollback) diagnostics.event('rollback');
        unawaited(launch.ready());
      }
      final message = launch?.rollback == true
          ? (_en ? 'Previous version restored' : 'Возвращена предыдущая версия')
          : launch != null
          ? (_en ? 'Updated to v$appVersion' : 'Обновлено до v$appVersion')
          : (_en ? 'Running' : 'Запущен');
      try {
        await const MethodChannel('exile_check/startup').invokeMethod<void>(
          'show',
          'Exile Check  ·  $message  ·  ${shortcutLabel(_key, _en)}',
        );
      } on MissingPluginException {
        // Widget tests do not create native windows.
      }
    });
    HardwareKeyboard.instance.addHandler(_keyboard);
  }

  Future<String?> _snapshot() async {
    if (!await windowManager.isVisible()) return null;
    final saved = _screen.currentState?.snapshot();
    return saved == null ? null : jsonEncode(saved);
  }

  @override
  void dispose() {
    widget.updates.snapshot = null;
    _scanRequests.dispose();
    _gameInput.dispose();
    OfferOverlay.onCurrency(null);
    PriceOverlay.onReport(null);
    _offers.dispose();
    _inventory.dispose();
    _atlas?.dispose();
    _expedition.dispose();
    if (_menuBound) hotKeyManager.unregister(_menuKey);
    _chat.stop();
    _artwork.close();
    _market.close();
    _autoHide.reset();
    HardwareKeyboard.instance.removeHandler(_keyboard);
    windowManager.removeListener(this);
    hotKeyManager.unregister(_key);
    super.dispose();
  }

  bool _keyboard(KeyEvent event) {
    if (_chatOpen || event is! KeyDownEvent || event.synthesized) return false;
    if (_recording) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _record(_target);
      } else {
        _bind(event.physicalKey);
      }
      return true;
    }
    if (_menu && (_navigator.currentState?.canPop() ?? false)) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_menu && _stashOpen) return false;
      if (_menu) {
        unawaited(_closeMenu());
      } else {
        _close();
      }
      return true;
    }
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return false;
    }
    if (_scanBound &&
        event.physicalKey == _scanKey.physicalKey &&
        shortcutLabel(pressedShortcut(event.physicalKey), true) ==
            shortcutLabel(_scanKey, true)) {
      unawaited(_quickScan());
      return true;
    }
    if (_dismissibleMenu &&
        !HotKeyModifier.values.any(
          (m) => m.physicalKeys.contains(event.physicalKey),
        )) {
      _dismissMenu();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        HardwareKeyboard.instance.isControlPressed) {
      _check(copy: false);
      return true;
    }
    return false;
  }

  Future<void> _check({required bool copy}) async {
    if (_busy || _atlasOpen) return;
    _atlas?.stop();
    _busy = true;
    try {
      final refreshing =
          copy &&
          (!_menu || _along) &&
          _result != null &&
          await windowManager.isVisible();
      _autoHide.reset();
      final text = await (copy
          ? ClipboardService.captureItem(
              overlayFocused: await windowManager.isFocused(),
              onGame: (game) => _gameInput.begin(game, _key),
              valid: (s) => const ItemParser().tryParse(s) != null,
            )
          : ClipboardService.read());
      if (!mounted) return;
      _navigator.currentState?.popUntil((route) => route.isFirst);
      final item = const ItemParser().tryParse(text);
      if (refreshing && item == null) {
        setState(() => _copyFailed = true);
        await windowManager.focus();
        return;
      }
      final wasEnglish = _en;
      final asset = item == null ? null : widget.assets.forItem(item);
      setState(() {
        _along = _menu;
        _layout = null;
        _screen = GlobalKey();
        _resume = null;
        _tradeOpen = false;
        _result = item == null
            ? null
            : PriceCheck.fromCatalog(item, widget.catalog, asset: asset);
        _icon = _result == null || asset != null
            ? null
            : _artwork.localIcon(_result!);
        _checked = true;
        _copyFailed = text == null;
      });
      if (wasEnglish != _en) widget.changeTray(_en);
      await _fit();
      await windowManager.show();
      await windowManager.focus();
    } finally {
      _busy = false;
    }
  }

  OverlayLayout? _layout;
  bool _tradeOpen = false;

  Future<void> _resizeTrade(bool open) async {
    final layout = _layout;
    if (_menu ||
        _busy ||
        _tradeOpen == open ||
        layout == null ||
        layout.tradeWidth == 0) {
      return;
    }
    _tradeOpen = open;
    try {
      await windowManager.setSize(layout.bounds(open).size);
    } on PlatformException {
      _tradeOpen = !open;
    }
  }

  Future<void> _fit() async {
    try {
      final displays = await screenRetriever.getAllDisplays();
      if (displays.isEmpty) return;
      final pointer = await screenRetriever.getCursorScreenPoint();
      Rect areaOf(Display display) =>
          (display.visiblePosition ?? Offset.zero) &
          (display.visibleSize ?? display.size);
      final work =
          displays.map(areaOf).where((r) => r.contains(pointer)).firstOrNull ??
          areaOf(displays.first);
      if (_menu) {
        final width = math.min(
          work.width - 24,
          _atlasOpen
              ? 1180.0
              : _along
              ? 1120.0
              : _stashOpen
              ? 490.0
              : 520.0,
        );
        final height = math.min(
          work.height - 30,
          _atlasOpen
              ? 780.0
              : _along
              ? 800.0
              : _panelHeight,
        );
        await windowManager.setMinimumSize(const Size(420, 300));
        await windowManager.setBounds(
          Rect.fromCenter(
            center: _besideOffers && _stashOpen && !_along
                ? Offset(
                    math.min(
                      work.center.dx + width / 2 + 6,
                      work.right - width / 2 - 6,
                    ),
                    work.center.dy,
                  )
                : work.center,
            width: width,
            height: height,
          ),
        );
        return;
      }
      final item = _result?.item;
      final lines = item == null || _result!.ninjaOnly
          ? 0
          : Criterion.forSearch(
              item,
            ).fold<int>(0, (n, f) => n + f.parts.length);
      final small = item == null || _result!.ninjaOnly;
      final layout = OverlayLayout.fit(
        work,
        equipment: !small,
        lines: lines,
      );
      final next = layout.bounds(_tradeOpen);
      if (!mounted) return;
      setState(() => _layout = layout);
      await windowManager.setMinimumSize(
        Size(next.width, next.height.clamp(0, small ? 306.0 : 440.0)),
      );
      await windowManager.setBounds(next);
    } on PlatformException {
      // Keep the previous bounds if the display was disconnected.
    }
  }

  void _close() {
    if (_recording) _record(_target);
    _autoHide.reset();
    if (_menu) {
      if (_along) {
        setState(() => _along = false);
        unawaited(_fit());
      }
      return;
    }
    _resizeTrade(false);
    windowManager.hide();
  }

  @override
  void onWindowBlur() {
    if (_menu) {
      _dismissMenu();
      return;
    }
    if (_recording) _record(_target);
    if (!_busy && !_chatOpen) _autoHide.blur();
  }

  @override
  void onWindowFocus() => _autoHide.focus();

  Future<void> _drag() async {
    _dragging = true;
    try {
      await windowManager.startDragging();
    } finally {
      _dragging = false;
    }
  }

  @override
  Widget build(BuildContext context) => ExileUi(
    en: _en,
    assets: widget.assets,
    switchLanguage: _switch,
    child: MaterialApp(
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Segoe UI',
        colorScheme: const ColorScheme.dark(
          primary: Color(0xffe7c487),
          surface: Color(0xff202328),
        ),
        tooltipTheme: const TooltipThemeData(
          waitDuration: Duration(milliseconds: 300),
        ),
        scaffoldBackgroundColor: const Color(0xff14161a),
      ),
      builder: (_, child) => MouseRegion(
        onEnter: (_) => _autoHide.enter(),
        onExit: (_) {
          if (!_dragging && !_chatOpen && !_menu) _autoHide.exit();
        },
        child: DefaultAssetBundle(bundle: artworkBundle, child: child!),
      ),
      home: Builder(builder: _workspace),
    ),
  );

  HotKey _keyFor(ShortcutTarget target) => switch (target) {
    ShortcutTarget.menu => _menuKey,
    ShortcutTarget.item => _key,
    ShortcutTarget.scan => _scanKey,
  };

  bool _bound(ShortcutTarget target) => switch (target) {
    ShortcutTarget.menu => _menuBound,
    ShortcutTarget.item => true,
    ShortcutTarget.scan => _scanBound,
  };

  String _shortcut(ShortcutTarget target) {
    if (_recording && _target == target) {
      if (_badKey) return _en ? 'Unavailable · Esc' : 'Недоступно · Esc';
      return _en ? 'Press keys…' : 'Нажми клавиши…';
    }
    if (!_bound(target)) return _en ? 'Not assigned' : 'Не назначено';
    return shortcutLabel(_keyFor(target), _en);
  }

  Widget _workspace(BuildContext context) {
    if (_menu && _atlasOpen) {
      return AtlasPanel(
        session: _atlas!,
        onBack: () => _showAtlas(false),
        onClose: _closeMenu,
        onDrag: _drag,
        onStart: _menuBound ? _startAtlas : null,
        shortcut: _shortcut(ShortcutTarget.menu),
      );
    }
    final menu = _stashOpen
        ? StashPanel(
            key: ValueKey(_market.league),
            onBack: () => _showStash(false),
            onClose: _closeMenu,
            onDrag: _drag,
            file: (tab) => File(
              '${_file.parent.path}/stash/${tab == StashTab.currency ? "" : "${tab.name}/"}${Uri.encodeComponent(_market.league)}.json',
            ),
            assets: _quadAssets!,
            league: _market.league,
            scan: _scanStash,
            takeReportCrop: _scanner.takeReportCrop,
            scanRequests: _scanRequests,
            highlight: (slot, tab) => unawaited(
              StashHighlight.show(
                _scanner.viewport,
                slot,
                tab: tab,
                folderOffset: _scanner.folderOffset,
                layout: _scanner.layout,
              ),
            ),
            rates: _market.rates,
            quotes: _market.rewards,
          )
        : SettingsPanel(
            // onAtlas: () => _showAtlas(true),
            onStash: () => _showStash(true),
            expedition: _expedition,
            updates: widget.updates,
            league: _market.league,
            onConfigure: _configure,
            ritual: _offers.enabled(StashTab.favours),
            vendor: _offers.enabled(StashTab.vendor),
            inventory: _inventory.enabled(StashTab.inventory),
            onInventory: (value) => _configure(
              _expedition.enabled,
              _expedition.currency,
              inventory: value,
            ),
            minimum: _offers.minimum,
            minimumCurrency: _offers.minimumCurrency,
            onMinimum: (value, currency) => _configure(
              _expedition.enabled,
              _expedition.currency,
              minimum: value,
              minimumCurrency: currency,
            ),
            onRitual: (value) => _configure(
              _expedition.enabled,
              _expedition.currency,
              ritual: value,
            ),
            onVendor: (value) => _configure(
              _expedition.enabled,
              _expedition.currency,
              vendor: value,
            ),
            onClose: _closeMenu,
            onDrag: _drag,
            onChat: _configureChat,
            itemKey: _shortcut(ShortcutTarget.item),
            menuKey: _shortcut(ShortcutTarget.menu),
            scanKey: _shortcut(ShortcutTarget.scan),
            onBind: _record,
          );
    if (_menu && !_along) return menu;
    final checker = ItemScreen(
      key: _screen,
      onMenu: _openMenu,
      menuTip:
          '${context.tr("Меню", "Menu")} · ${_shortcut(ShortcutTarget.menu)}',
      updates: widget.updates,
      onLeague: () => setState(() {}),
      resume: _resume,
      layout: _layout,
      onTradeOpen: _resizeTrade,
      copyFailed: _copyFailed,
      currency: _currency,
      display: _display,
      onDisplay: (v) {
        _display = v;
        _save(_displayFile, v);
      },
      onBind: _record,
      onChat: _configureChat,
      recording: _recording,
      hotkey: _shortcut(ShortcutTarget.item),
      onCurrency: _chooseCurrency,
      check: _result,
      artwork: _icon,
      uniqueArtwork: _artwork.localIcon,
      market: _market,
      error: !_checked || _result != null
          ? null
          : _copyFailed
          ? (_en
                ? 'Copy failed. Hover over the item and try again.'
                : 'Не удалось скопировать предмет. Наведи курсор и повтори.')
          : (_en
                ? 'Paste item text from PoE 2 in English or Russian.'
                : 'Нужен текст предмета из PoE 2 на русском или английском.'),
      onPaste: () => _check(copy: false),
      onDrag: _drag,
      onClose: _close,
    );
    if (!_menu) return checker;
    return LayoutBuilder(
      builder: (_, box) {
        final width = math.max(950.0, box.maxWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: box.maxHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 450,
                  height: math.min(_panelHeight, box.maxHeight),
                  child: TapRegion(
                    onTapOutside: (_) {
                      if (_dismissibleMenu) unawaited(_closeMenu());
                    },
                    child: menu,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(child: checker),
              ],
            ),
          ),
        );
      },
    );
  }
}
