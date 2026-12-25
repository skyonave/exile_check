import 'package:exile_check/services/clipboard_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
