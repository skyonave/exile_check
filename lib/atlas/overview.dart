import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'book.dart';
import 'projection.dart';

Matrix4 atlasTransform(AtlasProjection p) => Matrix4.identity()
  ..translateByDouble(p.flatWidth / 2, p.dy.toDouble(), 0, 1)
  ..multiply(Matrix4.identity()..setEntry(3, 1, p.k))
  ..translateByDouble(-p.cx, -p.cy, 0, 1)
  ..scaleByDouble(p.width / p.flatWidth, p.height / p.flatHeight, 1, 1);

// Feather the perimeter, including both HUD cutouts. A shared
// quarter-resolution alpha mask leaves the original PNG untouched.
ui.Image atlasMask(AtlasProjection p) {
  final w = p.width.toDouble(), h = p.height.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(.25);
  final shape = Path()
    ..moveTo(18, 18)
    ..lineTo(w - 18, 18)
    ..lineTo(w - 18, h - 84)
    ..lineTo(w - 128, h - 84)
    ..lineTo(w - 128, h - 18)
    ..lineTo(128, h - 18)
    ..lineTo(128, h - 84)
    ..lineTo(18, h - 84)
    ..close();
  canvas.drawPath(
    shape,
    Paint()
      ..color = Colors.white
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync((w / 4).ceil(), (h / 4).ceil());
  picture.dispose();
  return image;
}

Rect tileRect(AtlasTile tile) {
  final ref = tile.reference;
  return Rect.fromLTWH(
    ref.origin.x.toDouble(),
    ref.origin.y.toDouble(),
    ref.width.toDouble(),
    ref.height.toDouble(),
  );
}

// Only allocate pages touched by a capture. No pixel test for black:
// opaque fog stays black and unsampled terrain stays transparent.
class AtlasPage {
  AtlasPage(this.x, this.y);
  static const span = 4096, pixels = 512;
  final int x, y;
  final tiles = <AtlasTile>[];
  Rect get rect => Rect.fromLTWH(
    x.toDouble(),
    y.toDouble(),
    span.toDouble(),
    span.toDouble(),
  );
  late final File file;
  bool ready = false;
  void identify(Directory folder) {
    final sources = tiles
        .map(
          (t) =>
              '${t.file.uri.pathSegments.last}@${t.reference.origin.x},${t.reference.origin.y}',
        )
        .join('/');
    final id = sha256.convert(utf8.encode(sources)).toString().substring(0, 16);
    file = File('${folder.path}/overview-v1-${x}_${y}_$id.png');
  }
}

class AtlasOverview extends ChangeNotifier {
  AtlasOverview(AtlasBook book) : folder = book.folder {
    const span = AtlasPage.span;
    final index = <(int, int), AtlasPage>{};
    for (final (i, tile) in book.tiles.indexed) {
      _order[tile] = i;
      final rect = tileRect(tile);
      for (
        var y = (rect.top / span).floor() * span;
        y < rect.bottom;
        y += span
      ) {
        for (
          var x = (rect.left / span).floor() * span;
          x < rect.right;
          x += span
        ) {
          final page = index.putIfAbsent((x, y), () => AtlasPage(x, y));
          page.tiles.add(tile);
        }
      }
    }
    for (final page in index.values) {
      page.identify(folder);
      pages.add(page);
    }
  }
  final Directory folder;
  final pages = <AtlasPage>[];
  bool _disposed = false, failed = false, done = false;
  int get readyCount => pages.where((p) => p.ready).length;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static Future<Map<String, File>> _existing(Directory dir) => Isolate.run(() {
    final pattern = RegExp(r'^overview-v1--?\d+_-?\d+_[a-f0-9]{16}\.png$');
    final found = <String, File>{};
    for (final file in dir.listSync(followLinks: false).whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (pattern.hasMatch(name) && file.lengthSync() > 32) found[name] = file;
    }
    return found;
  });

  Future<void> prepare() async {
    final masks = <(int, int), ui.Image>{};
    try {
      final existing = await _existing(folder);
      if (_disposed) return;
      for (final p in pages) {
        p.ready = existing.remove(p.file.uri.pathSegments.last) != null;
      }
      notifyListeners();
      final pending = pages.where((p) => !p.ready).toList();
      // Limit in-flight image data even if the entire atlas is uncached.
      for (var i = 0; i < pending.length && !_disposed; i += 6) {
        final batch = pending.skip(i).take(6).toList();
        await _render(batch, masks);
        if (!_disposed) notifyListeners();
      }
      // Replace only our own obsolete previews after the replacement is ready.
      for (final f in existing.values) {
        if (_disposed) break;
        try {
          await f.delete();
        } on FileSystemException {
          continue;
        }
      }
    } on Exception {
      failed = true; // read-only storage: keep the original viewer available
    } finally {
      for (final mask in masks.values) {
        mask.dispose();
      }
      done = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<ui.Image> _decode(AtlasTile t) async {
    final codec = await ui.instantiateImageCodec(
      await t.file.readAsBytes(),
      targetWidth: math.max(1, t.projection.width ~/ 8),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _render(
    List<AtlasPage> batch,
    Map<(int, int), ui.Image> masks,
  ) async {
    final recorders = <AtlasPage, ui.PictureRecorder>{};
    final targets = <AtlasTile, List<Canvas>>{};
    for (final page in batch) {
      final rec = ui.PictureRecorder();
      recorders[page] = rec;
      final canvas = Canvas(rec)
        ..scale(AtlasPage.pixels / AtlasPage.span)
        ..translate(-page.x.toDouble(), -page.y.toDouble());
      for (final tile in page.tiles) {
        (targets[tile] ??= []).add(canvas);
      }
    }
    // Source order must be identical across page boundaries.
    final sources = targets.keys.toList()
      ..sort((a, b) => _order[a]!.compareTo(_order[b]!));
    try {
      for (var i = 0; i < sources.length && !_disposed; i += 6) {
        final items = sources.skip(i).take(6).toList();
        final images = await Future.wait(
          items.map(_decode),
          cleanUp: (img) => img.dispose(),
        );
        try {
          for (final (j, tile) in items.indexed) {
            final p = tile.projection;
            final mask = p.k == 0
                ? null
                : masks.putIfAbsent((p.width, p.height), () => atlasMask(p));
            final image = images[j];
            final rect = tileRect(tile);
            final dest = Offset.zero & rect.size;
            final src = Rect.fromLTWH(
              0,
              0,
              image.width.toDouble(),
              image.height.toDouble(),
            );
            for (final canvas in targets[tile]!) {
              canvas.save();
              canvas.translate(rect.left, rect.top);
              canvas.transform(atlasTransform(p).storage);
              if (mask != null) canvas.saveLayer(dest, Paint());
              canvas.drawImageRect(
                image,
                src,
                dest,
                Paint()..filterQuality = FilterQuality.low,
              );
              if (mask != null) {
                canvas.drawImageRect(
                  mask,
                  Rect.fromLTWH(
                    0,
                    0,
                    mask.width.toDouble(),
                    mask.height.toDouble(),
                  ),
                  dest,
                  Paint()
                    ..blendMode = BlendMode.dstIn
                    ..filterQuality = FilterQuality.low,
                );
                canvas.restore();
              }
              canvas.restore();
            }
          }
        } finally {
          for (final image in images) {
            image.dispose();
          }
        }
      }
      for (final page in batch) {
        if (_disposed) return;
        final picture = recorders.remove(page)!.endRecording();
        try {
          final image = await picture.toImage(
            AtlasPage.pixels,
            AtlasPage.pixels,
          );
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            if (_disposed) return;
            final tmp = File('${page.file.path}.$pid.tmp');
            await tmp.writeAsBytes(png!.buffer.asUint8List());
            if (_disposed) {
              await tmp.delete();
              return;
            }
            await tmp.rename(page.file.path);
            page.ready = true;
          } finally {
            image.dispose();
          }
        } finally {
          picture.dispose();
        }
      }
    } finally {
      for (final rec in recorders.values) {
        rec.endRecording().dispose();
      }
    }
  }

  final _order = <AtlasTile, int>{};
}
