import 'package:exile_check/catalog/trade_assets.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:exile_check/catalog/artwork_store.dart';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/catalog/poe_artwork.dart';
import 'package:exile_check/market/price_check.dart';
import 'package:exile_check/parser/item_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _root = 'https://cdn.poe2db.tw/image/Art/2DItems/';
const _html =
    '''
<div class="d-flex border-top rounded">
<div class="flex-shrink-0"><a class="whiteitem BodyArmour"><img src="${_root}Armours/BodyArmours/Basetypes/BodyDex05.webp"></a></div>
<div class="flex-grow-1 ms-2"><a class="whiteitem BodyArmour">Доспех из шкур роа</a></div>
</div>
<div class="d-flex border-top rounded">
<div><a class="UniqueItems UniqueItem"><img src="${_root}Armours/BodyArmours/Uniques/Bristleboar.webp"></a></div>
<div class="flex-grow-1"><div><a class="UniqueItem"><span class="uniqueName">Ощетинившийся вепрь</span> <span class="uniqueTypeLine">Кожаный жилет</span></a></div></div>
</div>''';

PriceCheck _check(String description) => PriceCheck(
  const ItemParser().tryParse(
    'Класс предмета: Нательные доспехи\nРедкость: $description\n--------\nУровень предмета: 10',
  )!,
  null,
);
void main() {
  Directory scratch() {
    final dir = Directory.systemTemp.createTempSync('artwork-test-');
    addTearDown(() => dir.deleteSync(recursive: true));
    return dir;
  }

  final bundled = Directory('assets/artwork');
  final webp = bundled
      .listSync()
      .whereType<File>()
      .firstWhere((f) => f.path.endsWith('.webp'))
      .readAsBytesSync();

  test(
    'offline indexes identify RU uniques and exchange categories outside the small catalog',
    () async {
      final service = PoeArtwork.withPages(
        (_) async => fail('unexpected network request'),
        store: ArtworkStore(scratch(), bundled: bundled.absolute),
        images: (_) async => fail('unexpected icon request'),
      );
      PriceCheck parse(String text) => PriceCheck(
        const ItemParser().tryParse(
          'Класс предмета: $text\n--------\nУровень предмета: 24',
        )!,
        null,
      );
      final gloves = parse(
        'Перчатки\nРедкость: Уникальный\nМордобои\nТолстые рукавицы',
      );
      expect(await service.englishName(gloves), 'facebreaker');
      expect(await service.englishName(gloves, baseOnly: true), 'stocky mitts');
      expect((await service.localIcon(gloves))?.scheme, 'file');
      final essence = parse('Валюта\nРедкость: Валюта\nМалая сущность тела');
      final section = await service.sectionFor(essence);
      expect(
        essence.overview('Test', section: section)?.queryParameters['type'],
        'Essences',
      );
      expect(await service.englishName(essence), 'lesser essence of the body');
    },
  );

  test('tablet bases are available offline in both languages', () async {
    final service = PoeArtwork.withPages(
      (_) async => fail('unexpected network request'),
      store: ArtworkStore(scratch(), bundled: bundled.absolute),
    );
    for (final (header, expected) in [
      (
        'Item Class: Tablets\nRarity: Magic\nFine Ritual Tablet of Light',
        [
          'abyss',
          'breach',
          'delirium',
          'expedition',
          'irradiated',
          'temple',
          'overseer',
          'ritual',
        ].map((s) => '$s tablet'),
      ),
      (
        'Класс предмета: Плитки\nРедкость: Волшебный\nСияющая Плитка Смотрителя',
        [
          'плитка бездны',
          'плитка разлома',
          'плитка делириума',
          'плитка экспедиции',
          'зараженная плитка',
          'плитка храма',
          'плитка смотрителя',
          'плитка ритуала',
        ],
      ),
    ]) {
      final item = const ItemParser().tryParse(
        '$header\n--------\n10 uses remaining',
      )!;
      expect(await service.localBases(item), unorderedEquals(expected));
    }
  });

  test('Trade IDs have local icons and both language aliases', () async {
    final index = TradeAssets.fromJson(
      File('assets/artwork/trade.json').readAsStringSync(),
    );
    expect(index.all.length, greaterThan(600));
    for (final r in index.all) {
      expect(File(r.asset).existsSync(), isTrue, reason: r.id);
      if (r.asset.endsWith('.png')) {
        final codec = await ui.instantiateImageCodec(
          await File(r.asset).readAsBytes(),
        );
        final image = (await codec.getNextFrame()).image;
        expect(image.width, greaterThan(1));
        image.dispose();
        codec.dispose();
      }
    }
    expect(index.named('Божественная сфера'), index.byId('divine'));
    expect(index.named('Orb of Transmutation'), index.byId('transmute'));
    expect(index.named('Сфера хаоса'), index.byId('chaos'));
    expect(index.named('Exalted Orb'), index.byId('exalted'));
  });

  test('every bundled WebP decodes', () async {
    final files = bundled.listSync().whereType<File>().where(
      (f) => f.path.endsWith('.webp'),
    );
    expect(files, isNotEmpty);
    for (final file in files) {
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      final frame = await codec.getNextFrame();
      expect(frame.image.width, greaterThan(1), reason: file.path);
      frame.image.dispose();
      codec.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('all sample fixtures render from the bundle with no network', () async {
    final catalog = ItemCatalog.fromJson(
      File('assets/catalog.json').readAsStringSync(),
    );
    final service = PoeArtwork.withPages(
      (_) async => fail('page request'),
      store: ArtworkStore(scratch(), bundled: bundled.absolute),
      images: (url) async => fail('unexpected download $url'),
    );
    for (final name in ['body', 'gloves', 'trap', 'dagger']) {
      final item = const ItemParser().tryParse(
        File('test/fixtures/$name.ru.txt').readAsStringSync(),
      )!;
      final local = await service.localIcon(
        PriceCheck(item, catalog.lookup(item)),
      );
      expect(local?.scheme, 'file');
      final codec = await ui.instantiateImageCodec(
        await File.fromUri(local!).readAsBytes(),
      );
      final frame = await codec.getNextFrame();
      expect(frame.image.width, greaterThan(1));
      frame.image.dispose();
      codec.dispose();
    }
  });

  test(
    'sync deduplicates both locales and reopens offline, even after failed refresh',
    () async {
      final dir = scratch();
      final requests = <Uri>[];
      final sections = <Uri>{};
      final service = PoeArtwork.withPages(
        (url) async {
          sections.add(url);
          return url.path.startsWith('/us/')
              ? _html.replaceAll('Доспех из шкур роа', 'Rhoahide Coat')
              : _html;
        },
        store: ArtworkStore(dir),
        images: (url) async {
          requests.add(url);
          return webp;
        },
      );
      final sync = await service.prefetch([
        'Armours/BodyArmours/Basetypes/BodyDex05',
      ]);
      expect(sync.available, 2);
      expect(sync.failedSections, 0);
      expect(requests.length, 2);
      expect(
        sections,
        contains(Uri.parse('https://poe2db.tw/us/Body_Armours')),
      );
      expect(
        sections,
        contains(Uri.parse('https://poe2db.tw/ru/Body_Armours')),
      );
      await service.prefetch([]);
      expect(requests.length, 2);
      final down = PoeArtwork.withPages(
        (_) async => throw const SocketException('offline'),
        store: ArtworkStore(dir),
      );
      expect((await down.prefetch([])).stopped, isTrue);
      final offline = PoeArtwork.withPages(
        (_) async => fail('no pages offline'),
        store: ArtworkStore(dir),
        images: (_) async => fail('no images offline'),
      );
      final ru = await offline.localIcon(
        _check('Редкий\nИмя\nДоспех из шкур роа'),
      );
      expect(ru?.scheme, 'file');
      expect(await offline.localIcon(_check('Редкий\nИмя\nRhoahide Coat')), ru);
      expect(
        await offline.localIcon(
          _check('Уникальный\nОщетинившийся вепрь\nКожаный жилет'),
        ),
        isNot(ru),
      );
    },
  );

  test(
    'corrupt local and invalid remote image are retried, concurrent calls share work',
    () async {
      final dir = scratch();
      var calls = 0;
      final service = PoeArtwork.withPages(
        (_) async => _html,
        store: ArtworkStore(dir),
        images: (_) async {
          calls++;
          return calls == 1 ? webp.sublist(0, 8) : webp;
        },
      );
      final check = _check('Редкий\nИмя\nДоспех из шкур роа');
      expect(await service.localIcon(check), isNull);
      final results = await Future.wait([
        service.localIcon(check),
        service.localIcon(check),
      ]);
      expect(results.first, results.last);
      expect(calls, 2);
      final file = File.fromUri(results.first!);
      await file.writeAsBytes([1, 2, 3]);
      expect(await service.localIcon(check), results.first);
      expect(calls, 3);
      expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
    },
  );

  test(
    'a new base refreshes an older index once and downloads its icon automatically',
    () async {
      final store = ArtworkStore(scratch());
      await store.writeIndex(Uri.parse('https://poe2db.tw/ru/Body_Armours'), [
        ['старый доспех', null, '${_root}Test.webp'],
      ]);
      int pages = 0, images = 0;
      final service = PoeArtwork.withPages(
        (_) async {
          pages++;
          return _html;
        },
        store: store,
        images: (_) async {
          images++;
          return webp;
        },
      );
      final check = _check('Редкий\nИмя\nДоспех из шкур роа');
      final icon = await service.localIcon(check);
      expect(icon?.scheme, 'file');
      expect(await service.localIcon(check), icon);
      expect(
        await service.localIcon(_check('Редкий\nИмя\nНеизвестный')),
        isNull,
      );
      expect((pages, images), (1, 1));
    },
  );

  test('currency and gem layout, including lazy loading', () async {
    const gem =
        'https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/WitchContagion.webp';
    final service = PoeArtwork.withPages(
      (_) async =>
          '''
    <table class="table filters"><tr><td><a class="gem_blue"><img data-src="$gem"></a></td>
    <td><a class="gem_blue">Инфекция</a> (1)</td></tr></table>
    <div class="d-flex border-top"><a class="item_currency"><img src="${_root}Currency/Test.webp"></a>
    <div class="flex-grow-1"><a class="item_currency">Сфера</a></div></div>''',
    );
    expect(
      (await service.resolve(_check('Камень\nИнфекция')))?.toString(),
      gem,
    );
    expect(
      (await service.resolve(_check('Валюта\nСфера')))?.pathSegments.last,
      'Test.webp',
    );
  });

  test('stopped sync can restart without discarding files', () async {
    final dir = scratch();
    final service = PoeArtwork.withPages(
      (_) async => _html,
      store: ArtworkStore(dir),
      images: (_) async => webp,
    );
    final result = await service.prefetch(
      [],
      onProgress: (p) {
        if (p.done == 1) service.cancel();
      },
    );
    expect(result.stopped, isTrue);
    expect((await service.prefetch([])).available, 2);
  });

  test(
    'direct icon paths use the base for rare items and a separate unique icon',
    () async {
      final catalog = ItemCatalog.fromJson(
        File('assets/catalog.json').readAsStringSync(),
      );
      final service = PoeArtwork.withPages(
        (_) async => fail('unexpected page fetch'),
      );
      for (final entry in {
        'gloves': 'Jarngreipr',
        'trap': 'Trap08',
        'dagger': 'Dagger03',
        'body': 'BodyDex05',
      }.entries) {
        final item = const ItemParser().tryParse(
          File('test/fixtures/${entry.key}.ru.txt').readAsStringSync(),
        )!;
        final icon = await service.resolve(
          PriceCheck(item, catalog.lookup(item)),
        );
        expect(icon?.host, 'cdn.poe2db.tw');
        expect(icon?.pathSegments.last, '${entry.value}.webp');
      }
    },
  );

  test(
    'one public page per category, even for simultaneous lookups, no name in URL',
    () async {
      final requests = <Uri>[];
      final service = PoeArtwork.withPages((uri) async {
        requests.add(uri);
        return _html;
      });
      final icons = await Future.wait([
        service.resolve(_check('Редкий\nИмя\nДоспех из шкур роа')),
        service.resolve(
          _check('Уникальный\nОщетинившийся вепрь\nКожаный жилет'),
        ),
        service.resolve(_check('Магический\nКрепкий доспех из шкур роа лисы')),
      ]);
      expect(requests.single.toString(), 'https://poe2db.tw/ru/Body_Armours');
      expect(icons.first!.pathSegments.last, 'BodyDex05.webp');
      expect(icons[1]!.pathSegments.last, 'Bristleboar.webp');
      expect(icons.last, icons.first);
      expect(
        await service.resolve(_check('Уникальный\nИное имя\nКожаный жилет')),
        isNull,
      );
      expect(requests.length, 1);
    },
  );

  test('temporary outage retries and foreign image URLs are ignored', () async {
    var count = 0;
    final service = PoeArtwork.withPages((_) async {
      count++;
      if (count == 1) throw const SocketException('offline');
      if (count == 2) {
        return _html.replaceAll('cdn.poe2db.tw', 'unknown.example');
      }
      return _html;
    });
    final check = _check('Редкий\nИмя\nДоспех из шкур роа');
    expect(await service.resolve(check), isNull);
    expect(await service.resolve(check), isNull);
    expect(await service.resolve(check), isNotNull);
  });
}
