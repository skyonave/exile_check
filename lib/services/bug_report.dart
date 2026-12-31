import 'dart:convert';
import 'dart:io';

import 'release_updates.dart';

typedef ReportReceipt = ({String id, DateTime expiresAt});

class ReportLimit implements Exception {
  const ReportLimit(this.delay);
  final Duration delay;
}

/// Only pass app-defined labels, catalog IDs, enums and counters here.
/// Never serialize a screen snapshot, a listing or an exception message.
class BugReport {
  const BugReport(this.category, this.description, {this.tab, this.error});

  final String category, description;
  final String? tab, error;

  Map<String, Object> payload(bool en) => {
    'schemaVersion': 1,
    'consent': true,
    'category': category,
    'appVersion': appVersion,
    'description': description,
    'context': {
      'locale': en ? 'en' : 'ru',
      'tab': ?tab,
      'errorCode': ?error,
    },
  };
}

final _endpoint = Uri.https('84.243.182.209', '/v1/reports');
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

Future<ReportReceipt> sendBugReport(BugReport report, bool en) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<ReportReceipt> send() async {
    final request = await client.postUrl(_endpoint);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    final body = utf8.encode(jsonEncode(report.payload(en)));
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    if (response.statusCode == 429) {
      final seconds = int.tryParse(response.headers.value('retry-after') ?? '');
      throw ReportLimit(Duration(seconds: (seconds ?? 600).clamp(1, 86400)));
    }
    if (response.statusCode != 201) {
      throw HttpException('Report HTTP ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 4096) {
        throw const FormatException('Oversized report receipt');
      }
      bytes.addAll(chunk);
    }
    if (jsonDecode(utf8.decode(bytes)) case {
      'id': final String id,
      'expiresAt': final String date,
    } when _uuid.hasMatch(id)) {
      return (id: id, expiresAt: DateTime.parse(date).toLocal());
    }
    throw const FormatException('Invalid report receipt');
  }

  try {
    return await send().timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}
