import 'dart:io';
import 'dart:convert';

import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final json = File('assets/catalog.json').readAsStringSync();
  final catalog = ItemCatalog.fromJson(json);
  PriceCheck check(String text) {
    final item = const ItemParser().tryParse(text)!;
    return PriceCheck(item, catalog.lookup(item));
  }

  test('rare names are not search terms or generic economy prices', () {
    for (final entry in {
      'trap': 'Conduit Trap',
      'dagger': 'Simple Dagger',
      'body': 'Rhoahide Coat',
    }.entries) {
      final result = check(
        File('test/fixtures/${entry.key}.ru.txt').readAsStringSync(),
      );
      expect(result.searchText, entry.value);
      expect(result.overview('Standard'), isNull);
      expect(result.database.host, 'poe2db.tw');
    }
  });

  test('unique identity is scoped to a base, a league and an exact name', () {
    final raw = File('test/fixtures/gloves.ru.txt').readAsStringSync();
    final result = check(raw);
    expect(result.searchText, 'Jarngreipr');
    expect(result.database.path, '/ru/Jarngreipr');
    expect(result.overview(''), isNull);
    expect(result.overview('HC League')!.queryParameters, {
      'type': 'UniqueArmours',
      'league': 'HC League',
    });
    expect(
      check(raw.replaceFirst('Ярнгрейпр', 'Unknown')).overview('Standard'),
      isNull,
    );
  });

  test('a shared currency identity across clients points to exchange data', () {
    final ru = check(
      'Класс предмета: Валюта\nРедкость: Валюта\nБожественная сфера\n--------\nРазмер стопки: 2/10',
    );
    final en = check(
      'Item Class: Stackable Currency\nRarity: Currency\nDivine Orb\n--------\nStack Size: 1/10',
    );
    expect(ru.match, en.match);
    expect(
      ru.overview('Standard')!.path,
      '/poe2/api/economy/exchange/current/overview',
    );
  });

  test(
    'missing or ambiguous entries keep the original base without guessing IDs',
    () {
      final raw = File('test/fixtures/body.ru.txt').readAsStringSync();
      final data = jsonDecode(json);
      data['bases'].add(data['bases'].first);
      final ambiguous = ItemCatalog.fromJson(jsonEncode(data));
      expect(ambiguous.lookup(check(raw).item), isNull);
      final unknown = check(
        raw.replaceFirst('Доспех из шкур роа', 'Новая база'),
      );
      expect(unknown.searchText, 'Новая база');
      expect(unknown.match, isNull);
    },
  );
}
