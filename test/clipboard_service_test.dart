import 'package:exile_check/services/clipboard_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win32/win32.dart';

void main() {
  testWidgets('first hotkey copies even with a zero initial sequence', (
    tester,
  ) async {
    var version = 0;
    var copies = 0;
    final result = ClipboardService.captureOnce(
      sequence: () => version,
      copy: () {
        copies++;
        return true;
      },
      readText: () async => version == 1 ? 'first item' : fail('stale read'),
    );
    await tester.pump(const Duration(milliseconds: 12));
    version = 1;
    await tester.pump(const Duration(milliseconds: 12));
    expect(await result, 'first item');
    expect(copies, 1);
  });

  testWidgets('waits for text after a clipboard change without copying twice', (
    tester,
  ) async {
    var version = 7;
    final responses = <String?>[null, '  ', 'new item'];
    final result = ClipboardService.captureOnce(
      sequence: () => version,
      copy: () {
        version++;
        return true;
      },
      readText: () async => responses.removeAt(0),
    );
    await tester.pump(const Duration(milliseconds: 48));
    expect(await result, 'new item');
    expect(version, 8);
  });

  testWidgets('an unchanged zero sequence or image alone yields no item', (
    tester,
  ) async {
    for (final image in [false, true]) {
      var version = 0;
      final result = ClipboardService.captureOnce(
        sequence: () => version,
        copy: () {
          if (image) version++;
          return true;
        },
        readText: () async => image ? null : fail('stale read'),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(await result, isNull);
    }
  });

  testWidgets('repeated checks with Alt held copy each new item', (
    tester,
  ) async {
    final held = {VK_LMENU};
    var version = 1;
    for (var item = 1; item <= 5; item++) {
      final result = ClipboardService.captureOnce(
        sequence: () => version,
        copy: () {
          for (final (key, flags) in ClipboardService.copyKeys(held.contains)) {
            if (flags.has(KEYEVENTF_KEYUP)) {
              held.remove(key);
            } else {
              if (key == VK_C) {
                expect(held, {VK_LCONTROL});
                version++;
              }
              held.add(key);
            }
          }
          return true;
        },
        readText: () async => 'item ${version - 1}',
      );
      await tester.pump(const Duration(milliseconds: 12));
      expect(await result, 'item $item');
      expect(held, {VK_LMENU});
    }
  });

  test('Alt+V sends plain Ctrl+C immediately and restores the same Alt', () {
    for (final alt in [VK_LMENU, VK_RMENU]) {
      final extended = alt == VK_RMENU ? KEYEVENTF_EXTENDEDKEY : 0;
      expect(ClipboardService.copyKeys((key) => key == alt), [
        (VK_LCONTROL, 0),
        (alt, KEYEVENTF_KEYUP | extended),
        (VK_C, 0),
        (VK_C, KEYEVENTF_KEYUP),
        (alt, extended),
        (VK_LCONTROL, KEYEVENTF_KEYUP),
      ]);
    }
  });

  test('quick release does not press Alt again or release a held Ctrl', () {
    expect(ClipboardService.copyKeys((_) => false), [
      (VK_LCONTROL, 0),
      (VK_C, 0),
      (VK_C, KEYEVENTF_KEYUP),
      (VK_LCONTROL, KEYEVENTF_KEYUP),
    ]);
    expect(ClipboardService.copyKeys((key) => key == VK_CONTROL), [
      (VK_C, 0),
      (VK_C, KEYEVENTF_KEYUP),
    ]);
    expect(ClipboardService.copyKeys({VK_CONTROL, VK_RSHIFT}.contains), [
      (VK_RSHIFT, KEYEVENTF_KEYUP),
      (VK_C, 0),
      (VK_C, KEYEVENTF_KEYUP),
      (VK_RSHIFT, 0),
    ]);
  });

  testWidgets('a delayed copy causes exactly one clipboard read', (
    tester,
  ) async {
    var version = 7;
    var reads = 0;
    var copies = 0;
    final result = ClipboardService.captureOnce(
      sequence: () => version,
      copy: () {
        copies++;
        return true;
      },
      readText: () async {
        reads++;
        return 'item';
      },
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(reads, 0);
    version++;
    await tester.pump(const Duration(milliseconds: 30));
    expect(await result, 'item');
    expect(copies, 1);
    expect(reads, 1);
  });

  testWidgets(
    'failed input or unchanged clipboard never returns the old item',
    (tester) async {
      for (final sent in [true, false]) {
        final result = ClipboardService.captureOnce(
          sequence: () => 10,
          copy: () => sent,
          readText: () async => fail('stale read'),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(await result, isNull);
      }
    },
  );
}
