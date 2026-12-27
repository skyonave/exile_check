import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:win32/win32.dart' as win;

enum ShortcutTarget { item, menu, scan }

bool _pressed(int code) => win.GetAsyncKeyState(code) & 0x8000 != 0;

bool keepCheckerOpen(HotKey key, {bool Function(int) down = _pressed}) {
  final modifiers = key.modifiers ?? const [];
  return down(win.VK_CONTROL) ||
      (modifiers.contains(HotKeyModifier.alt) && down(win.VK_MENU)) ||
      (modifiers.contains(HotKeyModifier.shift) && down(win.VK_SHIFT));
}

HotKey pressedShortcut(PhysicalKeyboardKey physical) => HotKey(
  key: physical,
  modifiers: [
    for (final m in [
      HotKeyModifier.control,
      HotKeyModifier.alt,
      HotKeyModifier.shift,
      HotKeyModifier.meta,
    ])
      if (m.isModifierPressed) m,
  ],
);

HotKey defaultShortcut() => HotKey(
  key: PhysicalKeyboardKey.backquote,
  modifiers: [HotKeyModifier.control],
);

HotKey menuShortcut() => HotKey(
  key: PhysicalKeyboardKey.space,
  modifiers: [HotKeyModifier.control],
);

HotKey scanShortcut() => HotKey(
  key: PhysicalKeyboardKey.keyQ,
  modifiers: [HotKeyModifier.control],
);

String shortcutLabel(HotKey key, bool en) => [
  if (key.modifiers?.contains(HotKeyModifier.control) == true) 'Ctrl',
  if (key.modifiers?.contains(HotKeyModifier.alt) == true) 'Alt',
  if (key.modifiers?.contains(HotKeyModifier.shift) == true) 'Shift',
  key.physicalKey == PhysicalKeyboardKey.space
      ? 'Space'
      : key.physicalKey == PhysicalKeyboardKey.backquote && !en
      ? 'Ё'
      : key.physicalKey.keyLabel,
].join('+');

int? shortcutCode(HotKey key) {
  final mods = key.modifiers ?? [];
  final physical = key.physicalKey;
  if (key.scope != HotKeyScope.system ||
      mods.any(
        (m) => !const {
          HotKeyModifier.control,
          HotKeyModifier.shift,
          HotKeyModifier.alt,
        }.contains(m),
      )) {
    return null;
  }
  if (mods.isEmpty &&
      !RegExp(r'^F([1-9]|1[01])$').hasMatch(physical.keyLabel)) {
    return null;
  }
  if (HotKeyModifier.values.any((m) => m.physicalKeys.contains(physical)) ||
      {
        PhysicalKeyboardKey.escape,
        PhysicalKeyboardKey.f12,
      }.contains(physical)) {
    return null;
  }
  if (mods.contains(HotKeyModifier.control) &&
      {
        PhysicalKeyboardKey.keyC,
        PhysicalKeyboardKey.keyV,
      }.contains(physical)) {
    return null;
  }
  if (mods.contains(HotKeyModifier.alt) && physical == PhysicalKeyboardKey.f4) {
    return null;
  }
  return kWindowsToLogicalKey.entries
      .where((e) => e.value == key.logicalKey)
      .firstOrNull
      ?.key;
}

// The Windows plugin reads modifiers with std::get<EncodableList>. A null
// value terminates the process before Dart can receive a PlatformException.
HotKey systemShortcut(HotKey key) => HotKey(
  key: key.physicalKey,
  modifiers: key.modifiers ?? const <HotKeyModifier>[],
  identifier: key.identifier,
  scope: key.scope,
);

Future<void> registerShortcut(HotKey key, void Function(HotKey) onPress) {
  if (shortcutCode(key) == null) {
    throw PlatformException(code: 'invalid-shortcut');
  }
  return hotKeyManager.register(systemShortcut(key), keyDownHandler: onPress);
}

HotKey loadShortcut(File file, {HotKey Function() fallback = defaultShortcut}) {
  try {
    if (file.existsSync()) {
      final saved = HotKey.fromJson(jsonDecode(file.readAsStringSync()));
      if (shortcutCode(saved) != null) return systemShortcut(saved);
    }
  } catch (_) {
    /* Invalid or obsolete shortcut. */
  }
  return fallback();
}

// The Windows plugin doesn't propagate RegisterHotKey's failure.
bool shortcutFree(HotKey candidate) {
  final code = shortcutCode(candidate);
  if (code == null) return false;
  final mods = candidate.modifiers ?? [];
  final mask =
      (mods.contains(HotKeyModifier.alt) ? 1 : 0) |
      (mods.contains(HotKeyModifier.control) ? 2 : 0) |
      (mods.contains(HotKeyModifier.shift) ? 4 : 0);
  const probe = 0x5E14;
  if (!win.RegisterHotKey(
    null,
    probe,
    win.HOT_KEY_MODIFIERS(mask),
    code,
  ).value) {
    return false;
  }
  return win.UnregisterHotKey(null, probe).value;
}
