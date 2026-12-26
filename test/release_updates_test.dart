import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:exile_check/services/release_updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final data = [1, 2, 3, 4];
  Map<String, dynamic> manifest(String tag, {List<int>? bytes}) => {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'assets': [
      <String, dynamic>{
        'name': 'exile-check-win64.zip',
        'size': (bytes ?? data).length,
        'digest': 'sha256:${sha256.convert(bytes ?? data)}',
        'state': 'uploaded',
        'browser_download_url': 'https://example.org/other.exe',
      },
    ],
  };
  test('only newer stable versions from the configured repo', () {
    for (final tag in [
      'v1.2.3',
      'v1.1.99',
      'v0.9.9',
      'v1.3.0-beta',
      'v3.0',
      '../v2.0.0',
      'v02.0.0',
    ]) {
      expect(Release.newer(manifest(tag), current: '1.2.3'), isNull);
    }
    for (final flag in ['draft', 'prerelease']) {
      expect(
        Release.newer(manifest('v2.0.0')..[flag] = true, current: '1.2.3'),
        isNull,
      );
    }
    final r = Release.newer(manifest('v1.10.0'), current: '1.2.3')!;
    expect(
      r.uri.toString(),
      'https://github.com/skyonave/exile_check/releases/download/v1.10.0/exile-check-win64.zip',
    );
    expect(
      ReleaseUpdates.validRedirect(
        Uri.parse('https://release-assets.githubusercontent.com/path'),
      ),
      isTrue,
    );
    for (final url in [
      'https://example.org',
      'https://github.com.evil.example',
      'http://objects.githubusercontent.com/',
      'https://objects.githubusercontent.com:8443/path',
    ]) {
      expect(ReleaseUpdates.validRedirect(Uri.parse(url)), isFalse);
    }
  });
  test('beta can upgrade to its stable release but skips drafts and betas', () {
    const beta = '0.1.0-beta.2';
    expect(Release.newer(manifest('v0.1.0'), current: beta)?.version, '0.1.0');
    expect(Release.newer(manifest('v0.0.9'), current: beta), isNull);
    expect(Release.newer(manifest('v0.1.0-beta.3'), current: beta), isNull);
    expect(
      Release.newer(manifest('v0.1.0')..['draft'] = true, current: beta),
      isNull,
    );
  });
  test('missing digest, duplicate installers or oversized asset rejected', () {
    for (final field in [
      {'digest': null},
      {'size': 200000000},
      {'state': 'incomplete'},
    ]) {
      final json = manifest('v2.0.0');
      (json['assets'][0] as Map).addAll(field);
      expect(
        () => Release.newer(json, current: '1.0.0'),
        throwsFormatException,
      );
    }
    final json = manifest('v2.0.0');
    json['assets'].add(json['assets'][0]);
    expect(() => Release.newer(json, current: '1.0.0'), throwsFormatException);
  });
  test('extracts without sending UI callbacks to the worker isolate', () async {
    final dir = Directory.systemTemp.createTempSync('release-test-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final archive = Archive();
    for (final name in [
      'exile_check.exe',
      'exile_apply.exe',
      'flutter_windows.dll',
      'data/app.so',
      'data/icudtl.dat',
      'data/flutter_assets/AssetManifest.bin',
      'data/flutter_assets/assets/catalog.json',
      'data/flutter_assets/assets/artwork/trade.json',
      'hotkey_manager_windows_plugin.dll',
      'screen_retriever_windows_plugin.dll',
      'tray_manager_plugin.dll',
      'window_manager_plugin.dll',
    ]) {
      archive.addFile(ArchiveFile(name, data.length, data));
    }
    final bytes = ZipEncoder().encode(archive);
    final release = Release.newer(
      manifest('v0.4.1', bytes: bytes),
      current: '0.4.0',
    )!;
    // A ReceivePort, like the UI state behind the callbacks, cannot be sent.
    final port = ReceivePort();
    addTearDown(port.close);
    final events = port.take(3).toList();
    await release.prepareArchive(
      Stream.value(bytes),
      dir,
      progress: (fraction) => port.sendPort.send(fraction),
      stage: (stage) => port.sendPort.send(stage),
    );
    expect(await events, [1.0, UpdateStage.verify, UpdateStage.extract]);
    expect(File('${dir.path}/next/data/app.so').readAsBytesSync(), data);
    expect(File('${dir.path}/exile-check-win64.zip').existsSync(), isFalse);
  });
  test('no executable left for a broken stream or wrong hash', () async {
    final dir = Directory.systemTemp.createTempSync('release-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final r = Release.newer(manifest('v2.0.0'), current: '1.0.0')!;
    for (final bytes in [
      [0, 2, 3, 4],
      [1],
      [1, 2, 3, 4, 5],
    ]) {
      await expectLater(
        r.verifyAndSave(Stream.value(bytes), dir),
        throwsFormatException,
      );
      expect(dir.listSync(), isEmpty);
    }
    final file = await r.verifyAndSave(
      Stream.fromIterable([
        [1, 2],
        [3, 4],
      ]),
      dir,
    );
    expect(file.readAsBytesSync(), data);
  });
}
