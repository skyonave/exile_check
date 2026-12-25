import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

final class ClipboardService {
  static Future<String?> read() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on PlatformException {
      return null;
    }
  }

  static HWND? _source;

  // Return focus only to the last successful source under the pointer.
  static Future<String?> captureItem({
    required bool overlayFocused,
    required bool Function(String) valid,
  }) async {
    final target = overlayFocused ? _source : GetForegroundWindow();
    if (target == null || !IsWindow(target)) return null;
    if (overlayFocused) {
      final point = calloc<POINT>();
      try {
        if (!GetCursorPos(point).value ||
            GetAncestor(WindowFromPoint(point.ref), GA_ROOT) != target) {
          return null;
        }
      } finally {
        calloc.free(point);
      }
      if (!SetForegroundWindow(target)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 45));
    }
    if (GetForegroundWindow() != target) return null;
    // A held Alt/Shift would change the game's copy command.
    for (var i = 0; i < 100 && _extraModifier; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    if (_extraModifier || GetForegroundWindow() != target) return null;
    final text = await capture();
    if (text != null && valid(text)) _source = target;
    return text;
  }

  static Future<String?> capture() => captureOnce(
    sequence: GetClipboardSequenceNumber,
    copy: _sendCopy,
    readText: read,
  );

  // Wait on a version counter only. Never read old contents as a fallback.
  static Future<String?> captureOnce({
    required int Function() sequence,
    required bool Function() copy,
    required Future<String?> Function() readText,
  }) async {
    final before = sequence();
    if (before == 0 || !copy()) return null;

    for (var attempt = 0; attempt < 30; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 12));
      final after = sequence();
      if (after != 0 && after != before) return readText();
    }
    return null;
  }

  static bool get _extraModifier =>
      (GetAsyncKeyState(VK_MENU) | GetAsyncKeyState(VK_SHIFT)) & 0x8000 != 0;
  static bool _sendCopy() {
    // Don't release the user's Ctrl if it is still down from the hotkey.
    final ctrlHeld = GetAsyncKeyState(VK_CONTROL) & 0x8000 != 0;
    final keys = [
      if (!ctrlHeld) VK_LCONTROL,
      VK_C,
      VK_C,
      if (!ctrlHeld) VK_LCONTROL,
    ];
    final inputs = calloc<INPUT>(keys.length);
    try {
      for (var i = 0; i < keys.length; i++) {
        inputs[i].type = INPUT_KEYBOARD;
        inputs[i].ki.wVk = keys[i];
        if (i >= keys.length ~/ 2) inputs[i].ki.dwFlags = KEYEVENTF_KEYUP;
      }
      return SendInput(keys.length, inputs, sizeOf<INPUT>()).value ==
          keys.length;
    } finally {
      calloc.free(inputs);
    }
  }
}
