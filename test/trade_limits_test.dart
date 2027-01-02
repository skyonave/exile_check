import 'dart:io';
import 'package:exile_check/market/market_http.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late MarketHttp http;
  late DateTime now;
  late Uri search, fetch, stats;
  late int hits;
  late void Function(HttpResponse) reply;

  setUp(() async {
    now = DateTime.utc(2026);
    hits = 0;
    http = MarketHttp(clock: () => now);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final root = Uri.http('127.0.0.1:${server.port}', '/api/trade2/');
    search = root.resolve('search/poe2/Standard');
    fetch = root.resolve('fetch/a,b');
    stats = root.resolve('data/stats');
    server.listen((request) async {
      hits++;
      await request.drain<void>();
      final response = request.response;
      reply(response);
      if (response.statusCode == 200) response.write('{"result":[]}');
      await response.close();
    });
  });
  tearDown(() async {
    http.close();
    await server.close(force: true);
  });

  void quota(HttpResponse r, String policy, String state) {
    r.headers
      ..set('X-Rate-Limit-Policy', policy)
      ..set('X-Rate-Limit-Rules', 'ip,account')
      ..set('X-Rate-Limit-IP', '5:10:60, 30:300:600')
      ..set('X-Rate-Limit-IP-State', state)
      ..set('X-Rate-Limit-Account', '10:60:120')
      ..set('X-Rate-Limit-Account-State', '1:60:0');
  }

  Matcher pause(int seconds, {bool preventive = true}) => throwsA(
    isA<MarketPause>()
        .having((p) => p.until, 'deadline', now.add(Duration(seconds: seconds)))
        .having((p) => p.preventive, 'preventive', preventive),
  );

  test(
    'last spare search triggers a minute pause before concurrent POSTs leave',
    () async {
      reply = (r) => quota(r, 'search-policy', '28:300:0,3:10:0');
      await http.send(search, body: {});
      reply = (r) => quota(r, 'search-policy', '29:300:0,3:10:0');
      await Future.wait([
        http.send(search, body: {}).then((r) => expect(r.data, isNotNull)),
        expectLater(http.send(search, body: {}), pause(60)),
      ]);
      expect(hits, 2);
      now = now.add(const Duration(seconds: 59));
      await expectLater(
        http.send(search.replace(path: '/api/trade2/search/poe2/Test')),
        pause(1),
      );
      expect(hits, 2);
      now = now.add(const Duration(seconds: 1));
      await http.send(search);
      expect(hits, 3);
    },
  );

  test(
    'fetch cooldown blocks pagination and new searches but allows other policies',
    () async {
      reply = (r) => quota(r, 'search', '1:10:0');
      await http.send(search);
      reply = (r) => quota(r, 'fetch', '4:10:0');
      await http.send(fetch);
      await expectLater(http.send(fetch.resolve('c,d')), pause(60));
      await expectLater(http.send(search), pause(60));
      reply = (r) => quota(r, 'data', '1:10:0');
      await http.send(stats);
      expect(hits, 3);
    },
  );

  test(
    'shared policy, account rule, 304, malformed and reordered windows',
    () async {
      reply = (r) => quota(r, 'shared', 'bad,1:10:0');
      await http.send(fetch);
      reply = (r) {
        quota(r, 'shared', 'malformed,1:10:0');
        r.headers.set('X-Rate-Limit-Account-State', '9:60:0');
        r.statusCode = 304;
      };
      expect((await http.send(search)).notModified, isTrue);
      await expectLater(http.send(fetch), pause(60));
      expect(hits, 2);
    },
  );

  test(
    'full long window and an active restriction cannot expire prematurely',
    () async {
      reply = (r) => quota(r, 'fetch', '30:300:0,4:10:0');
      await http.send(fetch);
      await expectLater(http.send(search), pause(300));
      now = now.add(const Duration(seconds: 300));
      reply = (r) => quota(r, 'fetch', '3:10:90');
      await http.send(fetch);
      await expectLater(http.send(fetch), pause(90));
      expect(hits, 2);
    },
  );

  test(
    'absent or malformed state never treats the 600s penalty as a cooldown',
    () async {
      reply = (r) => quota(r, 'search', 'bad:300:0,4:60:0,1:10:0');
      await http.send(search);
      reply = (r) {};
      await http.send(search);
      expect(hits, 2);
    },
  );

  test(
    'server Retry-After is respected even when longer than a minute',
    () async {
      reply = (r) {
        r.statusCode = 429;
        r.headers.set('Retry-After', '600');
      };
      await expectLater(
        http.send(search),
        throwsA(
          isA<MarketPause>()
              .having(
                (p) => p.until,
                'deadline',
                now.add(const Duration(seconds: 600)),
              )
              .having((p) => p.status, 'HTTP status', 429)
              .having((p) => p.blocked, 'local', false),
        ),
      );
      now = now.add(const Duration(seconds: 60));
      await expectLater(
        http.send(search),
        throwsA(
          isA<MarketPause>()
              .having(
                (p) => p.until,
                'deadline',
                now.add(const Duration(seconds: 540)),
              )
              .having((p) => p.status, 'prior HTTP status', 429)
              .having((p) => p.blocked, 'local', true),
        ),
      );
      expect(hits, 1);
      now = now.add(const Duration(seconds: 540));
      reply = (r) {};
      await http.send(search);
      expect(hits, 2);
    },
  );

  test(
    'a preventive pause is not cached as a two-minute dictionary failure',
    () async {
      final dir = Directory.systemTemp.createTempSync('limits-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cache = MarketCache(http.send, clock: () => now, directory: dir);
      reply = (r) => quota(r, 'data', '4:10:0');
      await http.send(stats);
      await expectLater(cache.get(stats, valid: (_) => true), pause(60));
      now = now.add(const Duration(minutes: 1));
      await cache.get(stats, valid: (_) => true);
      expect(hits, 2);
    },
  );
}
