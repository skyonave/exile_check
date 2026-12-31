import 'dart:io';
import 'package:exile_check/services/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('diagnostics rotate and exclude exception messages', () {
    final dir = Directory.systemTemp.createTempSync('diagnostics-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/test.log');
    final log = Diagnostics(file);
    file.writeAsStringSync('x' * Diagnostics.maxBytes);
    log.error('dart', FormatException('private'), StackTrace.current);
    expect(log.lastErrorCode, 'dart.FormatException');
    expect(File('${file.path}.old').lengthSync(), Diagnostics.maxBytes);
    final text = file.readAsStringSync();
    expect(text, contains('FormatException'));
    expect(text, contains('#0'));
    expect(text, isNot(contains('private')));
    Diagnostics(File('${file.path}/invalid')).event('unwritable');
  });
}
