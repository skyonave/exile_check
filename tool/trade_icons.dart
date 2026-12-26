import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:exile_check/market/market_http.dart';

/// Refresh Trade IDs and localized labels together. Reuse existing PoE2DB
/// textures by unique art name and fetch only missing PNGs from the Trade CDN.
Future<void> main(List<String> args) async {
  final dir = Directory('assets/artwork');
  final index = File('${dir.path}/trade.json');
  final textures = <String, Set<String>>{};
  for (final file in dir.listSync().whereType<File>()) {
    if (!file.path.endsWith('.json') || file.path == index.path) continue;
    final data = jsonDecode(await file.readAsString());
    if (data is! List) continue;
    for (final row in data) {
      final src = row[2] as String;
      final fileName = '${sha256.convert(utf8.encode(src))}.webp';
      if (File('${dir.path}/$fileName').existsSync()) {
        (textures[Uri.parse(src).pathSegments.last.split('.').first] ??= {})
            .add(fileName);
      }
    }
  }
  final http = MarketHttp();
  Future<List<Json>> groups(String host) async {
    final data = args.isEmpty
        ? (await http.send(
            Uri.https('$host.pathofexile.com', '/api/trade2/data/static'),
          )).data
        : jsonDecode(
            await File('${args.single}/static-$host.json').readAsString(),
          );
    return rows(object(data)['result']);
  }

  final List<Json> en;
  final ru = <String, String>{};
  try {
    en = await groups('www');
    for (final g in await groups('ru')) {
      for (final r in rows(g['entries'])) {
        if (r['text'] is String) ru[r['id']] = r['text'];
      }
    }
  } finally {
    http.close();
  }
  final entries = <String, Json>{}, downloads = <String, Uri>{};
  // Lineage gems come from the poe.ninja exchange, outside Trade /static.
  if (await index.exists()) {
    final previous = object(jsonDecode(await index.readAsString()));
    for (final entry in previous.entries) {
      final gem = object(entry.value);
      if (gem['group'] == 'LineageSupportGems') entries[entry.key] = gem;
    }
  }
  for (final g in en) {
    for (final r in rows(g['entries'])) {
      final id = r['id'] as String;
      if (id == 'sep') continue;
      final path = r['image'] as String;
      if (!path.startsWith('/gen/image/') || !path.endsWith('.png')) {
        throw FormatException(path);
      }
      final url = Uri.https('web.poecdn.com', path);
      final stem = url.pathSegments.last.split('.').first;
      final bundled = textures[stem]?.singleOrNull;
      final fileName = bundled ?? '${sha256.convert(utf8.encode(path))}.png';
      if (bundled == null) downloads[fileName] = url;
      entries[id] = {
        'en': r['text'],
        'ru': ru[id] ?? r['text'],
        'asset': fileName,
        'group': g['id'],
      };
    }
  }
  if (entries.length < 100 || !entries.containsKey('divine')) {
    throw const FormatException('Incomplete Trade data');
  }
  stdout.writeln('${entries.length} IDs, ${downloads.length} CDN images');
  final queue = downloads.entries.iterator;
  final client = HttpClient()
    ..maxConnectionsPerHost = 2
    ..connectionTimeout = const Duration(seconds: 6);
  int failures = 0, done = 0;
  bool paused = false;
  Future<void> worker() async {
    while (!paused && queue.moveNext()) {
      final entry = queue.current;
      final file = File('${dir.path}/${entry.key}');
      if (await file.exists()) continue;
      try {
        final req = await client.getUrl(entry.value);
        req.followRedirects = false;
        final res = await req.close().timeout(const Duration(seconds: 12));
        if (res.statusCode != 200) {
          if ([403, 429, 503].contains(res.statusCode)) paused = true;
          await res.listen(null).cancel();
          throw HttpException('HTTP ${res.statusCode}');
        }
        final bytes = <int>[];
        await for (final part in res.timeout(const Duration(seconds: 10))) {
          bytes.addAll(part);
          if (bytes.length > 2000000) {
            throw const FormatException('image too large');
          }
        }
        if (bytes.length < 24 ||
            bytes[0] != 137 ||
            ascii.decode(bytes.sublist(1, 4)) != 'PNG') {
          throw const FormatException('invalid PNG');
        }
        await file.writeAsBytes(bytes);
        if (++done % 20 == 0) stdout.writeln('Downloaded $done');
      } on Exception catch (e) {
        stderr.writeln('${entry.value.pathSegments.last}: $e');
        if (++failures >= 6) paused = true;
      }
    }
  }

  try {
    await Future.wait([worker(), worker()]);
  } finally {
    client.close(force: true);
  }
  if (paused || failures > 0) throw StateError('Incomplete Trade icons');
  await index.writeAsString(jsonEncode(entries));
  stdout.writeln('Saved ${entries.length} icons');
}
