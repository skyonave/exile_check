import 'dart:ffi';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import '../services/diagnostics.dart';

enum OcrLanguage {
  ru(1, 'RU'),
  en(2, 'EN');

  const OcrLanguage(this.flag, this.label);
  final int flag;
  final String label;
}

enum OcrResult { installed, cancelled, restart, failed }

Future<int> _languages() => Isolate.run(() {
  final read = DynamicLibrary.executable()
      .lookupFunction<Int32 Function(), int Function()>('ExileOcrLanguages');
  return read();
});

Future<int> _install(OcrLanguage language) => Isolate.run(() {
  final run = DynamicLibrary.executable()
      .lookupFunction<Uint32 Function(Int32), int Function(int)>(
        'ExileInstallOcr',
      );
  final code = run(language.flag);
  diagnostics.event('ocr-install ${language.label} exit=$code');
  return code;
});

class OcrSetup extends ChangeNotifier {
  OcrSetup({this.detect = _languages, this.install = _install});

  final Future<int> Function() detect;
  final Future<int> Function(OcrLanguage language) install;
  int? _available;
  int _revision = 0;
  OcrLanguage? installing;
  OcrResult? result;

  bool missing(OcrLanguage language) =>
      _available != null && (_available! & language.flag) == 0;

  void unavailable() {
    if (_available == 0 || installing != null) return;
    ++_revision;
    _available = 0;
    result = null;
    notifyListeners();
  }

  Future<void> check() async {
    if (installing != null) return;
    final revision = ++_revision;
    try {
      final mask = await detect();
      if (revision != _revision || mask < 0) return;
      _available = mask;
      result = null;
      notifyListeners();
    } catch (error, stack) {
      diagnostics.error('ocr-check', error, stack);
    }
  }

  Future<bool> add(OcrLanguage language) async {
    if (installing != null || !missing(language)) return false;
    final revision = ++_revision;
    installing = language;
    result = null;
    notifyListeners();
    try {
      final code = await install(language);
      if (revision != _revision) return false;
      if (code == 0) {
        final mask = await detect();
        if (revision != _revision) return false;
        if (mask >= 0) _available = mask;
        result = mask >= 0 && !missing(language)
            ? OcrResult.installed
            : OcrResult.failed;
      } else {
        result = switch (code) {
          1223 => OcrResult.cancelled,
          3010 => OcrResult.restart,
          _ => OcrResult.failed,
        };
      }
    } catch (error, stack) {
      if (revision != _revision) return false;
      diagnostics.error('ocr-install', error, stack);
      result = OcrResult.failed;
    } finally {
      if (revision == _revision) {
        installing = null;
        notifyListeners();
      }
    }
    return result == OcrResult.installed;
  }

  @override
  void dispose() {
    ++_revision;
    super.dispose();
  }
}
