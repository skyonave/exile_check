import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:exile_check/atlas/book.dart';
import 'package:exile_check/atlas/overview.dart';
import 'package:exile_check/atlas/storage.dart';
import 'package:exile_check/atlas/panel.dart';
import 'package:exile_check/atlas/projection.dart';
import 'package:exile_check/atlas/registration.dart';
import 'package:exile_check/atlas/session.dart';
import 'package:exile_check/atlas/vision.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Deterministic terrain with peaks, quiet patches and a few bright symbols.
AtlasShot _terrain(int left, int top, {int seed = 3}) {
  const width = 640, height = 360;
  final rgba = Uint8List(width * height * 4);
  final random = math.Random(seed);
  for (var i = 3; i < rgba.length; i += 4) {
    rgba[i] = 255;
  }
  for (var n = 0; n < 3400; n++) {
    final x = random.nextInt(1400) - left, y = random.nextInt(640) - top;
    final value = random.nextInt(200) + 50;
    final size = random.nextInt(9) + 3;
    for (var dy = 0; dy < size; dy++) {
      for (var dx = 0; dx < size; dx++) {
        if (x + dx < 0 || y + dy < 0 || x + dx >= width || y + dy >= height) {
          continue;
        }
        final k = ((y + dy) * width + x + dx) * 4;
        rgba[k] = rgba[k + 1] = rgba[k + 2] = value;
      }
    }
  }
  return AtlasShot(width, height, rgba);
}

