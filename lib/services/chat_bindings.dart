import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:win32/win32.dart' as win;
import 'diagnostics.dart';
import 'shortcut.dart';

class ChatBinding {
  const ChatBinding(this.key, this.command);
  final HotKey key;
  final String command;

  static bool valid(String text) =>
      text.length <= 160 &&
      RegExp(
        r'^/[a-zA-Zа-яА-ЯёЁ][a-zA-Zа-яА-ЯёЁ0-9_]*(?: [^/\x00-\x1f\x7f\u2028\u2029]+)?$',
      ).hasMatch(text);
  static List<ChatBinding> load(File file, HotKey checker) {
    final used = {shortcutLabel(checker, true)};
    if (!file.existsSync()) {
      final key = HotKey(key: PhysicalKeyboardKey.f5, modifiers: const []);
      return used.contains('F5') ? [] : [ChatBinding(key, '/hideout')];
    }
    final bindings = <ChatBinding>[];
    try {
      final data = jsonDecode(file.readAsStringSync()) as List;
      for (final entry in data) {
        try {
          final saved = HotKey.fromJson(entry['key']);
          final key = HotKey(
            key: saved.physicalKey,
            modifiers: saved.modifiers ?? const [],
          );
          final command = entry['command'] as String;
          if (valid(command) &&
              shortcutCode(key) != null &&
              used.add(shortcutLabel(key, true))) {
            bindings.add(ChatBinding(key, command));
          }
        } catch (_) {
          /* Ignore obsolete keys. */
        }
      }
    } catch (_) {
      /* Do not activate arbitrary defaults after a read error. */
    }
    return bindings;
  }

  Map<String, dynamic> toJson() => {'key': key.toJson(), 'command': command};
}

// Check the foreground window before registering, and again before input.
// The command never passes through the user's clipboard.
bool isPoe2(String title, String executable) =>
    title.trim() == 'Path of Exile 2' &&
    RegExp(
      r'^PathOfExile2?(?:_x64)?(?:Steam|EGS|Epic)?\.exe$',
      caseSensitive: false,
    ).hasMatch(executable);

bool isGameWindow(win.HWND window) => using((arena) {
  final buffer = arena<Uint16>(1024);
  final str = win.PWSTR(buffer.cast());
  final count = win.GetWindowText(window, str, 1024).value;
  if (count == 0) return false;
  final title = String.fromCharCodes(buffer.asTypedList(count));
  if (title.trim() != 'Path of Exile 2') return false;
  final pid = arena<Uint32>();
  win.GetWindowThreadProcessId(window, pid);
  final process = win.OpenProcess(
    win.PROCESS_QUERY_LIMITED_INFORMATION,
    false,
    pid.value,
  ).value;
  if (!process.isValid) return false;
  try {
    final size = arena<Uint32>()..value = 1024;
    if (!win.QueryFullProcessImageName(
      process,
      const win.PROCESS_NAME_FORMAT(0),
      str,
      size,
    ).value) {
      return false;
    }
    return isPoe2(
      title,
      String.fromCharCodes(buffer.asTypedList(size.value)).split(r'\').last,
    );
  } finally {
    process.close();
  }
});

class GameShortcuts {
  GameShortcuts(
    this.bindings, {
    required this.scanKey,
    required this.onScan,
    this.onGame,
  });
  final void Function(int window)? onGame;
  final HotKey? scanKey;
  final void Function(HotKey) onScan;
  final List<ChatBinding> bindings;
  final _registered = <HotKey>[];
  Timer? _timer;
  Future<void>? _pending;
  bool _sending = false;
  win.HWND? _last;
  void start() {
    if (_timer != null ||
        (bindings.isEmpty && scanKey == null && onGame == null) ||
        !Platform.isWindows) {
      return;
    }
    _timer = Timer.periodic(const Duration(milliseconds: 180), (_) => _sync());
    _sync();
  }

  void _sync() {
    if (_pending != null || _timer == null) return;
    final current = win.GetForegroundWindow();
    if (current == _last) return;
    _last = current;
    _pending = _update(current).whenComplete(() => _pending = null);
  }

  Future<void> _update(win.HWND current) async {
    try {
      if (!isGameWindow(current)) {
        await _clear();
      } else {
        onGame?.call(current.address);
        if (_registered.isNotEmpty) return;
        final key = scanKey;
        if (key != null && _timer != null && shortcutFree(key)) {
          await registerShortcut(key, (k) {
            if (_timer != null && isGameWindow(win.GetForegroundWindow())) {
              onScan(k);
            }
          });
          _registered.add(key);
        }
        for (final b in bindings) {
          if (_timer == null || win.GetForegroundWindow() != current) break;
          if (!shortcutFree(b.key)) continue;
          await registerShortcut(b.key, (_) => _send(b));
          _registered.add(b.key);
        }
      }
    } on PlatformException catch (error, stack) {
      diagnostics.error('chat-shortcut', error, stack);
      _last = null;
    }
  }

  Future<void> _clear() async {
    while (_registered.isNotEmpty) {
      await hotKeyManager.unregister(_registered.removeLast());
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await _pending;
    await _clear();
  }

  Future<void> _send(ChatBinding b) async {
    if (_sending || _timer == null || !ChatBinding.valid(b.command)) return;
    final target = win.GetForegroundWindow();
    if (!isGameWindow(target)) return;
    _sending = true;
    try {
      final trigger = win.VIRTUAL_KEY(shortcutCode(b.key)!);
      bool down(win.VIRTUAL_KEY key) => win.GetAsyncKeyState(key) & 0x8000 != 0;
      // One physical release, one command. Ignore Windows autorepeat.
      while (down(trigger) ||
          down(win.VK_CONTROL) ||
          down(win.VK_SHIFT) ||
          down(win.VK_MENU)) {
        if (_timer == null || win.GetForegroundWindow() != target) return;
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      if (_timer == null ||
          win.GetForegroundWindow() != target ||
          !isGameWindow(target)) {
        return;
      }
      final units = b.command.codeUnits;
      final count = units.length * 2 + 4;
      final input = calloc<win.INPUT>(count);
      try {
        for (var i = 0; i < count; i++) {
          final enter = i < 2 || i >= count - 2;
          input[i].type = win.INPUT_KEYBOARD;
          if (enter) {
            input[i].ki.wVk = win.VK_RETURN;
          } else {
            input[i].ki.wScan = units[(i - 2) ~/ 2];
          }
          input[i].ki.dwFlags = win.KEYBD_EVENT_FLAGS(
            (enter ? 0 : 4) | (i.isOdd ? 2 : 0),
          );
        }
        if (win.GetForegroundWindow() == target) {
          win.SendInput(count, input, sizeOf<win.INPUT>());
        }
      } finally {
        calloc.free(input);
      }
    } finally {
      _sending = false;
    }
  }
}
