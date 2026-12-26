import 'package:exile_check/stash/highlight.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/quad.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const Unresolved belt = (
    slot: 341,
    count: 1,
    width: 2,
    height: 1,
    candidates: <String>[],
  );
  const Unresolved vial = (
    slot: 49,
    count: 1,
    width: 1,
    height: 1,
    candidates: <String>[],
  );
  test('live highlight follows scan geometry, scales and clears', () async {
    const channel = MethodChannel('exile_check/stash');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'paint' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const game = (window: 42, width: 2048, height: 1151);
    await StashHighlight.show(game, [belt.area], tab: StashTab.quad);
    final args = calls.single.arguments as List;
    expect(calls.single.method, 'paint');
    expect(args.take(5), [42, 158, 527, 56, 28]);
    expect(args.skip(6), [2048, 1151]);
    final pixels = args[5] as Uint8List;
    expect(pixels, hasLength(56 * 28 * 4));
    expect(pixels[3], 255);
    expect(pixels[4 * (14 * 56 + 28) + 3], lessThan(100));
    await StashHighlight.show(
      (window: 42, width: 2560, height: 1440),
      [vial.area],
      tab: StashTab.currency,
    );
    expect((calls.last.arguments as List).take(5), [42, 571, 918, 70, 70]);
    await StashHighlight.show(game, [
      belt.area,
      (slot: 345, width: 1, height: 1),
    ], tab: StashTab.quad);
    final more = calls.last.arguments as List;
    expect(more.take(5), [42, 158, 527, 140, 28]);
    final data = more[5] as Uint8List;
    expect(data[4 * 80 + 3], 0);
    expect(data[4 * 112 + 3], 255);
    await StashHighlight.show(
      game,
      [vial.area],
      tab: StashTab.regular,
      layout: const QuadLayout(0, 38, tab: StashTab.regular),
    );
    expect((calls.last.arguments as List).take(5), [42, 74, 397, 56, 56]);
    await StashHighlight.show(
      (window: 42, width: 2048, height: 1152),
      [(slot: StashTab.breach.capacity - 1, width: 1, height: 1)],
      tab: StashTab.breach,
      folderOffset: 38,
    );
    expect((calls.last.arguments as List).take(5), [42, 299, 356, 112, 112]);
    await StashHighlight.show(
      game,
      [(slot: 0, width: 2, height: 4)],
      tab: StashTab.vendor,
      layout: const QuadLayout(314, 159, tab: StashTab.vendor),
    );
    expect((calls.last.arguments as List).take(5), [42, 332, 294, 112, 224]);
    await StashHighlight.show(
      game,
      [(slot: 26, width: 2, height: 2)],
      tab: StashTab.favours,
      layout: const QuadLayout(309, 150, tab: StashTab.favours),
    );
    expect((calls.last.arguments as List).take(5), [42, 439, 397, 112, 112]);
    await StashHighlight.show(game, const [], tab: StashTab.quad);
    await StashHighlight.show(null, [belt.area], tab: StashTab.quad);
    expect(calls.skip(7).map((e) => e.method), ['clear', 'clear']);
  });
}
