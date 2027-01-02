import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/game_input.dart';
import '../stash/scanner.dart';
import 'book.dart';
import 'storage.dart';
import 'vision.dart';
import 'registration.dart';

typedef AtlasCapture = ({AtlasShot shot, StashViewport view});

Future<AtlasCapture?> captureAtlas() => Isolate.run(
  () => readGameMap((frame, view) {
    final shot = AtlasShot.read(frame);
    return shot == null ? null : (shot: shot, view: view);
  }),
);

// This small, non-interactive status strip sits above the retained crop.
class AtlasBadge {
  static const _channel = MethodChannel('exile_check/atlas');
  static const _marks = MethodChannel('exile_check/atlas_marks');
  static Future<void> clear() async {
    try {
      await _marks.invokeMethod<void>('clear');
      await _channel.invokeMethod<void>('clear');
    } on MissingPluginException {
      return;
    }
  }

  // Draw only the bounding rectangle of the visible lilies. The layer is
  // click-through and is removed before accepting a new position.
  static Future<void> highlight(
    StashViewport view,
    List<Pixel> marks,
    bool Function() active,
  ) async {
    if (marks.isEmpty) return;
    final scale = view.height / 720;
    final centers = [
      for (final p in marks) Offset((p.x + 68.5) * scale, (p.y + 61.5) * scale),
    ];
    final radius = scale * 13;
    final area = centers
        .map((c) => Rect.fromCircle(center: c, radius: radius + 3 * scale))
        .reduce((a, b) => a.expandToInclude(b));
    final x = area.left.floor(), y = area.top.floor();
    final width = area.right.ceil() - x, height = area.bottom.ceil() - y;
    if (width * height > 16000000) return;
    final pixels = Uint8List(width * height * 4);
    for (final c in centers) {
      final px = c.dx.round() - x, py = c.dy.round() - y;
      final outer = (radius + 2 * scale).ceil();
      for (var j = -outer; j <= outer; j++) {
        for (var i = -outer; i <= outer; i++) {
          final d = i * i + j * j;
          if (d > (radius + 2 * scale) * (radius + 2 * scale) ||
              d < (radius - 2 * scale) * (radius - 2 * scale)) {
            continue;
          }
          final bright =
              d >= (radius - scale) * (radius - scale) &&
              d <= (radius + scale) * (radius + scale);
          final k = ((py + j) * width + px + i) * 4;
          pixels[k] = bright ? 124 : 13;
          pixels[k + 1] = bright ? 227 : 18;
          pixels[k + 2] = bright ? 255 : 24;
          pixels[k + 3] = 255;
        }
      }
    }
    if (active()) {
      await _marks.invokeMethod<bool>('paint', [
        view.window,
        x,
        y,
        width,
        height,
        pixels,
        view.width,
        view.height,
      ]);
    }
  }

  static Future<void> paint(
    StashViewport view,
    String text,
    bool warning,
    bool Function() active,
  ) async {
    final scale = view.height / 1440;
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Segoe UI',
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: warning ? const Color(0xffffb68c) : const Color(0xff9dead6),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 510);
    final w = ((label.width + 32) * scale).ceil(), h = (42 * scale).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, label.width + 32, 42),
      Paint()..color = const Color(0xf214171d),
    );
    label.paint(canvas, Offset(16, (42 - label.height) / 2));
    label.dispose();
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    try {
      final bytes = Uint8List.sublistView(
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
      );
      for (var i = 0; i < bytes.length; i += 4) {
        final r = bytes[i];
        bytes[i] = bytes[i + 2];
        bytes[i + 2] = r;
      }
      if (active()) {
        await _channel.invokeMethod<bool>('paint', [
          view.window,
          (146 * scale).round(),
          (18 * scale).round(),
          w,
          h,
          bytes,
          view.width,
          view.height,
        ]);
      }
    } finally {
      image.dispose();
    }
  }
}

class AtlasSession extends ChangeNotifier {
  static const pollInterval = Duration(milliseconds: 100);
  AtlasSession(Directory settings, String league)
    : root = AtlasBook(settings, league);
  final AtlasBook root;
  AtlasStorage? storage;
  int _reading = 0;
  Future<void> refreshStorage() async {
    if (_disposed) return;
    final id = ++_reading;
    try {
      final result = await AtlasStorage.read(root.folder);
      if (!_disposed && _reading == id) {
        storage = result;
        notifyListeners();
      }
    } on FileSystemException {
      // A file may disappear during a scan. Keep the last reading.
    }
  }

