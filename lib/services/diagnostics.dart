import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'release_updates.dart';

final diagnostics = Diagnostics(
  File(
    "${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}/ExileCheck/diagnostics.log",
  ),
);

class Diagnostics {
  Diagnostics(this.file);
  final File file;
  static const maxBytes = 64 * 1024;
  String? _lastErrorCode;
  String? get lastErrorCode => _lastErrorCode;

  // Read only the active application log. Ignore unrelated or injected lines.
  Future<String?> reportLog() async {
    try {
      final length = await file.length();
      if (length == 0) return null;
      final start = length > maxBytes ? length - maxBytes : 0;
      final lines = await file
          .openRead(start, length)
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .toList();
      return cleanLog(lines);
    } on FileSystemException {
      return null;
    }
  }

  static String? cleanLog(List<String> lines) {
    final event = RegExp(
      r'^\d{4}-\d\d-\d\dT[\d:.Z+-]+ \[\d+\] (?:start |exit-|trade |ocr-|update-|expedition |rollback|[a-z-]+ [A-Za-z0-9_]+$)',
    );
    final frame = RegExp(r'^#\d+\s+');
    final sensitive = RegExp(
      r'poesessid|authorization|cookie|bearer\s|whisper|password|token\s*[:=]|api[_-]?key|https?://|@|\x00',
      caseSensitive: false,
    );
    final local = RegExp(
      r'(?:file:/+|[a-z]:[\\/]|/(?:home|Users)/)[^)]*',
      caseSensitive: false,
    );
    final output = <String>[];
    var bytes = 0;
    for (final line in lines.reversed) {
      if (line.isEmpty || !(event.hasMatch(line) || frame.hasMatch(line))) {
        continue;
      }
      final safe = sensitive.hasMatch(line)
          ? '[redacted]'
          : line.replaceAll(local, '[local]');
      bytes += utf8.encode(safe).length + 1;
      if (bytes > maxBytes) break;
      output.add(safe);
    }
    return output.isEmpty ? null : output.reversed.join('\n');
  }

  void install() {
    FlutterError.onError = (details) {
      error('flutter', details.exception, details.stack);
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (exception, stack) {
      error('dart', exception, stack);
      return true;
    };
    event('start $appVersion');
  }

  void error(String source, Object exception, StackTrace? stack) {
    // Only the internal operation name and exception type, never log contents.
    final code = '$source.${exception.runtimeType}';
    _lastErrorCode =
        RegExp(r'^[a-z-]{1,40}\.[A-Za-z0-9_]{1,64}$').hasMatch(code)
        ? code
        : null;
    // Exception messages can contain item text, commands or server responses.
    final frames = stack
        ?.toString()
        .split('\n')
        .where((line) => line.startsWith('#'))
        .take(10)
        .map((line) => line.length > 200 ? line.substring(0, 200) : line)
        .join('\n');
    event('$source ${exception.runtimeType}\n${frames ?? ''}');
  }

  void event(String message) {
    try {
      file.parent.createSync(recursive: true);
      if (file.existsSync() && file.lengthSync() >= maxBytes) {
        file.renameSync('${file.path}.old');
      }
      file.writeAsStringSync(
        '${DateTime.now().toIso8601String()} [$pid] $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } on FileSystemException {
      // Logging must also work as a no-op on a read-only profile.
    }
  }
}
