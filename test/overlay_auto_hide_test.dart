import 'package:exile_check/services/overlay_auto_hide.dart';
import 'package:flutter/material.dart' show Durations;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late OverlayAutoHide overlay;
  late bool held;
  late int hides;
  setUp(() {
    held = false;
    hides = 0;
    overlay = OverlayAutoHide(() => hides++, controlPressed: () => held);
  });

  testWidgets('exit waits for Ctrl even if pressed during the grace period', (
    tester,
  ) async {
    overlay.exit();
    held = true;
    await tester.pump(const Duration(seconds: 2));
    expect(hides, 0);
    held = false;
    await tester.pump(const Duration(milliseconds: 50));
    expect(hides, 1);
  });

  testWidgets('release outside Flutter after blur hides only once', (
    tester,
  ) async {
    held = true;
    overlay.exit();
    overlay.blur();
    overlay.enter();
    await tester.pump(const Duration(seconds: 1));
    expect(hides, 0);
    held = false;
    await tester.pump(const Duration(seconds: 1));
    expect(hides, 1);
  });

  testWidgets('returning to the focused overlay cancels deferred hiding', (
    tester,
  ) async {
    held = true;
    overlay.exit();
    overlay.blur();
    overlay.focus();
    await tester.pump(const Duration(seconds: 1));
    overlay.enter();
    held = false;
    await tester.pump(const Duration(seconds: 1));
    expect(hides, 0);
  });

  testWidgets(
    'a new check cancels pending hides, normal exit and blur still work',
    (tester) async {
      held = true;
      overlay.blur();
      overlay.reset();
      held = false;
      await tester.pump(const Duration(seconds: 1));
      expect(hides, 0);
      overlay.exit();
      expect(hides, 0);
      await tester.pump(Durations.medium1);
      expect(hides, 1);
      overlay.blur();
      expect(hides, 2);
    },
  );
}
