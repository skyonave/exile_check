import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:win32/win32.dart' as win;
import 'chat_bindings.dart';
import 'diagnostics.dart';
import 'shortcut.dart';

/// Only verified PoE windows can start a passive menu or a movement guard.
class GameInput {
  static const _channel = MethodChannel('exile_check/game_input');
  int _menuId = 0;

  void listen({
    required void Function() dismiss,
    required void Function(int) price,
  }) {
    _channel.setMethodCallHandler((call) async {
      final value = call.arguments;
      if (value is! int) return;
      if (call.method == 'dismiss' && value == _menuId) dismiss();
      if (call.method == 'price') price(value);
    });
  }

  static int? game() {
    if (!Platform.isWindows) return null;
    final window = win.GetForegroundWindow();
    return isGameWindow(window) ? window.address : null;
  }

  static int modifiers(HotKey key) {
    final mods = key.modifiers ?? const [];
    return (mods.contains(HotKeyModifier.alt) ? 1 : 0) |
        (mods.contains(HotKeyModifier.control) ? 2 : 0) |
        (mods.contains(HotKeyModifier.shift) ? 4 : 0);
  }

  static int? movementTrigger(HotKey key) {
    if (modifiers(key) & 2 == 0) return null;
    final code = shortcutCode(key);
    return const {win.VK_W, win.VK_A, win.VK_S, win.VK_D}.contains(code)
        ? code
        : null;
  }

  Future<bool> _call(String method, [List<int>? args]) async {
    if (!Platform.isWindows) return false;
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error, stack) {
      diagnostics.error('game-input', error, stack);
      return false;
    }
  }

  Future<bool> showMenu(int game, HotKey key) =>
      _call('menu', [game, shortcutCode(key) ?? 0, ++_menuId]);

  void stopMenu() {
    ++_menuId;
    unawaited(_call('stopMenu'));
  }

  void arm(int game, HotKey key) {
    final code = movementTrigger(key);
    if (code != null) unawaited(_call('arm', [game, code, modifiers(key)]));
  }

  Future<void> begin(int game, HotKey key) async {
    await _call('begin', [game, movementTrigger(key) ?? 0, modifiers(key)]);
  }

  void stopPrice() => unawaited(_call('stopPrice'));

  void dispose() {
    _channel.setMethodCallHandler(null);
    stopMenu();
    stopPrice();
  }
}
