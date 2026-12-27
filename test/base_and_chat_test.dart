import 'dart:convert';
import 'dart:io';
import 'package:exile_check/market/filters.dart';
import 'package:exile_check/market/trade.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:exile_check/services/chat_bindings.dart';
import 'package:exile_check/services/shortcut.dart';
import 'package:exile_check/screens/chat_settings.dart';
import 'package:exile_check/screens/listings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = ItemParser();
  test(
    'normal equipment keeps the title but searches the unqualified base, sockets and ilvl',
    () {
      final item = parser.tryParse(
        File('test/fixtures/base.ru.txt').readAsStringSync(),
      )!;
      expect(item.title, 'Образцовая Механизированная ловушка');
      expect(item.baseType, 'Механизированная ловушка');
      final fs = Criterion.from(item);
      final level = fs.singleWhere((f) => f.id == 'ilvl')
        ..enabled = true
        ..min = '81'
        ..max = '84';
      fs.singleWhere((f) => f.id == 'rune_sockets')
        ..enabled = true
        ..min = '2';
      final q = buildQuery(
        item,
        item.baseType!,
        fs,
        null,
        exactBase: true,
      )['query'];
      expect(q['type'], item.baseType);
      final g = q['filters'];
      expect(g['type_filters']['filters'], {
        'rarity': {'option': 'normal'},
        'ilvl': {'min': 81, 'max': 84},
      });
      expect(g['equipment_filters']['filters'], {
        'total_augment_sockets': {'min': 2},
      });
      expect(level.scale!.at(1), 100);
      level.min = '1.5';
      expect(() => level.range, throwsException);
      final en = parser.tryParse(
        'Item Class: Gloves\nRarity: Normal\nSuperior Iron Gauntlets\n--------\nItem Level: 80',
      )!;
      expect(en.baseType, 'Iron Gauntlets');
    },
  );
  test(
    'desecrated filter defaults to explicit and switches both ways with unchanged bounds',
    () {
      final item = parser.tryParse(
        File('test/fixtures/trap.ru.txt').readAsStringSync(),
      )!;
      final f = Criterion.from(item).singleWhere((f) => f.canSwitchDesecration)
        ..enabled = true;
      final index = StatIndex([
        for (final id in ['explicit', 'desecrated'])
          {
            'id': '$id.stat_387439868',
            'text': '#% увеличение урона от стихий от умений атак',
          },
      ]);
      for (final source in ['explicit', 'desecrated', 'explicit']) {
        expect(f.section, FilterSection.desecrated);
        final q = buildQuery(item, item.baseType!, [f], index);
        expect(q['query']['stats'].single['filters'].single, {
          'id': '$source.stat_387439868',
          'value': {'min': 48},
        });
        f.setDesecrated(source == 'explicit');
      }
    },
  );
  test('chat config survives a restart and no bindings means no hotkeys', () {
    final dir = Directory.systemTemp.createTempSync('chat-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/chat.json');
    final checker = defaultShortcut();
    final initial = ChatBinding.load(file, checker);
    expect(initial.single.command, '/hideout');
    expect(shortcutLabel(initial.single.key, true), 'F5');
    expect(ChatBinding.load(file, initial.single.key), isEmpty);
    file.writeAsStringSync(
      jsonEncode([
        initial.single,
        initial.single,
        ChatBinding(checker, '/help'),
      ]),
    );
    expect(ChatBinding.load(file, checker).single.command, '/hideout');
    file.writeAsStringSync('[]');
    expect(ChatBinding.load(file, checker), isEmpty);
    expect(ChatBinding.valid('/hideout Player'), isTrue);
    for (final invalid in ['hi', '/', '/a\n/b', '/a\tb', '/a /b', '/a\r']) {
      expect(ChatBinding.valid(invalid), isFalse);
    }
    expect(isPoe2('Path of Exile 2', 'PathOfExileSteam.exe'), isTrue);
    expect(isPoe2('Path of Exile 2', 'notepad.exe'), isFalse);
    expect(isPoe2('Path of Exile', 'PathOfExile.exe'), isFalse);
  });
  testWidgets('chat settings edit, delete, rebind, check duplicates and save', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 310));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    List<ChatBinding>? saved;
    final checker = defaultShortcut();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              saved = await showDialog<List<ChatBinding>>(
                context: ctx,
                builder: (_) => ChatSettings(
                  ChatBinding.load(
                    File('build/missing-test-chat.json'),
                    checker,
                  ),
                  checker,
                  available: (key) => true,
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Команда'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(find.text('Клавиша занята или недоступна'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f7);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '/help');
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(saved!.single.command, '/help');
    expect(shortcutLabel(saved!.single.key, true), 'F7');
  });
  testWidgets('a sold-out first page still allows loading the next lots', (
    tester,
  ) async {
    final pages = LotPages(
      ['11'],
      (ids) async => [
        Listing(12, 'chaos', 'seller11', null, {'ilvl': 82}),
      ],
    );
    final result = Results(11, const [], more: pages);
    expect(result.hasListings, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LotTable(
            result.lots,
            'Gloves',
            selected: const {},
            original: const {},
            more: pages,
          ),
        ),
      ),
    );
    expect(pages.extra, isEmpty);
    await tester.tap(find.byKey(const ValueKey('more-lots')));
    await tester.pumpAndSettle();
    expect(find.text('seller11'), findsOneWidget);
    expect(result.hasListings, isTrue);
    expect(result.average(null), isNull);
  });
  testWidgets(
    'wheel loads another page when all rows fit, without changing the mean',
    (tester) async {
      Listing lot(int i) => Listing(i, 'chaos', 'seller$i', null, {'ilvl': 82});
      final lots = [for (var i = 1; i <= 10; i++) lot(i)];
      var loads = 0;
      final pages = LotPages(['11', '12'], (ids) async {
        loads++;
        return ids.map((s) => lot(int.parse(s))).toList();
      });
      final result = Results(12, lots, more: pages);
      await tester.binding.setSurfaceSize(const Size(500, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LotTable(
              lots,
              'Gloves',
              selected: const {},
              original: const {},
              more: pages,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(loads, 0);
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(120, 150),
          scrollDelta: Offset(0, 100),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('seller12'), findsOneWidget);
      expect(loads, 1);
      expect(result.average(null)!.value, 5.5);
      await tester.binding.setSurfaceSize(const Size(500, 260));
      await tester.pumpAndSettle();
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(120, 150),
          scrollDelta: Offset(0, 1200),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('seller12')).dy,
        lessThanOrEqualTo(260),
      );
      expect(loads, 1);
    },
  );
}
