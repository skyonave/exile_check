import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Both a portable build and the writable per-user cache use the same format.
final class ArtworkStore {
  ArtworkStore(this.directory, {this.bundled});

  factory ArtworkStore.windows() {
    final local =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final app = File(Platform.resolvedExecutable).parent;
    return ArtworkStore(
      Directory('$local/ExileCheck/artwork-v1'),
      bundled: Directory('${app.path}/data/flutter_assets/assets/artwork'),
    );
  }

  final Directory directory;
  final Directory? bundled;
  final _pending = <Uri, Future<Uri>>{};
  static const maxImageBytes = 2 * 1024 * 1024;
  static const maxPageBytes = 10 * 1024 * 1024;

  Iterable<File> _files(Uri uri, String ext) sync* {
    final name = '${sha256.convert(utf8.encode(uri.toString()))}.$ext';
    yield File('${directory.path}/$name');
    if (bundled != null) yield File('${bundled!.path}/$name');
  }

  Future<File> _save(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final temp = File(
      '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await temp.writeAsBytes(bytes);
      return await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<File> writeIndex(Uri uri, Object data) =>
      _save(_files(uri, 'json').first, utf8.encode(jsonEncode(data)));

  Future<T?> readIndex<T>(Uri uri, T Function(Object?) decode) async {
    for (final file in _files(uri, 'json')) {
      try {
        if (await file.exists() && await file.length() <= maxPageBytes) {
          return decode(jsonDecode(await file.readAsString()));
        }
      } on IOException {
        continue;
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  static bool _valid(Uint8List bytes) =>
      bytes.length >= 20 &&
      bytes.length <= maxImageBytes &&
      ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ByteData.sublistView(bytes).getUint32(4, Endian.little) + 8 ==
          bytes.length &&
      ascii.decode(bytes.sublist(8, 15), allowInvalid: true) == 'WEBPVP8' &&
      const [32, 76, 88].contains(bytes[15]);

  Future<Uri> image(Uri uri, Future<Uint8List> Function(Uri) fetch) {
    return _pending.putIfAbsent(
      uri,
      () => _image(uri, fetch).whenComplete(() {
        _pending.remove(uri);
      }),
    );
  }

  Future<Uri> _image(Uri uri, Future<Uint8List> Function(Uri) fetch) async {
    final files = _files(uri, 'webp');
    for (final file in files) {
      try {
        if (await file.exists() &&
            await file.length() <= maxImageBytes &&
            _valid(await file.readAsBytes())) {
          return file.uri;
        }
      } on IOException {
        continue;
      }
    }
    final bytes = await fetch(uri);
    if (!_valid(bytes)) throw const FormatException('Invalid WebP');
    return (await _save(files.first, bytes)).uri;
  }
}

final class ArtworkClient {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..maxConnectionsPerHost = 4;
  DateTime? _retryAt;

  Future<Uint8List> get(Uri uri, int limit) async {
    if (_retryAt?.isAfter(DateTime.now()) == true) {
      throw const HttpException('Rate limited');
    }
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close().timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        request.abort();
        throw const HttpException('Timeout');
      },
    );
    if (response.statusCode != 200 || response.contentLength > limit) {
      if (response.statusCode == 429 || response.statusCode == 503) {
        final seconds =
            int.tryParse(response.headers.value('retry-after') ?? '') ?? 60;
        _retryAt = DateTime.now().add(
          Duration(seconds: seconds.clamp(1, 86400)),
        );
      }
      await response.listen(null).cancel();
      if (response.statusCode == 404) {
        throw const FormatException('HTTP 404');
      }
      throw HttpException(
        'HTTP ${response.statusCode} or oversized response',
        uri: uri,
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 6))) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('Oversized response');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  void close() => _client.close(force: true);
}
