import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/screens/report_bar.dart';
import 'package:exile_check/screens/ui.dart';
import 'package:exile_check/services/bug_report.dart';
import 'package:exile_check/services/release_updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '12345678-0000-4000-8000-0123456789ab';
const _report = BugReport('stash', 'Scan failed', error: 'frame');

// Keep the real HTTP encoding and parsing, but route only to a loopback server.
class _Native extends HttpOverrides {}

class _Loopback implements HttpClient {
  _Loopback(this.inner, this.port);
  final HttpClient inner;
  final int port;
  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;
  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    expect(url.toString(), 'https://84.243.182.209/v1/reports');
    return inner.postUrl(Uri.http('127.0.0.1:$port', url.path));
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'one JSON POST, validates receipt, handles limits and refuses redirects',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var calls = 0;
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/reports');
        expect(request.headers.contentType?.mimeType, 'application/json');
        expect(request.headers.value('authorization'), isNull);
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'schemaVersion': 1,
          'appVersion': appVersion,
          'consent': true,
          'category': 'stash',
          'description': 'Scan failed',
          'context': {'locale': 'en', 'errorCode': 'frame'},
        });
        final response = request.response;
        switch (++calls) {
          case 1:
            response.statusCode = 201;
            response.write('{"id":"$_id","expiresAt":"2027-01-31T12:00:00Z"}');
          case 2:
            response.statusCode = 429;
            response.headers.set('retry-after', '45');
          case 3:
            response.statusCode = 201;
            response.write('{"id":"bad","expiresAt":"2027-01-31T12:00:00Z"}');
          default:
            response.statusCode = 303;
            response.headers.set('location', '/unexpected');
        }
        await response.close();
      });
      Future<ReportReceipt> send() {
        final client = _Native().createHttpClient(null);
        return HttpOverrides.runZoned(
          () => sendBugReport(_report, true),
          createHttpClient: (_) => _Loopback(client, server.port),
        );
      }

      final receipt = await send();
      expect(receipt.id, _id);
      expect(receipt.expiresAt.toUtc(), DateTime.utc(2027, 1, 31, 12));
      await expectLater(
        send(),
        throwsA(
          isA<ReportLimit>().having(
            (error) => error.delay.inSeconds,
            'seconds',
            45,
          ),
        ),
      );
      await expectLater(send(), throwsFormatException);
      await expectLater(send(), throwsA(isA<HttpException>()));
      expect(calls, 4);
    },
  );

  Widget bar(
    Future<ReportReceipt> Function(BugReport, bool) send, {
    bool en = false,
  }) => ExileUi(
    en: en,
    assets: TradeAssets.fromJson(
      File('assets/artwork/trade.json').readAsStringSync(),
    ),
    switchLanguage: () {},
    child: MaterialApp(
      home: Material(
        child: Center(
          child: SizedBox(
            width: 420,
            child: ReportBar(
              report: () => _report,
              details: 'scan status',
              send: send,
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('one click, no prompt or background send, copy only on request', (
    tester,
  ) async {
    final result = Completer<ReportReceipt>();
    var calls = 0;
    String? copied;
    final channel = tester.binding.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => channel.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      bar((report, en) {
        expect(en, isFalse);
        expect(report, _report);
        calls++;
        return result.future;
      }),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    final action = find.text('Отправить отчёт');
    await tester.tap(action);
    await tester.tap(action);
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Отправка…'), findsOneWidget);
    result.complete((id: _id, expiresAt: DateTime(2027, 1, 31)));
    await tester.pumpAndSettle();
    expect(find.text('До 2027-01-31'), findsOneWidget);
    expect(copied, isNull);
    await tester.tap(find.text('EC-$_id'));
    await tester.pumpAndSettle();
    expect(copied, 'EC-$_id');
    expect(calls, 1);
  });

  testWidgets('EN failure allows only manual retry and obeys Retry-After', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      bar((report, en) async {
        expect(en, isTrue);
        if (++calls == 1) throw const SocketException('offline');
        throw const ReportLimit(Duration(seconds: 10));
      }, en: true),
    );
    await tester.tap(find.text('Send bug report'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery unconfirmed'), findsOneWidget);
    expect(calls, 1);
    await tester.tap(find.text('Retry report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Retry after'), findsOneWidget);
    await tester.tap(find.text('Send bug report'));
    await tester.pump(const Duration(seconds: 11));
    expect(calls, 2);
    expect(find.textContaining('Retry after'), findsNothing);
  });
}
