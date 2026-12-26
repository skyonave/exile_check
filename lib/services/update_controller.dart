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
  UpdateStage stage = UpdateStage.download;
  bool get busy => checking || installing;

  Future<void> check({bool install = false}) async {
    if (busy) return;
    final selected = available;
    installing = install && selected != null;
    checking = true;
    failed = false;
    percent = 0;
    stage = UpdateStage.download;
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
        diagnostics.event('update-download ${current.version}');
        notifyListeners();
        await _source.install(
          current,
          stage: (next) {
            if (stage == next) return;
            stage = next;
            diagnostics.event('update-${next.name}');
            notifyListeners();
          },
          snapshot: () async => snapshot?.call(),
          progress: (fraction) {
            final next = (fraction * 100).floor().clamp(0, 100);
            if (next == percent) return;
            percent = next;
            notifyListeners();
          },
        );
        stage = UpdateStage.restart;
        notifyListeners();
        await onRestart();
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
      return switch (stage) {
        UpdateStage.download =>
          en ? 'Downloading $percent%' : 'Загрузка $percent%',
        UpdateStage.verify => en ? 'Checking archive…' : 'Проверка архива…',
        UpdateStage.extract => en ? 'Extracting…' : 'Распаковка…',
        UpdateStage.prepare => en ? 'Saving session…' : 'Сохранение сессии…',
        UpdateStage.restart => en ? 'Restarting…' : 'Перезапуск…',
      };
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
