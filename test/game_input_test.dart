import 'dart:io';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/screens/app.dart';
import 'package:exile_check/screens/item_screen.dart';
import 'package:exile_check/screens/settings_panel.dart';
import 'package:exile_check/services/game_input.dart';
import 'package:exile_check/services/shortcut.dart';
import 'package:exile_check/services/update_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  test('only Ctrl plus a movement key needs to intercept the trigger', () {
    for (final physical in [
      PhysicalKeyboardKey.keyW,
      PhysicalKeyboardKey.keyA,
      PhysicalKeyboardKey.keyS,
      PhysicalKeyboardKey.keyD,
    ]) {
      final key = HotKey(key: physical, modifiers: [HotKeyModifier.control]);
      expect(GameInput.movementTrigger(key), physical.keyLabel.codeUnitAt(0));
      expect(
        GameInput.movementTrigger(
          HotKey(key: physical, modifiers: [HotKeyModifier.alt]),
        ),
        isNull,
      );
    }
    expect(GameInput.movementTrigger(defaultShortcut()), isNull);
    expect(GameInput.movementTrigger(menuShortcut()), isNull);
    expect(GameInput.movementTrigger(scanShortcut()), isNull);
  });

  testWidgets('menu dismissal ignores its old native session', (tester) async {
    const channel = MethodChannel('exile_check/game_input');
    final messenger = tester.binding.defaultBinaryMessenger;
    var dismissed = 0, checks = 0;
    final input = GameInput()
      ..listen(dismiss: () => dismissed++, price: (_) => checks++);
    addTearDown(input.dispose);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    Future<void> native(String name, int value) =>
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(name, value)),
          (_) {},
        );
    expect(await input.showMenu(15, menuShortcut()), isTrue);
    final first = calls.last.arguments.last as int;
    input.stopMenu();
    await input.showMenu(15, menuShortcut());
    final second = calls.last.arguments.last as int;
    await native('dismiss', first);
    expect(dismissed, 0);
    await native('dismiss', second);
    expect(dismissed, 1);
    await native('price', 68);
    expect(checks, 1);
    input.arm(15, defaultShortcut());
    expect(calls.last.method, 'menu');
    await input.begin(15, defaultShortcut());
    expect(calls.last.arguments, [15, 0, 2]);
  }, skip: !Platform.isWindows);

  testWidgets(
    'typing or blur dismisses settings except during a bind or field edit',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final windows = <String>[];
      for (final channel in [
        'dev.leanflutter.plugins/hotkey_manager',
        'dev.leanflutter.plugins/hotkey_manager_event',
        'dev.leanflutter.plugins/screen_retriever',
        'dev.leanflutter.plugins/screen_retriever_event',
        'exile_check/game_input',
        'exile_check/startup',
        'window_manager',
      ]) {
        messenger.setMockMethodCallHandler(MethodChannel(channel), (
          call,
        ) async {
          if (channel == 'window_manager') windows.add(call.method);
          if (call.method == 'getAllDisplays') {
            return {
              'displays': [
                {
                  'id': 'primary',
                  'size': {'width': 1920.0, 'height': 1080.0},
                },
              ],
            };
          }
          if (call.method == 'getCursorScreenPoint') {
            return {'dx': 500.0, 'dy': 500.0};
          }
          if (call.method == 'isMinimized' || call.method == 'isVisible') {
            return false;
          }
          return null;
        });
      }
      final updates = UpdateController(() async {});
      addTearDown(updates.dispose);
      await tester.pumpWidget(
        App(
          settingsDirectory: Directory('build/missing-test-input-settings'),
          catalog: ItemCatalog.fromJson('{"version":1,"bases":[]}'),
          assets: TradeAssets.fromJson(
            File('assets/artwork/trade.json').readAsStringSync(),
          ),
          changeTray: (_) {},
          updates: updates,
        ),
      );
      Future<void> open() async {
        tester.widget<ItemScreen>(find.byType(ItemScreen)).onMenu!();
        await tester.pumpAndSettle();
        expect(find.byType(SettingsPanel), findsOneWidget);
      }

      final listener = tester.state(find.byType(App)) as WindowListener;
      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPanel), findsNothing);
      expect(windows.where((e) => e == 'hide'), hasLength(1));
      await open();
      tester
          .widget<SettingsPanel>(find.byType(SettingsPanel))
          .onBind(ShortcutTarget.item);
      await tester.pump();
      listener.onWindowBlur();
      await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byType(SettingsPanel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(SettingsPanel), findsOneWidget);
      final field = find.byKey(const ValueKey('offer-minimum'));
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(find.byType(SettingsPanel), findsOneWidget);
      listener.onWindowBlur();
      listener.onWindowBlur();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPanel), findsNothing);
      expect(windows.where((e) => e == 'hide'), hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
    skip: !Platform.isWindows,
  );
}
