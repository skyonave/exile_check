import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'projection.dart';
import 'registration.dart';
import 'vision.dart';

typedef AtlasTile = ({
  File file,
  AtlasReference reference,
  List<Pixel> lilies,
  AtlasProjection projection,
});
typedef Pin = ({Pixel point, String label});

enum AtlasResult { added, known, lost, empty }

class AtlasFrame {
  AtlasFrame(this.shot, this.reference, this.marks);
  final AtlasShot shot;
  final AtlasReference reference;
  final List<Pixel> marks;
  AtlasProjection get projection => AtlasProjection(shot.width, shot.height);

  Future<AtlasTile> tile(File file, Pixel origin) async {
    final ref = reference;
    final hashes = ref.fingerprint();
    final cache = File('${file.path}.atlas1');
    final temp = File('${cache.path}.tmp');
    try {
      final header = Uint32List.fromList([
        0x41544c31,
        shot.width,
        shot.height,
        await file.length(),
        marks.length,
        hashes.length,
      ]);
      final points = Uint16List.fromList([
        for (final p in marks) ...[p.x, p.y],
        ...hashes,
        for (final p in ref.peaks) ...[p.x, p.y],
      ]);
      final data = BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(header))
        ..add(Uint8List.sublistView(points))
        ..add(ref.luma);
      await temp.writeAsBytes(data.takeBytes());
      await temp.rename(cache.path);
      return (
        file: file,
        projection: projection,
        reference: AtlasReference.indexed(
          origin,
          ref.width,
          ref.height,
          cache,
          hashes,
        ),
        lilies: marks.map((p) => p + origin).toList(),
      );
    } on FileSystemException {
      // The PNG alone is sufficient, including on read-only storage.
      return (
        file: file,
        reference: AtlasReference.at(reference, origin),
        projection: projection,
        lilies: marks.map((p) => p + origin).toList(),
      );
    }
  }

  static Future<AtlasTile?> cached(File file, Pixel origin) async {
    final cache = File('${file.path}.atlas1');
    try {
      final handle = await cache.open();
      try {
        final bytes = await handle.read(4096);
        if (bytes.length < 24) return null;
        final header = Uint32List.sublistView(bytes, 0, 24);
        final w = header[1], h = header[2], m = header[4], n = header[5];
        if (header[0] != 0x41544c31 ||
            w == 0 ||
            w > 2160 ||
            h == 0 ||
            h > 720 ||
            w.isOdd ||
            h.isOdd ||
            24 + 4 * m + 2 * n > bytes.length ||
            header[3] != await file.length()) {
          return null;
        }
        final p = AtlasProjection(w, h);
        if (await handle.length() !=
            24 + 4 * m + 6 * n + p.flatWidth * p.flatHeight ~/ 4) {
          return null;
        }
        final coords = Uint16List.sublistView(bytes, 24, 24 + 4 * m);
        final hashes = Uint16List.fromList(
          Uint16List.sublistView(bytes, 24 + 4 * m, 24 + 4 * m + 2 * n),
        );
        return (
          file: file,
          projection: p,
          reference: AtlasReference.indexed(
            origin,
            p.flatWidth,
            p.flatHeight,
            cache,
            hashes,
          ),
          lilies: [
            for (var i = 0; i < coords.length; i += 2)
              origin + Pixel(coords[i], coords[i + 1]),
          ],
        );
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  // Send compact references to the worker, never the books or session.
  static Future<({AtlasFrame frame, int section, Pixel? offset})> match(
    AtlasShot shot,
    List<List<AtlasReference>> sections,
  ) => Isolate.run(() {
    final projection = AtlasProjection(shot.width, shot.height);
    final flat = projection.flatten(shot);
    final reference = AtlasReference(const Pixel(0, 0), flat);
    final frame = AtlasFrame(
      shot,
      reference,
      shot.lilies().map(projection.project).toList(),
    );
    for (final (i, refs) in sections.indexed) {
      final offset = registerAtlas(refs, flat, reference);
      if (offset != null) return (frame: frame, section: i, offset: offset);
    }
    return (frame: frame, section: -1, offset: null);
  });
}

Future<Uint8List> _encode(AtlasShot shot) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(shot.rgba);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: shot.width,
    height: shot.height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  try {
    final codec = await descriptor.instantiateCodec();
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        return Uint8List.sublistView(
          (await image.toByteData(format: ui.ImageByteFormat.png))!,
        );
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

Future<AtlasShot> _decode(File file) async {
  final codec = await ui.instantiateImageCodec(await file.readAsBytes());
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      if (image.width > 2160 ||
          image.height > 720 ||
          image.width.isOdd ||
          image.height.isOdd) {
        throw const FormatException();
      }
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return AtlasShot(image.width, image.height, Uint8List.sublistView(data!));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class AtlasBook {
  AtlasBook.section(this.folder, this.league);
  AtlasBook(Directory settings, this.league)
    : folder = Directory(
        '${settings.path}/atlas-v1/league-${Uri.encodeComponent(league)}',
      );
  final Directory folder;
  final String league;
  static final _pattern = RegExp(r'^(\d+)_(\-?\d+)_(\-?\d+)\.png$');
  final tiles = <AtlasTile>[];
  List<AtlasReference> get references => tiles.map((e) => e.reference).toList();
  final _localPins = <Pin>[];
  final _attached = <AtlasBook, Pixel>{};
  List<Pin> get pins => [
    ..._localPins,
    for (final entry in _attached.entries)
      for (final pin in entry.key._localPins)
        (point: pin.point + entry.value, label: pin.label),
  ];
  // Later images cover earlier ones. Prefer the visible symbol at a seam.
  List<Pixel>? _marks;
  List<Pixel> get lilies => _marks ??= _collectMarks();
  List<Pixel> _collectMarks() {
    final visible = <Pixel>[];
    for (final tile in tiles.reversed) {
      // An elevated icon shifts relative to the ground during a pan.
      // Never collapse neighbours seen together in the same frame.
      final additions = tile.lilies
          .where((p) => visible.every((q) => p.squaredDistanceTo(q) > 400))
          .toList();
      visible.addAll(additions);
    }
    return visible;
  }

  // A logical join keeps both sets of files and their local pin coordinates
  // intact. Reopening the atlas can reconstruct it without a migration.
  void attach(AtlasBook part, Pixel shift) {
    _marks = null;
    _attached[part] = shift;
    for (final e in part._attached.entries) {
      _attached[e.key] = shift + e.value;
    }
    for (final tile in part.tiles) {
      tiles.add((
        file: tile.file,
        projection: tile.projection,
        reference: AtlasReference.at(
          tile.reference,
          tile.reference.origin + shift,
        ),
        lilies: tile.lilies.map((p) => p + shift).toList(),
      ));
    }
    damaged = damaged || part.damaged;
  }

  File get _notes => File('${folder.path}/pins.json');
  ui.Rect? viewport;
  AtlasProjection? viewProjection;
  bool damaged = false;

  Future<void> load() async {
    if (!await folder.exists()) return;
    final files = await folder
        .list(followLinks: false)
        .where((f) => f is File && _pattern.hasMatch(f.uri.pathSegments.last))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    Future<AtlasTile?> readTile(File file) async {
      try {
        final m = _pattern.firstMatch(file.uri.pathSegments.last)!;
        final origin = Pixel(int.parse(m[2]!), int.parse(m[3]!));
        final cached = await AtlasFrame.cached(file, origin);
        if (cached != null) return cached;
        final shot = await _decode(file);
        final match = await AtlasFrame.match(shot, const []);
        return await match.frame.tile(file, origin);
      } on Exception {
        damaged = true;
        return null;
      }
    }

    for (var i = 0; i < files.length; i += 6) {
      final batch = await Future.wait(files.skip(i).take(6).map(readTile));
      tiles.addAll(batch.nonNulls);
    }
    _marks = null;
    if (await _notes.exists()) {
      try {
        final saved = jsonDecode(await _notes.readAsString());
        if (saved is! List) throw const FormatException();
        for (final pin in saved) {
          if (pin case [int x, int y, String label]) {
            _localPins.add((point: Pixel(x, y), label: label));
          }
        }
      } on Exception {
        damaged = true;
      }
    }
  }

  Future<void> setPins(List<Pin> changed) async {
    final local = changed.toList();
    for (final e in _attached.entries) {
      final points = e.key._localPins.map((pin) => pin.point + e.value).toSet();
      final updates = [
        for (final pin in local)
          if (points.contains(pin.point))
            (point: pin.point - e.value, label: pin.label),
      ];
      local.removeWhere((pin) => points.contains(pin.point));
      if (updates.length != e.key._localPins.length ||
          !e.key._localPins.every(updates.contains)) {
        await e.key._writePins(updates);
      }
    }
    await _writePins(local);
  }

  Future<void> _writePins(List<Pin> changed) async {
    final temp = File('${_notes.path}.tmp');
    await temp.writeAsString(
      jsonEncode([
        for (final p in changed) [p.point.x, p.point.y, p.label],
      ]),
      flush: true,
    );
    await temp.rename(_notes.path);
    _localPins
      ..clear()
      ..addAll(changed);
  }

  Future<AtlasResult> place(
    AtlasFrame frame,
    Pixel offset,
    bool Function() current,
  ) async {
    if (!current()) return AtlasResult.lost;
    final shot = frame.shot;
    final reference = frame.reference;
    viewProjection = frame.projection;
    viewport = ui.Rect.fromLTWH(
      offset.x.toDouble(),
      offset.y.toDouble(),
      reference.width.toDouble(),
      reference.height.toDouble(),
    );
    final marks = frame.marks.map((p) => p + offset).toList();
    final known = lilies;
    final addedMark = marks.any(
      (p) => known.every((q) => p.squaredDistanceTo(q) > 400),
    );
    if (references.any((t) {
      final d = t.origin - offset;
      return d.magnitude <= 4 ||
          (!addedMark &&
              d.x.abs() < shot.width * .18 &&
              d.y.abs() < shot.height * .18);
    })) {
      return AtlasResult.known;
    }
    final data = await _encode(shot);
    if (!current()) return AtlasResult.lost;
    await folder.create(recursive: true);
    final file = File(
      '${folder.path}/${DateTime.now().microsecondsSinceEpoch}_${offset.x}_${offset.y}.png',
    );
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(data, flush: true);
    await temp.rename(file.path);
    tiles.add(await frame.tile(file, offset));
    _marks = null;
    return AtlasResult.added;
  }

  Future<void> clear() async {
    for (final part in _attached.keys) {
      await part._clearLocal();
    }
    _attached.clear();
    await _clearLocal();
  }

  Future<void> _clearLocal() async {
    if (await folder.exists()) {
      await for (final f in folder.list(followLinks: false)) {
        if (f is File &&
            (_pattern.hasMatch(
                  f.uri.pathSegments.last.replaceFirst(
                    RegExp(r'\.atlas1$'),
                    '',
                  ),
                ) ||
                f.uri.pathSegments.last == 'pins.json' ||
                f.uri.pathSegments.last == 'pairs-v1.json' ||
                RegExp(
                  r'^overview-v1--?\d+_-?\d+_[a-f0-9]{16}\.png$',
                ).hasMatch(f.uri.pathSegments.last))) {
          await f.delete();
        }
      }
    }
    tiles.clear();
    _marks = null;
    _localPins.clear();
    viewport = null;
    viewProjection = null;
    damaged = false;
  }
}