void _symbol(AtlasShot tile, int x, int y, {bool petals = true}) {
  for (var j = -7; j <= 7; j++) {
    for (var i = -7; i <= 7; i++) {
      final k = ((y + j) * tile.width + x + i) * 4;
      final gold =
          petals &&
          (j.abs() <= 1 && i.abs() <= 4 || i.abs() <= 1 && j.abs() <= 5);
      tile.rgba[k] = gold ? 240 : 95;
      tile.rgba[k + 1] = gold ? 181 : 10;
      tile.rgba[k + 2] = gold ? 83 : 9;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a warm header alone is not the endgame atlas', () {
    final frame = StashFrame(Uint8List(1280 * 720 * 4), 1280, 720);
    void rect(int left, int top, int width, int height, int r, int g, int b) {
      for (var y = top; y < top + height; y++) {
        for (var x = left; x < left + width; x++) {
          final i = (y * 1280 + x) * 4;
          frame.bgra[i] = b;
          frame.bgra[i + 1] = g;
          frame.bgra[i + 2] = r;
        }
      }
    }

    rect(560, 12, 160, 20, 220, 180, 83);
    rect(440, 50, 320, 7, 19, 17, 14);
    rect(775, 39, 58, 12, 57, 51, 42);
    expect(AtlasShot.read(frame), isNull);
    rect(5, 95, 26, 24, 65, 21, 21);
    final tile = AtlasShot.read(frame)!;
    expect(tile.width, 1144);
    expect(tile.rgba[3], 255);
    expect(tile.rgba.last, 0);
    rect(775, 39, 58, 12, 25, 22, 18);
    expect(isAtlas(frame), isFalse);
  });

  test('lilies need the bright petals and a red surround', () {
    final shot = _terrain(0, 0);
    _symbol(shot, 80, 80);
    _symbol(shot, 420, 48, petals: false);
    final mark = shot.lilies().single;
    expect(mark.distanceTo(const Pixel(80, 82)), lessThan(3));
    expect(
      distinctLilies([mark, mark + const Pixel(3, 2), const Pixel(100, 82)]),
      hasLength(2),
    );
  });

  test(
    'registers an odd pan in either direction and rejects unrelated terrain',
    () {
      final a = _terrain(30, 40), b = _terrain(401, 107);
      final ref = AtlasReference(const Pixel(0, 0), a);
      expect(registerAtlas([ref], b), const Pixel(371, 67));
      final other = AtlasReference(const Pixel(371, 67), b);
      expect(registerAtlas([other], a), const Pixel(0, 0));
      expect(ref.sameView(other), isFalse);
      expect(ref.sameView(AtlasReference(ref.origin, a)), isTrue);
      expect(registerAtlas([ref], _terrain(0, 0, seed: 27)), isNull);
      expect(registerAtlas([ref], _terrain(640, 40)), isNull);
    },
  );

  test(
    'book persists tiles and pins per league and skips repeated or cancelled captures',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-test-');
      addTearDown(() => root.delete(recursive: true));
      final a = _terrain(50, 90), b = _terrain(396, 99);
      _symbol(a, 420, 100);
      _symbol(b, 74, 91);
      final session = AtlasSession(root, 'A');
      addTearDown(session.dispose);
      final book = session.book;
      expect(await session.accept(a, () => true), AtlasResult.added);
      expect(await session.accept(a, () => true), AtlasResult.known);
      expect(await session.accept(b, () => false), AtlasResult.lost);
      expect(await session.accept(b, () => true), AtlasResult.added);
      expect(book.tiles, hasLength(2));
      expect(book.lilies, hasLength(1));
      expect(book.viewport!.left, 346);
      await book.setPins([(point: const Pixel(35, 47), label: 'Башня')]);
      final saved = AtlasBook(root, 'A');
      await saved.load();
      expect(saved.tiles, hasLength(2));
      expect(saved.pins.single.label, 'Башня');
      expect(saved.lilies, hasLength(1));
      final other = AtlasBook(root, 'B');
      await other.load();
      expect(other.tiles, isEmpty);
      await saved.clear();
      final reset = AtlasBook(root, 'A');
      await reset.load();
      expect(reset.pins, isEmpty);
      expect(reset.tiles, isEmpty);
    },
  );

  test('perspective pans align in both directions after rectification', () {
    final plane = AtlasProjection(1144, 536);
    final random = math.Random(24);
    final terrain = Uint8List.fromList(
      List.generate(500 * 240, (_) => random.nextInt(220)),
    );
    AtlasShot capture(int dx, int dy) {
      final pixels = Uint8List(1144 * 536 * 4);
      for (var y = 0; y < 536; y++) {
        final scale = 1 / (1 + (y - 299) * .00056);
        for (var x = 0; x < 1144; x++) {
          final u = (700 + (x - 572) * scale + dx).floor();
          final v = (360 + (y - 299) * scale + dy).floor();
          final i = 4 * (y * 1144 + x);
          pixels[i] = pixels[i + 1] = pixels[i + 2] =
              terrain[(v ~/ 4) * 500 + u ~/ 4];
          pixels[i + 3] = 255;
        }
      }
      return AtlasShot(1144, 536, pixels);
    }

    final a = plane.flatten(capture(0, 0)),
        b = plane.flatten(capture(239, 135));
    const origin = Pixel(0, 0), shift = Pixel(239, 135);
    expect(
      registerAtlas([AtlasReference(origin, a)], b)!.distanceTo(shift),
      lessThan(2),
    );
    expect(
      registerAtlas([AtlasReference(shift, b)], a)!.distanceTo(origin),
      lessThan(2),
    );
    expect(
      plane.project(const Pixel(572, 299)),
      Pixel(plane.flatWidth ~/ 2, plane.dy),
    );
  });

  test(
    'a distant pair starts its own area and preserves the original after reload',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-pair-');
      addTearDown(() => root.delete(recursive: true));
      final session = AtlasSession(root, 'A');
      addTearDown(session.dispose);
      await session.load();
      final a = _terrain(34, 70),
          b = _terrain(99, 60, seed: 42),
          c = _terrain(344, 108, seed: 42);
      expect(await session.accept(a, () => true), AtlasResult.added);
      await session.book.setPins([(point: const Pixel(14, 32), label: 'Home')]);
      expect(await session.accept(b, () => true), AtlasResult.lost);
      expect(await session.accept(b, () => true), AtlasResult.lost);
      expect(session.total, 1);
      expect(await session.accept(c, () => true), AtlasResult.added);
      expect(session.sections, hasLength(2));
      expect(session.book.tiles.last.reference.origin, const Pixel(245, 48));
      final saved = AtlasSession(root, 'A');
      addTearDown(saved.dispose);
      await saved.load();
      expect(saved.total, 3);
      expect(saved.book.pins, isEmpty);
      expect(await saved.accept(a, () => true), AtlasResult.known);
      expect(saved.book.pins.single.label, 'Home');
      saved.nextSection();
      await saved.clearSection();
      expect(saved.total, 1);
      expect(saved.book.pins.single.label, 'Home');
    },
  );

  test(
    'viewer applies one game perspective around the centre and scales previews',
    () {
      final m = atlasCamera(const Size(1920, 1080));
      Offset project(double x, double y) =>
          MatrixUtils.transformPoint(m, Offset(x, y));
      expect(project(960, 540), const Offset(960, 540));
      expect(project(1200, 240).dx, lessThan(1200));
      expect(project(1200, 840).dx, greaterThan(1200));
      expect(atlasCacheWidth(1144, .2), 286);
      expect(atlasCacheWidth(1144, 1), isNull);
      expect(AtlasSession.pollInterval.inMilliseconds, 100);
    },
  );

  test(
    'indexed map grows past 64, reloads and recovers a missing index',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-large-');
      addTearDown(() => root.delete(recursive: true));
      final session = AtlasSession(root, 'Big');
      addTearDown(session.dispose);
      final initial = await AtlasFrame.match(_terrain(30, 40), const []);
      for (var i = 0; i < 64; i++) {
        expect(
          await session.book.place(
            initial.frame,
            Pixel(i * 1000, 0),
            () => true,
          ),
          AtlasResult.added,
        );
      }
      expect(
        await session.accept(_terrain(301, 104), () => true),
        AtlasResult.added,
      );
      expect(session.total, 65);
      expect(session.book.tiles.last.reference.origin, const Pixel(63271, 64));
      await session.book.tiles.first.reference.index!.delete();
      final reloaded = AtlasSession(root, 'Big');
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(reloaded.total, 65);
      expect(reloaded.book.tiles.every((t) => t.reference.luma.isEmpty), true);
      expect(
        reloaded.book.tiles.first.reference.expand()!.luma,
        initial.frame.reference.luma,
      );
    },
  );

  test(
    'two overlaps reconnect separate folders without moving images or pins',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-links-');
      addTearDown(() => root.delete(recursive: true));
      final session = AtlasSession(root, 'Joined');
      addTearDown(session.dispose);
      final other = AtlasBook.section(
        Directory('${session.book.folder.path}/part-100'),
        'Joined',
      );
      for (final x in [0, 240]) {
        final a = await AtlasFrame.match(_terrain(x, 50), const []);
        final b = await AtlasFrame.match(_terrain(x + 120, 100), const []);
        await session.book.place(a.frame, Pixel(x, 0), () => true);
        await other.place(b.frame, Pixel(x, 0), () => true);
      }
      await other.setPins([(point: const Pixel(10, 80), label: 'Pin')]);
      final saved = AtlasSession(root, 'Joined');
      addTearDown(saved.dispose);
      await saved.load();
      expect(saved.sections, hasLength(1));
      expect(saved.total, 4);
      expect(
        saved.book.pins.single.point.distanceTo(const Pixel(130, 130)),
        lessThan(3),
      );
      await saved.book.setPins([]);
      final reloaded = AtlasBook.section(other.folder, 'Joined');
      await reloaded.load();
      expect(reloaded.tiles, hasLength(2));
      expect(reloaded.pins, isEmpty);
    },
  );

  test(
    'sparse previews preserve black fog, gaps and untouched pages',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-overview-');
      addTearDown(() => root.delete(recursive: true));
      final book = AtlasBook(root, 'Test');
      final rgba = Uint8List(640 * 360 * 4);
      for (var i = 3; i < rgba.length; i += 4) {
        rgba[i] = 255;
      }
      final frame = (await AtlasFrame.match(
        AtlasShot(640, 360, rgba),
        const [],
      )).frame;
      for (final x in [-320, 8200]) {
        await book.place(frame, Pixel(x, 0), () => true);
      }
      final first = AtlasOverview(book);
      addTearDown(first.dispose);
      await first.prepare();
      expect(first.failed, isFalse);
      expect(first.readyCount, 3);
      expect(first.pages.map((p) => p.x), [-4096, 0, 8192]);
      final page = first.pages[1];
      final codec = await ui.instantiateImageCodec(
        await page.file.readAsBytes(),
      );
      final image = (await codec.getNextFrame()).image;
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      codec.dispose();
      expect(pixels!.getUint32((10 * 512 + 10) * 4), 255);
      expect(pixels.getUint32((10 * 512 + 110) * 4), 0);
      final untouched = first.pages.last.file;
      final mod = await untouched.lastModified();
      await book.place(frame, const Pixel(1200, 0), () => true);
      final updated = AtlasOverview(book);
      addTearDown(updated.dispose);
      await updated.prepare();
      expect(updated.readyCount, 3);
      expect(updated.pages.last.file.path, untouched.path);
      expect(await untouched.lastModified(), mod);
      expect(await page.file.exists(), false);
      expect(updated.pages[1].file.path, isNot(page.file.path));
      final usage = await AtlasStorage.read(book.folder);
      expect(usage.overview, greaterThan(0));
      expect(usage.captures, greaterThan(0));
      expect(usage.index, greaterThan(0));
      await book.clear();
      expect((await AtlasStorage.read(book.folder)).total, 0);
    },
  );

  test(
    'storage reports captures, index, previews and pins in this league only',
    () async {
      final root = await Directory.systemTemp.createTemp('ec-atlas-size-');
      addTearDown(() => root.delete(recursive: true));
      final league = AtlasBook(root, 'Test').folder;
      await Directory('${league.path}/part-456').create(recursive: true);
      for (final (name, length) in [
        ('123_0_0.png', 500),
        ('part-456/456_-30_0.png', 300),
        ('part-456/456_-30_0.png.atlas1', 70),
        ('pairs-v1.json', 90),
        ('pins.json', 15),
        ('overview-v1-0_0_1234567890123456.png', 49),
        ('random.png', 765),
        ('123_0_0.png.tmp', 99),
      ]) {
        await File('${league.path}/$name').writeAsBytes(Uint8List(length));
      }
      final usage = await AtlasStorage.read(league);
      expect(usage.captures, 800);
      expect(usage.index, 160);
      expect(usage.overview, 49);
      expect(usage.notes, 15);
      expect(usage.total, 1024);
      expect(AtlasStorage.format(usage.total, false), '1,00 КБ');
      expect(AtlasStorage.format(usage.total, true), '1.00 KB');
    },
  );

  testWidgets('viewer starts, centres a lily and fits the map', (tester) async {
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('ec-atlas-widget-'),
    );
    final session = AtlasSession(directory!, 'Test');
    addTearDown(session.dispose);
    addTearDown(() => directory.delete(recursive: true));
    await tester.runAsync(session.load);
    var started = false;
    await tester.pumpWidget(
      MaterialApp(
        home: AtlasPanel(
          session: session,
          onBack: () {},
          onClose: () {},
          onDrag: () {},
          onStart: () => started = true,
          shortcut: 'Ctrl+Space',
        ),
      ),
    );
    await tester.tap(find.text('Собрать карту'));
    expect(started, isTrue);
    await tester.runAsync(() async {
      final shot = _terrain(0, 0);
      _symbol(shot, 200, 210);
      await session.accept(shot, () => true);
      await session.book.setPins([
        (point: const Pixel(244, 80), label: 'Test pin'),
      ]);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AtlasPanel(
          session: session,
          onBack: () {},
          onClose: () {},
          onDrag: () {},
          onStart: () {},
          shortcut: 'Ctrl+Space',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Следующая лилия'));
    await tester.pumpAndSettle();
    expect(find.text('Лилии  1/1'), findsOneWidget);
    await tester.tap(find.byTooltip('Вся карта'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'game highlights leave the centre transparent and clear on stop',
    (tester) async {
      const channel = MethodChannel('exile_check/atlas_marks');
      const badge = MethodChannel('exile_check/atlas');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(badge, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(badge, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'paint' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await AtlasBadge.highlight(
        (window: 42, width: 2560, height: 1440),
        [const Pixel(100, 100)],
        () => true,
      );
      final args = calls.single.arguments as List;
      expect(args[0], 42);
      final data = args[5] as Uint8List;
      expect(data, contains(255));
      expect(data[(args[3] * (args[4] ~/ 2) + args[3] ~/ 2) * 4 + 3], 0);
      await AtlasBadge.clear();
      expect(calls.last.method, 'clear');
    },
  );
}