  late final sections = [root];
  late AtlasBook book = root;
  AtlasFrame? _pending;
  int get total => sections.fold(0, (n, b) => n + b.tiles.length);
  void nextSection() {
    if (busy) return;
    book = sections[(sections.indexOf(book) + 1) % sections.length];
    status = null;
    _pending = null;
    notifyListeners();
  }

  Future<void> clearSection() async {
    await book.clear();
    if (sections.length > 1) {
      sections.remove(book);
      book = sections.last;
    }
    _pending = null;
    status = null;
    failed = false;
    await refreshStorage();
    if (!_disposed) notifyListeners();
  }

  Future<AtlasResult> accept(AtlasShot shot, bool Function() current) async {
    final pending = _pending;
    final candidates = [
      book,
      ...sections.where((b) => b != book && b.tiles.isNotEmpty),
    ];
    // Keep a normal pan independent of atlas size. Try the vicinity of
    // the last view before transferring the global index to the worker.
    final last = book.viewport;
    final nearby = <AtlasReference>[];
    if (last != null && book.tiles.length > 8) {
      final origin = Pixel(last.left.round(), last.top.round());
      for (final tile in book.tiles.reversed) {
        final d = tile.reference.origin - origin;
        if (d.x.abs() < shot.width && d.y.abs() < shot.height) {
          nearby.add(tile.reference);
        }
        if (nearby.length >= 8) break;
      }
      nearby.sort(
        (a, b) => b.origin
            .squaredDistanceTo(origin)
            .compareTo(a.origin.squaredDistanceTo(origin)),
      );
    }
    final quick = nearby.isEmpty
        ? null
        : await AtlasFrame.match(shot, [nearby]);
    if (!current()) return AtlasResult.lost;
    final match = quick?.offset != null
        ? quick!
        : await AtlasFrame.match(shot, [
            for (final b in candidates) b.references,
            if (pending != null) [pending.reference],
          ]);
    if (!current()) return AtlasResult.lost;
    final frame = match.frame, offset = match.offset;
    if (frame.reference.peaks.length < 8) return AtlasResult.empty;
    if (offset == null) {
      _pending = frame;
      return AtlasResult.lost;
    }
    // A disconnected view is provisional. Only save it if a second,
    // displaced view confirms the terrain. Never guess a gap on the map.
    if (match.section == candidates.length) {
      if (offset.x.abs() < shot.width * .18 &&
          offset.y.abs() < shot.height * .18) {
        return AtlasResult.lost;
      }
      final folder = Directory(
        '${root.folder.path}/part-${DateTime.now().microsecondsSinceEpoch}',
      );
      final part = AtlasBook.section(folder, root.league);
      final first = await part.place(
        pending!,
        const Pixel(0, 0),
        current,
      );
      if (first != AtlasResult.added) return first;
      sections.add(part);
      book = part;
    } else {
      book = candidates[match.section];
    }
    _pending = null;
    return book.place(frame, offset, current);
  }

  Future<void> reconnect() async {
    if (sections.length < 2 || _disposed) return;
    final plan = await planAtlasJoins([
      for (final b in sections) b.references,
    ], File('${root.folder.path}/pairs-v1.json'));
    for (final join in plan) {
      final base = sections[join.base],
          part = sections[join.part],
          shift = join.shift;
      if (book == part) {
        book = base;
        if (part.viewport case final view?) {
          base.viewport = view.shift(
            Offset(shift.x.toDouble(), shift.y.toDouble()),
          );
          base.viewProjection = part.viewProjection;
        }
      }
      base.attach(part, shift);
      sections.removeAt(join.part);
    }
  }

