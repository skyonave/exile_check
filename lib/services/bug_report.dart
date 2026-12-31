import 'dart:convert';
import 'dart:io';

import 'release_updates.dart';

typedef ReportReceipt = ({String id, DateTime expiresAt});

class ReportLimit implements Exception {
  const ReportLimit(this.delay);
  final Duration delay;
}

// Only the already parsed item and app-generated search body are eligible.
// A trade note can be free text. Never include it or re-read the clipboard.
final _private = RegExp(
  r'poesessid|authorization\s*:|cookie\s*:|bearer\s+\S|[A-Z]:[\\/]+Users[\\/]|/home/|\x00|https?://|@\S+|(?:password|token|secret|whisper|account)\s*[:=]',
  caseSensitive: false,
);
String? reportItem(String text) {
  final item = text
      .split(
        RegExp(
          r'^\s*(?:Note|Примечание|Заметка)\s*:',
          multiLine: true,
          caseSensitive: false,
        ),
      )
      .first
      .trim();
  if (!RegExp(
        r'^(Класс предмета|Item Class):\s*\S',
        caseSensitive: false,
      ).hasMatch(item) ||
      _private.hasMatch(item) ||
      utf8.encode(item).length > 65536) {
    return null;
  }
  return item;
}

bool _allowed(Map<String, dynamic> data) {
  final encoded = jsonEncode(data);
  return utf8.encode(encoded).length <= 262144 &&
      !_private.hasMatch(encoded) &&
      !RegExp(
        r'"(?:account|whisper|headers|cookie|authorization|token|email|password|clipboard|secret|sessionid)"\s*:',
        caseSensitive: false,
      ).hasMatch(encoded);
}

class BugReport {
  const BugReport(
    this.category,
    this.description, {
    this.tab,
    this.error,
    this.league,
    this.itemText,
    this.tradeRequest,
    this.recognition,
    this.log,
    this.png,
  });

  final String category, description;
  final String? tab, error;
  final String? league, itemText, log, png;
  final Map<String, dynamic>? tradeRequest, recognition;

  BugReport withEvidence({
    String? diagnostics,
    String? screenshot,
    required String source,
  }) => BugReport(
    category,
    '$description; screenshot=$source',
    tab: tab,
    error: error,
    league: league,
    itemText: itemText,
    tradeRequest: tradeRequest,
    recognition: recognition,
    log: diagnostics,
    png: screenshot,
  );

  Map<String, Object> payload(bool en) {
    var scan = recognition;
    if (scan != null && !_allowed(scan)) {
      // Prioritize player choices and original candidates over per-slot scores
      // if a densely occupied Quad would exceed the JSON attachment budget.
      scan = {...scan, 'detailsOmitted': true}
        ..remove('decisions')
        ..remove('prices');
    }
    final files = <String, Object>{
      'itemText': ?itemText,
      if (tradeRequest case final body? when _allowed(body))
        'tradeRequest': body,
      if (scan != null && _allowed(scan)) 'recognition': scan,
      'diagnostics': ?log,
      'screenshotPng': ?png,
    };
    return {
      'schemaVersion': 1,
      'consent': true,
      'category': category,
      'appVersion': appVersion,
      'description': description,
      'context': {
        'locale': en ? 'en' : 'ru',
        'tab': ?tab,
        'errorCode': ?error,
        if (league case final name?
            when name.length <= 128 && !_private.hasMatch(name))
          'league': name,
      },
      if (files.isNotEmpty) 'attachments': files,
    };
  }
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
