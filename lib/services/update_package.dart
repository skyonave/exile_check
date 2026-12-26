import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';

const _required = {
  'exile_check.exe',
  'exile_apply.exe',
  'flutter_windows.dll',
  'data/app.so',
  'data/icudtl.dat',
  'data/flutter_assets/AssetManifest.bin',
  'data/flutter_assets/assets/catalog.json',
  'data/flutter_assets/assets/artwork/trade.json',
  'hotkey_manager_windows_plugin.dll',
  'screen_retriever_windows_plugin.dll',
  'tray_manager_plugin.dll',
  'window_manager_plugin.dll',
};

// Only extract into the private staging directory. Never extract over a live
// installation. ZIP names must also be safe on case-insensitive Windows volumes.
void extractUpdate(File zip, Directory stage) {
  final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync(), verify: true);
  final files = <String>{};
  var expanded = 0;
  final next = Directory('${stage.path}/next')..createSync();
  for (final entry in archive) {
    final path = entry.name.replaceAll(r'\', '/');
    final parts = path.split('/');
    if (entry.isDirectory && parts.last.isEmpty) parts.removeLast();
    if (entry.isSymbolicLink ||
        parts.isEmpty ||
        parts.any(
          (p) =>
              p.isEmpty ||
              p.endsWith('.') ||
              p.endsWith(' ') ||
              RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(p) ||
              RegExp(
                r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
                caseSensitive: false,
              ).hasMatch(p),
        )) {
      throw const FormatException('Unsafe archive path');
    }
    if (entry.isDirectory) continue;
    if (!(path.startsWith('data/flutter_assets/') ||
            _required.contains(path) ||
            RegExp(r'^[\w.-]+\.dll$').hasMatch(path)) ||
        !files.add(path.toLowerCase())) {
      throw const FormatException('Unexpected archive entry');
    }
    expanded += entry.size;
    if (expanded > 512 * 1024 * 1024 ||
        files.length > 30000 ||
        entry.size < 0) {
      throw const FormatException('Oversized update');
    }
    final file = File('${next.path}/$path');
    file.parent.createSync(recursive: true);
    final bytes = entry.content;
    if (bytes.length != entry.size) {
      throw const FormatException('Truncated file');
    }
    file.writeAsBytesSync(bytes);
  }
  for (final name in _required) {
    final file = File('${next.path}/$name');
    if (!file.existsSync() || file.lengthSync() == 0) {
      throw FormatException('Missing $name');
    }
  }
}

// The old process continues serving hotkeys until the GUI-subsystem helper has
// opened a handle to it. Never exit on a failed or incomplete hand-off.
Future<void> armUpdate(
  Directory stage,
  Future<String?> Function() snapshot,
) async {
  // Finish optional UI work before the helper starts its parent-exit timer.
  final session = await snapshot().timeout(
    const Duration(seconds: 2),
    onTimeout: () => null,
  );
  if (session != null) {
    await File(
      '${stage.path}/session.json',
    ).writeAsString(session, flush: true);
  }
  final helper = await File(
    '${stage.parent.path}/exile_apply.exe',
  ).copy('${stage.path}/apply.exe');
  final process = await Process.start(
    helper.path,
    ['$pid'],
    workingDirectory: stage.path,
    mode: ProcessStartMode.detached,
  );
  final marker = File('${stage.path}/armed');
  for (int n = 0; n < 200; n++) {
    if (await marker.exists()) {
      await File(
        '${stage.path}/commit',
      ).writeAsString('${process.pid}', flush: true);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw const FileSystemException('Update helper failed to start');
}

class UpdateLaunch {
  UpdateLaunch._(this.stage, this.rollback);
  final Directory stage;
  final bool rollback;

  static UpdateLaunch? parse(List<String> args, {Directory? root}) {
    if (args.length != 1) return null;
    final match = RegExp(
      r'^--(updated|rollback)=(\.exile-swap-[a-zA-Z0-9_-]+)$',
    ).firstMatch(args.single);
    if (match == null) return null;
    final dir = root ?? File(Platform.resolvedExecutable).parent;
    final stage = Directory('${dir.path}/${match[2]}');
    if (FileSystemEntity.typeSync(stage.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        !File('${stage.path}/commit').existsSync()) {
      return null;
    }
    return UpdateLaunch._(stage, match[1] == 'rollback');
  }

  String? readSession() {
    final file = File('${stage.path}/session.json');
    if (!file.existsSync() || file.lengthSync() > 512 * 1024) return null;
    return file.readAsStringSync();
  }

  Future<void> ready() async {
    if (!rollback) await File('${stage.path}/ready').create();
    // Wait for the helper to acknowledge startup and release its executable.
    for (int n = 0; n < 60; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!await File('${stage.path}/complete').exists()) continue;
      try {
        await stage.delete(recursive: true);
        return;
      } on FileSystemException {
        // It may still be exiting. Keep the backup on any persistent failure.
      }
    }
  }
}
