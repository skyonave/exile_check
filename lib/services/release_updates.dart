import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'update_package.dart';
import 'package:crypto/crypto.dart';

const appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.5.3',
);
const _repo = 'skyonave/exile_check';
const _asset = 'exile-check-win64.zip';
const _limit = 128 * 1024 * 1024;

enum UpdateStage { download, verify, extract, prepare, restart }

final _version = RegExp(
  r'^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$',
);

class Release {
  const Release._(this.version, this.size, this.digest);
  final String version, digest;
  final int size;
  Uri get uri =>
      Uri.https('github.com', '/$_repo/releases/download/v$version/$_asset');

  static Release? newer(
    Map<String, dynamic> json, {
    String current = appVersion,
  }) {
    if (json['draft'] != false || json['prerelease'] != false) return null;
    final tag = json['tag_name'];
    if (tag is! String || !tag.startsWith('v')) return null;
    final version = tag.substring(1);
    final installedBase = current.replaceFirst(RegExp(r'-beta\.[1-9]\d*$'), '');
    if (!_version.hasMatch(version) || !_version.hasMatch(installedBase)) {
      return null;
    }
    final next = version.split('.').map(int.parse).toList();
    final installed = installedBase.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      if (next[i] > installed[i]) break;
      if (next[i] < installed[i]) return null;
      if (i == 2 && current == installedBase) return null;
    }
    final assets = json['assets'];
    if (assets is! List) throw const FormatException('Missing asset list');
    final asset = assets
        .whereType<Map>()
        .where((a) => a['name'] == _asset)
        .singleOrNull;
    final size = asset?['size'];
    final hash = asset?['digest'];
    if (asset?['state'] != 'uploaded' ||
        size is! int ||
        size <= 0 ||
        size > _limit ||
        hash is! String ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid release asset');
    }
    // Never use a download URL supplied by metadata.
    return Release._(version, size, hash.substring(7));
  }

  Future<File> verifyAndSave(
    Stream<List<int>> data,
    Directory dir, {
    void Function(double)? progress,
  }) async {
    final partial = File('${dir.path}/update.part');
    final out = partial.openWrite();
    try {
      var received = 0;
      try {
        await for (final bytes in data) {
          received += bytes.length;
          if (received > size) throw const FormatException('Oversized update');
          out.add(bytes);
          progress?.call(received / size);
        }
      } finally {
        await out.close();
      }
      if (received != size ||
          (await sha256.bind(partial.openRead()).first).toString() != digest) {
        throw const FormatException('Update integrity check failed');
      }
      return await partial.rename('${dir.path}/$_asset');
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> prepareArchive(
    Stream<List<int>> data,
    Directory temp, {
    required void Function(double) progress,
    required void Function(UpdateStage) stage,
  }) async {
    final zip = await verifyAndSave(
      data,
      temp,
      progress: (fraction) {
        progress(fraction);
        if (fraction == 1) stage(UpdateStage.verify);
      },
    );
    stage(UpdateStage.extract);
    await _extract(zip.path, temp.path);
    await zip.delete();
  }

  // Keep the worker outside the scope that captures UI callbacks.
  static Future<void> _extract(String zipPath, String tempPath) =>
      Isolate.run(() => extractUpdate(File(zipPath), Directory(tempPath)));
}

class ReleaseUpdates {
  static const interval = Duration(hours: 2);
  static final latest = Uri.https(
    'api.github.com',
    '/repos/$_repo/releases/latest',
  );
  static const _deliveryHosts = {
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
  };
  static bool validRedirect(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      _deliveryHosts.contains(uri.host);
  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'ExileCheck/$appVersion';
  Future<Release?> check() async {
    final client = _client();
    try {
      final request = await client.getUrl(latest);
      request.followRedirects = false;
      request.headers.set('Accept', 'application/vnd.github+json');
      final reply = await request.close().timeout(const Duration(seconds: 10));
      if (reply.statusCode == 404) return null;
      if (reply.statusCode != 200) {
        throw HttpException('GitHub ${reply.statusCode}');
      }
      final data = StringBuffer();
      await for (final part
          in reply
              .timeout(const Duration(seconds: 10))
              .transform(utf8.decoder)) {
        if (data.length + part.length > 1024 * 1024) {
          throw const FormatException('Metadata too large');
        }
        data.write(part);
      }
      final json = jsonDecode(data.toString());
      if (json is! Map<String, dynamic>) {
        throw const FormatException('Invalid release');
      }
      return Release.newer(json);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> install(
    Release release, {
    required void Function(double) progress,
    required void Function(UpdateStage) stage,
    required Future<String?> Function() snapshot,
  }) async {
    final root = File(Platform.resolvedExecutable).parent;
    final temp = await root.createTemp('.exile-swap-');
    final client = _client();
    var started = false;
    try {
      var uri = release.uri;
      for (var i = 0; i < 4; i++) {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        final reply = await req.close().timeout(const Duration(seconds: 20));
        if (reply.isRedirect) {
          final location = reply.headers.value(HttpHeaders.locationHeader);
          if (location == null || !validRedirect(uri.resolve(location))) {
            throw const FormatException('Unexpected redirect');
          }
          uri = uri.resolve(location);
          await reply.listen(null).cancel();
          continue;
        }
        if (reply.statusCode != 200) {
          throw HttpException('Download ${reply.statusCode}');
        }
        await release.prepareArchive(
          reply.timeout(const Duration(seconds: 25)),
          temp,
          progress: progress,
          stage: stage,
        );
        stage(UpdateStage.prepare);
        await armUpdate(temp, snapshot);
        started = true;
        return;
      }
      throw const HttpException('Too many redirects');
    } finally {
      client.close(force: true);
      if (!started) {
        try {
          await temp.delete(recursive: true);
        } on IOException {
          /* Best effort. */
        }
      }
    }
  }
}
