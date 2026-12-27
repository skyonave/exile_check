import 'dart:convert';
import 'dart:io';
import 'package:exile_check/services/chat_bindings.dart';
import 'package:exile_check/services/shortcut.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:win32/win32.dart' as win;

void main() {
  test('Alt+V keeps the checker open between presses while Alt is down', () {
    final key = HotKey(
      key: PhysicalKeyboardKey.keyV,
      modifiers: [HotKeyModifier.alt],
    );
    expect(shortcutCode(key), win.VK_V);
    final held = <int>{win.VK_MENU};
    expect(keepCheckerOpen(key, down: held.contains), isTrue);
    expect(keepCheckerOpen(defaultShortcut(), down: held.contains), isFalse);
    held.clear();
    expect(keepCheckerOpen(key, down: held.contains), isFalse);
    held.add(win.VK_CONTROL);
    expect(keepCheckerOpen(key, down: held.contains), isTrue);
  });

  testWidgets('F5 always reaches the Windows plugin as an empty list', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('legacy-bindings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/chat.json');
    final fresh = ChatBinding.load(file, defaultShortcut()).single.key;
    final legacy = HotKey(key: PhysicalKeyboardKey.f5);
    file.writeAsStringSync(jsonEncode([ChatBinding(legacy, '/hideout')]));
    final restored = ChatBinding.load(file, defaultShortcut()).single.key;
    file.writeAsStringSync(jsonEncode(legacy.toJson()));
    final checker = loadShortcut(file);
    for (final key in [fresh, restored, checker]) {
      expect(key.toJson()['modifiers'], isEmpty);
      expect(shortcutCode(key), 0x74);
    }

    const channel = 'dev.leanflutter.plugins/hotkey_manager';
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('${channel}_event'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(const MethodChannel(channel), (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    for (final key in [fresh, restored, checker, legacy, defaultShortcut()]) {
      await registerShortcut(key, (_) {});
      await hotKeyManager.unregister(key);
      expect(calls.first.method, 'register');
      expect(
        calls.first.arguments['modifiers'],
        key.modifiers == null || key.modifiers!.isEmpty ? [] : ['control'],
      );
      expect(calls.first.arguments['keyCode'], shortcutCode(key));
      expect(calls.last.method, 'unregister');
      expect(
        calls.first.arguments['identifier'],
        calls.last.arguments['identifier'],
      );
      calls.clear();
    }
    expect(
      () => registerShortcut(HotKey(key: PhysicalKeyboardKey.keyC), (_) {}),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, isEmpty);
  });

  test(
    'Windows shortcut supports a physical key across layouts and survives restart',
    () {
      expect(shortcutCode(defaultShortcut()), 0xc0);
      expect(shortcutLabel(defaultShortcut(), false), 'Ctrl+Ё');
      expect(shortcutLabel(defaultShortcut(), true), 'Ctrl+`');
      final file = File(
        '${Directory.systemTemp.createTempSync('shortcut-').path}/hotkey.json',
      );
      addTearDown(() => file.parent.deleteSync(recursive: true));
      final key = HotKey(
        key: PhysicalKeyboardKey.keyD,
        modifiers: [HotKeyModifier.control, HotKeyModifier.shift],
      );
      file.writeAsStringSync(jsonEncode(key.toJson()));
      expect(shortcutLabel(loadShortcut(file), true), 'Ctrl+Shift+D');
      expect(shortcutCode(loadShortcut(file)), 0x44);
      file.writeAsStringSync('invalid');
      expect(shortcutLabel(loadShortcut(file), false), 'Ctrl+Ё');
    },
  );
  test('avoid copy loops, plain text keys and reserved shortcuts', () {
    for (final key in [
      PhysicalKeyboardKey.keyC,
      PhysicalKeyboardKey.keyV,
      PhysicalKeyboardKey.escape,
      PhysicalKeyboardKey.f12,
    ]) {
      expect(
        shortcutCode(HotKey(key: key, modifiers: [HotKeyModifier.control])),
        isNull,
      );
    }
    expect(shortcutCode(HotKey(key: PhysicalKeyboardKey.keyD)), isNull);
    expect(shortcutCode(HotKey(key: PhysicalKeyboardKey.f5)), 0x74);
  });
}
