// CI replaces the parent executable in a disposable copy of the app with
// this AOT program. The Windows helper then installs and starts the real app.
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:exile_check/services/release_updates.dart';
import 'package:exile_check/services/update_package.dart';

Future<void> main(List<String> args) async {
  final exe = File(Platform.resolvedExecutable);
  if (!Platform.isWindows ||
      Platform.environment['GITHUB_ACTIONS'] != 'true' ||
      !exe.path.endsWith(r'\update-probe\exile_check.exe') ||
      args.isNotEmpty) {
    throw StateError('Expected the disposable CI installation');
  }
  final zip = File('build/exile-check-win64.zip').absolute;
  final digest = await sha256.bind(zip.openRead()).first;
  // Beta packages still need a rehearsal even though they are not offered
  // by the stable update channel.
  final version = Platform.environment['APP_VERSION']!.split('-').first;
  final release = Release.newer({
    'tag_name': 'v$version',
    'draft': false,
    'prerelease': false,
    'assets': [
      {
        'name': zip.uri.pathSegments.last,
        'size': await zip.length(),
        'state': 'uploaded',
        'digest': 'sha256:$digest',
      },
    ],
  }, current: '0.0.0')!;
  final stage = await exe.parent.createTemp('.exile-swap-');
  final port = ReceivePort();
  try {
    // Capture an object that cannot be sent to a worker, like the real UI.
    await release.prepareArchive(
      zip.openRead(),
      stage,
      progress: (fraction) {
        if (fraction == 1) port.sendPort.send('downloaded');
      },
      stage: (step) => port.sendPort.send(step.name),
    );
    await armUpdate(stage, () async => null);
  } finally {
    port.close();
  }
}
