import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exile_check/catalog/trade_assets.dart';
import 'package:exile_check/stash/quad.dart';
import 'package:exile_check/stash/quad_catalog.dart';
import 'package:exile_check/stash/reader.dart';
import 'package:exile_check/stash/scanner.dart';
import 'package:flutter_test/flutter_test.dart';

// Draw a packed inventory independently of the scanner's template sampling.
Future<StashFrame> _grid(
  List<TradeAsset> items,
  int height,
  int cells,
  Map<int, String> expected,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(height / 1151);
  final step = 672 ~/ cells;
  var slot = 0;
  for (final item in items) {
    final codec = await ui.instantiateImageCodec(
      File(item.asset).readAsBytesSync(),
    );
    final image = (await codec.getNextFrame()).image;
    final (w, h) = switch (item.id) {
      'origin-core' ||
      'origin-cradle' ||
      'breachlord-sac' ||
      'shattered-triskelion' ||
      'the-triskelion-reforged' => (2, 2),
      'head-of-the-king' => (3, 2),
      _ => (1, 1),
    };
    if (slot % cells + w > cells) slot += cells - slot % cells;
    final rect = ui.Rect.fromLTWH(
      18.0 + slot % cells * step,
      135.0 + (slot ~/ cells) * step,
      step * w.toDouble(),
      step * h.toDouble(),
    );
    canvas.drawRect(rect, ui.Paint()..color = const ui.Color(0xff05051c));
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect,
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    image.dispose();
    codec.dispose();
    expected[slot] = item.id;
    slot += w;
    if (slot % cells == 0) slot += cells;
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(height, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  final pixels = Uint8List.sublistView(data!);
  for (var i = 0; i < pixels.length; i += 4) {
    final red = pixels[i];
    pixels[i] = pixels[i + 2];
    pixels[i + 2] = red;
  }
  return StashFrame(pixels, height, height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'regular and Quad grids preserve fragment identities and stack safety',
    () async {
      final assets = await quadCatalog(
        TradeAssets.fromJson(
          File('assets/artwork/trade.json').readAsStringSync(),
        ),
      );
      final index = await StashScanner().prepareQuad(assets);
      final items = assets.all
          .where((a) => a.ninjaGroup == 'Fragments')
          .toList();
      expect(items.length, greaterThanOrEqualTo(40));
      for (final tab in [StashTab.regular, StashTab.quad]) {
        for (final height in [720, 1080, 1440]) {
          final expected = <int, String>{};
          final frame = await _grid(items, height, tab.cells, expected);
          final result = index.read(frame, layout: QuadLayout(0, 0, tab: tab))!;
          for (final entry in result.positions.entries) {
            for (final area in entry.value) {
              expect(
                entry.key,
                expected[area.slot],
                reason: '$tab $height $area',
              );
              expect(result.stackSizes[area.slot], 1);
            }
          }
          for (final entry in expected.entries) {
            final item = assets.byId(entry.value)!;
            final needsCount =
                item.id.endsWith('-splinter') ||
                item.id == 'call-of-the-shadows';
            if (needsCount) expect(result.counts.containsKey(item.id), isFalse);
            if (result.positions.containsKey(item.id)) continue;
            expect(
              needsCount || item.en.contains('Reliquary Key'),
              isTrue,
              reason: '$tab $height ${item.id}',
            );
            expect(
              result.pending.singleWhere((p) => p.slot == entry.key).candidates,
              contains(item.id),
            );
          }
        }
      }
    },
  );
}
