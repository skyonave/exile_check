import 'dart:io';

import 'package:exile_check/catalog/artwork_store.dart';
import 'package:exile_check/catalog/item_catalog.dart';
import 'package:exile_check/catalog/poe_artwork.dart';

/// Run from the project root before building a portable offline release.
Future<void> main(List<String> args) async {
  if (args.length > 1 || args.contains('--help')) {
    stdout.writeln('dart run tool/prefetch_icons.dart [output-directory]');
    return;
  }
  final target = Directory(args.singleOrNull ?? 'assets/artwork');
  final catalog = ItemCatalog.fromJson(
    await File('assets/catalog.json').readAsString(),
  );
  final service = PoeArtwork(store: ArtworkStore(target));
  try {
    final result = await service.prefetch(
      catalog.icons,
      onError: (url, error) => stderr.writeln('$url $error'),
      onProgress: (p) {
        if (p.done % 20 == 0 || p.done == p.total) {
          stdout.writeln(
            '${p.indexing ? "Sections" : "Icons"} ${p.done}/${p.total}, errors ${p.failed}',
          );
        }
      },
    );
    stdout.writeln('${target.absolute.path} $result');
    if (result.stopped || result.failedImages + result.failedSections != 0) {
      exitCode = 1;
    }
  } finally {
    service.close();
  }
}
