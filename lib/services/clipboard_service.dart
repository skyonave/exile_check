import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';
import 'chat_bindings.dart' show isGameWindow;

final class ClipboardService {
  static Future<String?> read() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException {
      return null;
    }
  }

  static HWND? _source;

  // The settings menu may be opened before the very first item check.
  // Only return focus to a known source or a verified game under the pointer.
  static Future<String?> captureItem({
    required bool overlayFocused,
    required bool Function(String) valid,
    Future<void> Function(int game)? onGame,
  }) async {
    var target = GetForegroundWindow();
    if (overlayFocused) {
      final point = calloc<POINT>();
      try {
        if (!GetCursorPos(point).value) return null;
        target = GetAncestor(WindowFromPoint(point.ref), GA_ROOT);
        if (target != _source && !isGameWindow(target)) return null;
      } finally {
        calloc.free(point);
      }
      if (!IsWindow(target) || !SetForegroundWindow(target)) return null;
    }
    if (onGame != null && isGameWindow(target)) {
      await onGame(target.address);
    }
    if (overlayFocused) {
      await Future<void>.delayed(const Duration(milliseconds: 45));
    }
    if (!IsWindow(target) || GetForegroundWindow() != target) return null;
    final text = await captureOnce(
      sequence: GetClipboardSequenceNumber,
      copy: () => GetForegroundWindow() == target && _sendCopy(),
      readText: read,
    );
    if (text != null && valid(text)) _source = target;
    return text;
  }

  // A zero initial sequence must not prevent the first copy. Only read
  // after a new, nonzero sequence so we never fall back to an old item.
  static Future<String?> captureOnce({
    required int Function() sequence,
    required bool Function() copy,
    required Future<String?> Function() readText,
  }) async {
    final before = sequence();
    if (!copy()) return null;

    for (var attempt = 0; attempt < 30; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 12));
      final after = sequence();
      if (after == 0 || after == before) continue;
      // The writer may still hold the clipboard or be adding text formats.
      final text = await readText();
      if (text != null && text.trim().isNotEmpty) return text;
    }
    return null;
  }

  // Keep the entire sequence in one SendInput batch, including restoration.
  // Ctrl masks the Alt release and stays down if the user was holding it.
  @visibleForTesting
  static List<(VIRTUAL_KEY, KEYBD_EVENT_FLAGS)> copyKeys(
    bool Function(VIRTUAL_KEY) down,
  ) {
    final ctrlHeld = down(VK_CONTROL);
    final shifts = [VK_LSHIFT, VK_RSHIFT].where(down).toList();
    final alts = [VK_LMENU, VK_RMENU].where(down).toList();
    const press = KEYBD_EVENT_FLAGS(0);
    final keys = [
      for (final shift in shifts) (shift, KEYEVENTF_KEYUP),
      if (!ctrlHeld) (VK_LCONTROL, press),
      for (final alt in alts) (alt, KEYEVENTF_KEYUP),
      (VK_C, press),
      (VK_C, KEYEVENTF_KEYUP),
      for (final alt in alts.reversed) (alt, press),
      if (!ctrlHeld) (VK_LCONTROL, KEYEVENTF_KEYUP),
      for (final shift in shifts.reversed) (shift, press),
    ];
    return [
      for (final (key, flags) in keys)
        (key, key == VK_RMENU ? flags | KEYEVENTF_EXTENDEDKEY : flags),
    ];
  }

  static bool _sendCopy() {
    final keys = copyKeys((key) => GetAsyncKeyState(key) & 0x8000 != 0);
    final inputs = calloc<INPUT>(keys.length);
    try {
      for (var i = 0; i < keys.length; i++) {
        inputs[i].type = INPUT_KEYBOARD;
        inputs[i].ki.wVk = keys[i].$1;
        inputs[i].ki.dwFlags = keys[i].$2;
      }
      return SendInput(keys.length, inputs, sizeOf<INPUT>()).value ==
          keys.length;
    } finally {
      calloc.free(inputs);
    }
  }
}
