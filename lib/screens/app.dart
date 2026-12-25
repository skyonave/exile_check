import 'dart:async';
import '../services/diagnostics.dart';
import '../services/release_updates.dart';
import '../services/update_controller.dart';
import '../services/update_package.dart';
import 'update_strip.dart';
import 'overlay_layout.dart';
import '../services/chat_bindings.dart';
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
  });
  final TradeAssets assets;
  final UpdateController updates;
  final UpdateLaunch? launch;
  final ValueChanged<bool> changeTray;

  final ItemCatalog catalog;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WindowListener {
  late final _hotkeyFile = File('${_file.parent.path}/hotkey.json');
  late HotKey _key = loadShortcut(_hotkeyFile);
  bool _recording = false, _binding = false;
  late final _chatFile = File('${_file.parent.path}/chat.json');
  late ChatShortcuts _chat = ChatShortcuts(ChatBinding.load(_chatFile, _key));
  bool _chatOpen = false;

  Future<void> _configureChat() async {
    if (_chatOpen || _binding) return;
    if (_recording) _record();
    _chatOpen = true;
    _autoHide.reset();
    try {
      final result = await showDialog<List<ChatBinding>>(
        context: _navigator.currentState!.overlay!.context,
        builder: (_) => ChatSettings(_chat.bindings, _key),
      );
      if (result == null || !mounted) return;
      await _chat.stop();
      if (!mounted) return;
      _save(_chatFile, jsonEncode(result));
      _chat = ChatShortcuts(result)..start();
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
    } else if (!_binding) {
      _check(copy: true);
    }
  }

  void _record() {
    if (_binding) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _badKey = false;
      _recording = !_recording;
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
      if (shortcutLabel(candidate, true) != shortcutLabel(_key, true)) {
        if (_chat.bindings.any(
              (b) =>
                  shortcutLabel(b.key, true) == shortcutLabel(candidate, true),
            ) ||
            !shortcutFree(candidate)) {
          setState(() => _badKey = true);
          return;
        }
        await registerShortcut(candidate, _pressed);
        if (!mounted) {
          await hotKeyManager.unregister(candidate);
          return;
        }
        final old = _key;
        _key = candidate;
        _save(_hotkeyFile, jsonEncode(_key.toJson()));
        await hotKeyManager.unregister(old);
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
  late bool _offer;
  final _navigator = GlobalKey<NavigatorState>();
  final _artwork = PoeArtwork();
  late final _market = LiveMarket(_artwork);
  PriceCheck? _result;
  Future<Uri?>? _icon;
  bool _copyFailed = false;
  bool _checked = false;
  bool? _preference;
  bool get _en => _preference ?? _result?.item.english ?? false;
  final _file = File(
    '${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}/ExileCheck/language.txt',
  );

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
  late final _autoHide = OverlayAutoHide(_close);

  @override
  void initState() {
    super.initState();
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
    _offer = widget.updates.available != null;
    widget.updates.addListener(_offerChanged);
    widget.updates.snapshot = _snapshot;
    _chat.start();
    windowManager.addListener(this);
    final binding = registerShortcut(_key, _pressed);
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
                _result = PriceCheck(
                  item,
                  widget.catalog.lookup(item),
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

  void _offerChanged() {
    final show = widget.updates.available != null;
    if (_offer == show || !mounted) return;
    setState(() => _offer = show);
    if (!_busy) unawaited(_fit());
  }

  @override
  void dispose() {
    widget.updates.removeListener(_offerChanged);
    widget.updates.snapshot = null;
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
    if (_chatOpen || event is! KeyDownEvent) return false;
    if (_recording) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _record();
      } else {
        _bind(event.physicalKey);
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return true;
    }
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        HardwareKeyboard.instance.isControlPressed) {
      _check(copy: false);
      return true;
    }
    return false;
  }

  Future<void> _check({required bool copy}) async {
    if (_busy) return;
    _busy = true;
    try {
      final refreshing =
          copy && _result != null && await windowManager.isVisible();
      _autoHide.reset();
      final text = await (copy
          ? ClipboardService.captureItem(
              overlayFocused: await windowManager.isFocused(),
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
        _layout = null;
        _screen = GlobalKey();
        _resume = null;
        _tradeOpen = false;
        _result = item == null
            ? null
            : PriceCheck(item, widget.catalog.lookup(item), asset: asset);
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
    if (_busy ||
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
      final item = _result?.item;
      final lines = item == null || _result!.exchange
          ? 0
          : Criterion.from(item).fold<int>(0, (n, f) => n + f.parts.length);
      final small = item == null || _result!.ninjaOnly;
      final layout = OverlayLayout.fit(
        work,
        equipment: !small,
        lines: lines,
        noticeHeight: _offer ? UpdateStrip.height + UpdateStrip.gap : 0,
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
    if (_recording) _record();
    _autoHide.reset();
    _resizeTrade(false);
    windowManager.hide();
  }

  @override
  void onWindowBlur() {
    if (_recording) _record();
    if (!_busy) _autoHide.blur();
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
          if (!_dragging && !_chatOpen) _autoHide.exit();
        },
        child: child,
      ),
      home: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_offer) ...[
            SizedBox(
              width: _layout?.editor.width ?? double.infinity,
              child: UpdateStrip(widget.updates),
            ),
            const SizedBox(height: UpdateStrip.gap),
          ],
          Expanded(
            child: ItemScreen(
              key: _screen,
              resume: _resume,
              layout: _layout,
              onTradeOpen: _resizeTrade,
              refreshFailed: _copyFailed && _result != null,
              currency: _currency,
              display: _display,
              onDisplay: (v) {
                _display = v;
                _save(_displayFile, v);
              },
              onBind: _record,
              onChat: _configureChat,
              recording: _recording,
              hotkey: _recording
                  ? _badKey
                        ? (_en ? 'Unavailable · Esc' : 'Недоступно · Esc')
                        : (_en ? 'Press keys…' : 'Нажми клавиши…')
                  : shortcutLabel(_key, _en),
              onCurrency: _chooseCurrency,
              check: _result,
              artwork: _icon,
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
            ),
          ),
        ],
      ),
    ),
  );
}
