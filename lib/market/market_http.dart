import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'trade_limits.dart';

typedef Json = Map<String, dynamic>;
Json object(Object? value) => value is Json ? value : const {};
List<Json> rows(Object? value) =>
    value is List ? value.whereType<Json>().toList() : const [];
num? number(Object? value) => value is num && value.isFinite ? value : null;

class MarketError implements Exception {
  const MarketError(this.message, [this.status, this.english]);
  final String? english;
  final String message;
  final int? status;
  @override
  String toString() => message;

  static const unknownBase = MarketError(
    'Trade не распознал базу предмета. Попробуй отключить «Точная база».',
    400,
    'Trade did not recognize the item base. Try turning off “Exact base”.',
  );
  static const tooComplex = MarketError(
    'Запрос слишком сложный для Trade. Сними часть фильтров.',
    400,
    'Trade query is too complex. Remove some filters.',
  );

  static Future<MarketError> tradeRejection(Stream<List<int>> response) async {
    const fallback = MarketError(
      'Trade отклонил запрос. Проверь лигу и фильтры',
      400,
      'Trade rejected the request. Check the league and filters',
    );
    // Only expose known errors. A proxy may return HTML or echo the request.
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 8192) return fallback;
      bytes.addAll(chunk);
    }
    try {
      final data = object(jsonDecode(utf8.decode(bytes)));
      final message = object(data['error'])['message'];
      if (message == 'Unknown item base type') {
        return unknownBase;
      }
      if (message is String &&
          (message.startsWith('Запрос слишком сложный.') ||
              message.startsWith('Query is too complex.') ||
              message.startsWith('Query too complex.'))) {
        return tooComplex;
      }
    } on FormatException {
      return fallback;
    }
    return fallback;
  }
}

class MarketPause extends MarketError {
  MarketPause(
    this.source,
    this.until, {
    this.preventive = false,
    int? status,
    this.blocked = false,
  }) : super(
         preventive
             ? 'Trade · близко к лимиту'
             : status == 429
             ? '$source · лимит запросов'
             : '$source · пауза',
         status,
         preventive
             ? 'Trade · approaching rate limit'
             : status == 429
             ? '$source · rate limit'
             : '$source · paused',
       );

  final String source;
  final DateTime until;
  final bool preventive;
  // The client stopped a repeat attempt before it reached the server.
  final bool blocked;
}

class Reply {
  const Reply(
    this.data, {
    this.etag,
    this.notModified = false,
    this.maxAge = Duration.zero,
  });
  final Object? data;
  final String? etag;
  final bool notModified;
  final Duration maxAge;
}

typedef Send = Future<Reply> Function(Uri url, {Json? body, String? etag});
Future<Object?> _decode(String text) =>
    Isolate.run<Object?>(() => jsonDecode(text));

class MarketHttp {
  MarketHttp({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final _limits = TradeLimits();
  Future<void> _tradeReady = Future.value();
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..maxConnectionsPerHost = 2
    ..userAgent = 'ExileCheck/0.1 (Windows; personal price checker)';
  final _pause = <String, ({DateTime until, int status})>{};

  Future<Reply> send(Uri url, {Json? body, String? etag}) {
    if (url.host == 'poe.ninja') return _send('poe.ninja', url, body, etag);
    // Check the previous response before dispatching another Trade request.
    // Never queue requests for automatic replay after a cooldown.
    final next = Completer<void>();
    final ready = _tradeReady;
    _tradeReady = next.future;
    return ready
        .then((_) => _send('Trade', url, body, etag))
        .whenComplete(next.complete);
  }

  Future<Reply> _send(String source, Uri url, Json? body, String? etag) async {
    final now = _now();
    final blocked = _pause[source];
    if (blocked != null && blocked.until.isAfter(now)) {
      throw MarketPause(
        source,
        blocked.until,
        status: blocked.status,
        blocked: true,
      );
    }
    if (source == 'Trade') {
      final until = _limits.pauseUntil(url);
      if (until != null && until.isAfter(now)) {
        throw MarketPause(source, until, preventive: true, blocked: true);
      }
    }
    HttpClientRequest? request;
    try {
      Future<Reply> read() async {
        final req = await _client.openUrl(body == null ? 'GET' : 'POST', url);
        request = req;
        req.followRedirects = false;
        req.headers.set('Accept', 'application/json');
        if (etag != null) req.headers.set('If-None-Match', etag);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.add(utf8.encode(jsonEncode(body)));
        }
        final res = await req.close();
        final status = res.statusCode;
        if (source == 'Trade' &&
            (status == 200 || status == 304 || status == 400)) {
          _limits.observe(url, res.headers, _now());
        }
        final age = RegExp(
          r'max-age=(\d+)',
        ).firstMatch(res.headers.value('cache-control') ?? '')?[1];
        final maxAge = Duration(seconds: int.tryParse(age ?? '') ?? 0);
        if (status == 304) {
          await res.drain<void>();
          return Reply(null, notModified: true, etag: etag, maxAge: maxAge);
        }
        if (status == 400 && source == 'Trade') {
          throw await MarketError.tradeRejection(res);
        }
        if (status != 200) {
          await res.listen(null).cancel();
          final retry =
              int.tryParse(res.headers.value('retry-after') ?? '') ?? 60;
          if ([401, 403, 429, 503].contains(status)) {
            final until = _now().add(Duration(seconds: retry));
            _pause[source] = (until: until, status: status);
            if (status == 429) {
              throw MarketPause(source, until, status: 429);
            }
          }
          throw MarketError(
            switch (status) {
              401 || 403 => '$source ограничил доступ (HTTP $status)',
              400 => '$source отклонил запрос. Проверь лигу и фильтры',
              _ => '$source · HTTP $status',
            },
            status,
            switch (status) {
              401 || 403 => '$source denied access (HTTP $status)',
              400 =>
                '$source rejected the request. Check the league and filters',
              _ => '$source · HTTP $status',
            },
          );
        }
        final out = StringBuffer();
        await for (final part in res.transform(utf8.decoder)) {
          if (out.length + part.length > 24000000) {
            throw MarketError(
              '$source · слишком большой ответ',
              null,
              '$source response too large',
            );
          }
          out.write(part);
        }
        return Reply(
          await _decode(out.toString()),
          etag: res.headers.value('etag'),
          maxAge: maxAge,
        );
      }

      return await read().timeout(const Duration(seconds: 15));
    } on TimeoutException {
      request?.abort();
      throw MarketError(
        '$source не ответил вовремя',
        null,
        '$source timed out',
      );
    } on IOException {
      throw MarketError(
        '$source недоступен. Проверь подключение',
        null,
        '$source offline. Check your connection',
      );
    } on FormatException {
      throw MarketError(
        '$source вернул неожиданный ответ',
        null,
        'Unexpected $source response',
      );
    }
  }

  void close() => _client.close(force: true);
}

class Snapshot {
  const Snapshot(
    this.data,
    this.updated,
    this.next, {
    this.etag,
    this.stale = false,
  });
  final Object? data;
  final DateTime updated, next;
  final String? etag;
  final bool stale;
}

/// One snapshot per complete overview URL. No timer, polling or per-item keys.
class MarketCache {
  MarketCache(this.send, {Directory? directory, DateTime Function()? clock})
    : root =
          directory ??
          Directory(
            '${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}/ExileCheck/market-v1',
          ),
      now = clock ?? DateTime.now;
  final Directory root;
  final DateTime Function() now;
  final Send send;
  static const ttl = Duration(hours: 4);
  final _memory = <Uri, Snapshot>{};
  final _pending = <Uri, Future<Snapshot>>{};
  final _errors = <Uri, ({DateTime until, Exception error})>{};

