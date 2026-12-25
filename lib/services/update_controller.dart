import 'dart:async';
import 'package:flutter/foundation.dart';
import 'diagnostics.dart';
import 'release_updates.dart';

class UpdateController extends ChangeNotifier {
  UpdateController(this.onRestart, {ReleaseUpdates? source})
    : _source = source ?? ReleaseUpdates();

  final ReleaseUpdates _source;
  final Future<void> Function() onRestart;
  Future<String?> Function()? snapshot;
  Release? available;
  bool checking = false, installing = false, failed = false, checked = false;
  int percent = 0;
  bool get busy => checking || installing;

  Future<void> check({bool install = false}) async {
    if (busy) return;
    final selected = available;
    installing = install && selected != null;
    checking = true;
    failed = false;
    percent = 0;
    notifyListeners();
    try {
      final current = await _source.check();
      available = current;
      checked = true;
      if (installing &&
          current != null &&
          selected != null &&
          current.version == selected.version &&
          current.digest == selected.digest) {
        checking = false;
        notifyListeners();
        await _source.install(
          current,
          snapshot: () async => snapshot?.call(),
          progress: (fraction) {
            final next = (fraction * 100).floor().clamp(0, 100);
            if (next == percent) return;
            percent = next;
            notifyListeners();
          },
        );
        await onRestart();
        return;
      }
    } catch (error, stack) {
      diagnostics.error('update', error, stack);
      failed = true;
    }
    checking = false;
    installing = false;
    notifyListeners();
  }

  String status(bool en) {
    if (installing) {
      if (checking) return en ? 'Checking…' : 'Проверка…';
      if (percent >= 100) return en ? 'Preparing…' : 'Подготовка…';
      return en ? 'Downloading $percent%' : 'Загрузка $percent%';
    }
    if (checking) return en ? 'Checking…' : 'Проверка…';
    if (failed) {
      return en ? 'Update failed · retry' : 'Ошибка обновления · повторить';
    }
    if (available case final release?) {
      return en
          ? 'Update to ${release.version}'
          : 'Обновить до ${release.version}';
    }
    if (checked) {
      return en ? 'v$appVersion · up to date' : 'v$appVersion · обновлений нет';
    }
    return en ? 'Check for updates' : 'Проверить обновления';
  }
}