  bool loading = true, failed = false, running = false, _disposed = false;
  AtlasResult? status;
  int _run = 0;
  Future<void>? _worker;
  Future<void> load() async {
    try {
      await root.load();
      if (await root.folder.exists()) {
        final folders = await root.folder
            .list(followLinks: false)
            .where(
              (f) =>
                  f is Directory &&
                  RegExp(r'^part-\d+$').hasMatch(
                    f.uri.pathSegments.where((p) => p.isNotEmpty).last,
                  ),
            )
            .cast<Directory>()
            .toList();
        folders.sort((a, b) => a.path.compareTo(b.path));
        for (final folder in folders) {
          if (_disposed) break;
          final part = AtlasBook.section(folder, root.league);
          await part.load();
          if (part.tiles.isNotEmpty) sections.add(part);
        }
        if (sections.length > 1 && root.tiles.isEmpty && !root.damaged) {
          sections.remove(root);
        }
        await reconnect();
        book = sections.reduce(
          (a, b) => a.tiles.length >= b.tiles.length ? a : b,
        );
      }
    } catch (_) {
      failed = true;
    }
    loading = false;
    unawaited(refreshStorage());
    if (!_disposed) notifyListeners();
  }

  void start(bool en, String shortcut) {
    if (loading || running || _disposed || _worker != null) return;
    failed = false;
    running = true;
    final run = ++_run;
    _worker = _collect(run, en, shortcut)
        .then((_) async {
          try {
            await reconnect();
          } catch (_) {
            failed = true;
          }
        })
        .whenComplete(() {
          _worker = null;
          running = false;
          unawaited(refreshStorage());
          unawaited(AtlasBadge.clear());
          if (!_disposed) notifyListeners();
        });
  }

  void stop() {
    _pending = null;
    _run++;
    if (running) unawaited(AtlasBadge.clear());
    running = false;
  }

  bool get busy => loading || _worker != null;

  Future<void> _collect(int run, bool en, String shortcut) async {
    bool active() => _run == run && !_disposed;
    AtlasReference? previous;
    var settled = false;
    var seen = DateTime.now();
    String? badge;
    StashViewport? last;
    while (active()) {
      final timer = Stopwatch()..start();
      var interval = const Duration(milliseconds: 380);
      try {
        final capture = GameInput.game() == null ? null : await captureAtlas();
        if (!active()) return;
        if (capture == null || GameInput.game() != capture.view.window) {
          _pending = null;
          if (badge != null) await AtlasBadge.clear();
          badge = null;
          previous = null;
          settled = false;
          if (DateTime.now().difference(seen) > const Duration(seconds: 45)) {
            return;
          }
        } else {
          interval = pollInterval;
          seen = DateTime.now();
          final now = AtlasReference(const Pixel(0, 0), capture.shot);
          final stable =
              last == capture.view && (previous?.sameView(now) ?? false);
          if (!stable) {
            if (settled) await AtlasBadge.clear();
            settled = false;
            previous = now;
          }
          if (stable && !settled) {
            status = await accept(capture.shot, active);
            if (!active()) return;
            await AtlasBadge.highlight(
              capture.view,
              capture.shot.lilies(),
              active,
            );
            settled = true;
          }
          final message = !settled
              ? (en ? 'Hold still…' : 'Останови карту…')
              : switch (status) {
                  AtlasResult.lost =>
                    en
                        ? 'New area · pan by a third'
                        : 'Новая область · сдвинь на треть',
                  AtlasResult.empty =>
                    en
                        ? 'Move to an explored area'
                        : 'Перейди к открытой области',
                  _ =>
                    en
                        ? 'Tiles ${book.tiles.length}    Lilies ${book.lilies.length}'
                        : 'Фрагменты ${book.tiles.length}    Лилии ${book.lilies.length}',
                };
          if (active() && (badge != message || last != capture.view)) {
            await AtlasBadge.paint(
              capture.view,
              '$message    ·    $shortcut',
              settled &&
                  status != AtlasResult.added &&
                  status != AtlasResult.known,
              active,
            );
            last = capture.view;
            badge = message;
          }
        }
      } on StashError {
        await AtlasBadge.clear();
        badge = null;
        previous = null;
        settled = false;
        if (DateTime.now().difference(seen) > const Duration(seconds: 45)) {
          failed = true;
          return;
        }
      } catch (_) {
        failed = true;
        return;
      }
      final delay = interval - timer.elapsed;
      if (delay > Duration.zero) await Future<void>.delayed(delay);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