  File _file(Uri uri) =>
      File('${root.path}/${sha256.convert(utf8.encode(uri.toString()))}.json');

  Future<Snapshot?> _read(Uri uri) async {
    final file = _file(uri);
    try {
      if (!await file.exists() || await file.length() > 36000000) return null;
      final data = object(await _decode(await file.readAsString()));
      if (data['url'] != uri.toString() || data['data'] == null) return null;
      final updated = DateTime.parse('${data['updated']}');
      if (updated.isAfter(now())) return null;
      return Snapshot(
        data['data'],
        updated,
        DateTime.parse('${data['next']}'),
        etag: data['etag']?.toString(),
        stale: data['stale'] == true,
      );
    } on Exception {
      return null;
    }
  }

  Future<void> _write(Uri uri, Snapshot s) async {
    final file = _file(uri);
    final tmp = File('${file.path}.$pid.part');
    try {
      await root.create(recursive: true);
      await tmp.writeAsString(
        jsonEncode({
          'url': uri.toString(),
          'updated': s.updated.toUtc().toIso8601String(),
          'next': s.next.toUtc().toIso8601String(),
          'etag': s.etag,
          'stale': s.stale,
          'data': s.data,
        }),
      );
      await tmp.rename(file.path);
    } on IOException {
      // The in-memory TTL still applies on a read-only disk.
    }
  }

  Future<Snapshot> get(Uri uri, {required bool Function(Object?) valid}) =>
      _pending.putIfAbsent(
        uri,
        () => _load(uri, valid).whenComplete(() {
          _pending.remove(uri);
        }),
      );

  Future<Snapshot> _load(Uri uri, bool Function(Object?) valid) async {
    final failure = _errors[uri];
    if (failure != null && now().isBefore(failure.until)) throw failure.error;
    final saved = _memory[uri] ?? await _read(uri);
    final previous = saved != null && valid(saved.data) ? saved : null;
    if (previous != null && now().isBefore(previous.next)) {
      return _memory[uri] = previous;
    }
    Snapshot result;
    try {
      final res = await send(uri, etag: previous?.etag);
      final data = res.notModified ? previous?.data : res.data;
      if (!valid(data)) {
        throw const MarketError(
          'Пустой или неизвестный формат справочника',
          null,
          'Empty or invalid data index',
        );
      }
      final time = now();
      result = Snapshot(
        data,
        time,
        time.add(res.maxAge > ttl ? res.maxAge : ttl),
        etag: res.etag,
      );
      _errors.remove(uri);
    } on Exception catch (error) {
      // The HTTP layer already owns the deadline. Don't turn a short pause
      // into a two-minute failure or cache stale data for four hours.
      if (error is MarketPause) {
        if (previous == null) rethrow;
        return Snapshot(
          previous.data,
          previous.updated,
          error.until,
          etag: previous.etag,
          stale: true,
        );
      }
      if (previous == null) {
        _errors[uri] = (
          until: now().add(const Duration(minutes: 2)),
          error: error,
        );
        rethrow;
      }
      result = Snapshot(
        previous.data,
        previous.updated,
        now().add(ttl),
        etag: previous.etag,
        stale: true,
      );
    }
    _memory[uri] = result;
    await _write(uri, result);
    return result;
  }
}
