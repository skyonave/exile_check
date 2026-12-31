import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:exile_check/screens/overlay_layout.dart';
import 'package:exile_check/screens/update_button.dart';
import 'package:exile_check/services/release_updates.dart';
import 'package:exile_check/services/update_controller.dart';
import 'package:exile_check/services/update_package.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Release release(String version) => Release.newer({
  'draft': false,
  'prerelease': false,
  'tag_name': 'v$version',
  'assets': [
    {
      'name': 'exile-check-win64.zip',
      'state': 'uploaded',
      'size': 1,
      'digest': 'sha256:${'0' * 64}',
    },
  ],
}, current: '0.2.0')!;

class FakeUpdates extends ReleaseUpdates {
  Release? next = release('0.2.1');
  int attempts = 0;
  final done = Completer<void>();
  @override
  Future<Release?> check() async => next;
  @override
  Future<void> install(
    Release release, {
    required void Function(double) progress,
    required void Function(UpdateStage) stage,
    required Future<String?> Function() snapshot,
  }) async {
    attempts++;
    progress(0.35);
    await done.future;
    stage(UpdateStage.verify);
    stage(UpdateStage.extract);
    stage(UpdateStage.prepare);
  }
}

void main() {
  test('the tray polls GitHub every two hours', () {
    expect(ReleaseUpdates.interval, const Duration(hours: 2));
  });

  testWidgets(
    'checker banner follows release changes and only installs on tap',
    (tester) async {
      final source = FakeUpdates()..next = null;
      var restarts = 0;
      final updates = UpdateController(() async {
        restarts++;
      }, source: source);
      addTearDown(updates.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: UpdateButton.banner(updates)),
        ),
      );
      await updates.check();
      await tester.pump();
      expect(find.byType(FilledButton), findsNothing);
      source.next = release('0.4.7');
      await updates.check();
      await tester.pump();
      expect(find.text('Доступно обновление v0.4.7'), findsOneWidget);
      expect(source.attempts, 0);
      await tester.tap(find.text('Обновить'));
      await tester.pump();
      expect(find.text('↓ 35%'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(source.attempts, 1);
      source.done.complete();
      await tester.pump();
      expect(restarts, 1);
      source.next = null;
      await updates.check();
      await tester.pump();
      expect(find.byType(FilledButton), findsNothing);
    },
  );

  testWidgets(
    'update notification is compact, on demand, with progress and a single restart',
    (tester) async {
      final source = FakeUpdates();
      var restarts = 0;
      final controller = UpdateController(() async {
        restarts++;
      }, source: source);
      final stages = <UpdateStage>{};
      controller.addListener(() {
        if (controller.installing) stages.add(controller.stage);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: UpdateButton(controller),
          ),
        ),
      );
      expect(find.text('Обновить'), findsNothing);
      await tester.tap(find.text('Проверить'));
      await tester.pump();
      expect(find.byTooltip('Обновить до 0.2.1'), findsOneWidget);
      expect(source.attempts, 0);
      await tester.tap(find.text('Обновить'));
      await tester.pump();
      expect(find.text('↓ 35%'), findsOneWidget);
      await tester.tap(find.text('↓ 35%'));
      await tester.pump();
      expect(source.attempts, 1);
      expect(restarts, 0);
      source.done.complete();
      await tester.pump();
      expect(restarts, 1);
      expect(stages, orderedEquals(UpdateStage.values));
      expect(controller.busy, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'manual check gives transient feedback and detects a later release',
    (tester) async {
      final source = FakeUpdates()..next = null;
      final updates = UpdateController(
        () async => fail('restart'),
        source: source,
      );
      await tester.pumpWidget(
        MaterialApp(home: Center(child: UpdateButton(updates))),
      );
      await tester.tap(find.text('Проверить'));
      await tester.pump();
      expect(find.text('Актуально'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Проверить'), findsOneWidget);
      source.next = release('0.3.2');
      await updates.check();
      await tester.pump();
      expect(find.text('Обновить'), findsOneWidget);
      expect(source.attempts, 0);
    },
  );
  test('never installs a release replaced since the notification', () async {
    final source = FakeUpdates();
    final controller = UpdateController(
      () async => fail('restart'),
      source: source,
    );
    await controller.check();
    source.next = release('0.2.2');
    await controller.check(install: true);
    expect(source.attempts, 0);
    expect(controller.available?.version, '0.2.2');
    expect(controller.busy, isFalse);
  });
  test(
    'header remains inside the monitor when trade expands',
    () {
      for (final size in [
        const Size(500, 700),
        const Size(1280, 720),
        const Size(1920, 1080),
      ]) {
        final work = const Offset(-200, 10) & size;
        final fit = OverlayLayout.fit(
          work,
          equipment: true,
          lines: 40,
        );
        for (final open in [true, false]) {
          final rect = fit.bounds(open);
          expect(rect.top, greaterThanOrEqualTo(work.top));
          expect(rect.top, fit.editor.top);
          expect(rect.bottom, lessThanOrEqualTo(work.bottom));
        }
      }
    },
  );
  test(
    'untrusted archive entries cannot escape the stage or replace unrelated files',
    () {
      final root = Directory.systemTemp.createTempSync('exile-zip-');
      addTearDown(() => root.deleteSync(recursive: true));
      for (final path in [
        'data/../../bad.txt',
        '../bad.txt',
        'C:/bad.txt',
        r'data\..\..\bad.txt',
        'data/aux.txt',
        'data/item:stream',
        'unins000.exe',
        'data/app.so',
      ]) {
        final stage = root.createTempSync('stage-');
        final zip = File('${stage.path}/package.zip');
        final archive = Archive()..addFile(ArchiveFile(path, 1, [1]));
        zip.writeAsBytesSync(ZipEncoder().encode(archive));
        expect(
          () => extractUpdate(zip, stage),
          throwsFormatException,
          reason: path,
        );
        expect(File('${root.path}/bad.txt').existsSync(), isFalse);
      }
      expect(
        UpdateLaunch.parse(['--updated=.exile-swap-../bad'], root: root),
        isNull,
      );
    },
  );
}
