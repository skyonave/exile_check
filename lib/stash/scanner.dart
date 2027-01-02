import 'dart:ffi';
import 'dart:math' as math;
import 'dart:isolate';
import 'dart:typed_data' show Endian, Uint8List;
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart' as win;

import '../catalog/trade_assets.dart';
import '../services/artwork_bundle.dart';
import '../services/diagnostics.dart';
import '../services/report_image.dart';
import 'scan_report.dart';
import '../services/chat_bindings.dart';
import 'reader.dart';
import 'quad.dart';
import 'offer_marks.dart';

enum StashError { game, frame, tab, tooltip, artwork, failed }

typedef StashViewport = ({int window, int width, int height});
typedef StashScan = ({StashTab tab, StashRead read});

// Keep a single crop until the appropriate icon index is ready. The game
// can change tabs while icons load, so never recapture for recognition.
class StashCapture {
  StashCapture(StashFrame frame, this.viewport, {QuadLayout? detected})
    : layout =
          detected ?? QuadLayout.detect(frame, viewportWidth: viewport.width),
      _width = frame.width,
      _pixels = TransferableTypedData.fromList([frame.bgra]) {
    special = layout == null ? frame.specialLayout() : null;
    needsIcons =
        !tab.grid &&
        (tab.sockets.any((slot) => slot.$3 == null) ||
            !frame.trustPositions(tab, special?.dy ?? 0));
  }
  late final bool needsIcons;
  late final ({StashTab tab, int dy})? special;

  final StashViewport viewport;
  final QuadLayout? layout;
  StashTab get tab => layout?.tab ?? special?.tab ?? StashTab.currency;
  final int _width;
  final TransferableTypedData _pixels;

  ReportCrop? reportCrop;
  // Includes ignored bases and unknown icons, one decision per scanned position.
  int? inventoryPositions;
  Future<StashScan> read({
    QuadIndex? index,
    Map<String, Uint8List>? icons,
  }) async {
    final result = await Isolate.run(() {
      final frame = StashFrame(
        _pixels.materialize().asUint8List(),
        _width,
        viewport.height,
      );
      if (layout?.hoveredOffer(frame) == true) throw StashError.tooltip;
      final decisions = <Map<String, Object>>[];
      final result = tab.grid
          ? index!.read(frame, layout: layout, decisions: decisions)
          : frame.read(
              icons!,
              tab: tab,
              dy: special?.dy ?? 0,
              decisions: decisions,
            );
      if (result == null && layout == null && special == null) {
        throw StashError.tab;
      }
      final crop = tab == StashTab.inventory
          ? null
          : gridCrop(
              frame,
              viewport.width,
              tab,
              layout,
              special?.dy ?? 0,
            );
      crop?.decisions.addAll(decisions);
      return (read: result, crop: crop, positions: decisions.length);
    });
    reportCrop = result.crop;
    final read = result.read;
    if (read == null) throw StashError.tab;
    if (tab == StashTab.inventory) inventoryPositions = result.positions;
    return (tab: tab, read: read);
  }
}

// Manual and automatic scans can need the same index during its first load.
class StashScanner {
  ReportCrop? _lastCrop;
  ReportCrop? takeReportCrop() {
    final crop = _lastCrop;
    _lastCrop = null;
    return crop;
  }

  StashViewport? viewport;
  QuadLayout? layout;
  int folderOffset = 0;
  Future<QuadIndex>? _quad;
  Future<QuadIndex> prepareQuad(TradeAssets assets) async {
    try {
      return await (_quad ??= _buildIndex(assets));
    } catch (error, stack) {
      _quad = null;
      diagnostics.error('stash-index', error, stack);
      throw StashError.artwork;
    }
  }

  Future<QuadIndex> _buildIndex(TradeAssets assets) async {
    final index = QuadIndex();
    final items = assets.all.where((a) => a.group != 'Waystones').toList();
    final bases = items
        .where((a) => a.group == 'Base')
        .map((a) => a.asset)
        .toSet();
    for (var i = 0; i < items.length; i += 12) {
      await Future.wait(
        items.skip(i).take(12).map((item) async {
          final bytes = await artworkBundle.load(item.asset);
          final base = item.group == 'Base', unique = item.uniqueBase != null;
          final fragment = item.ninjaGroup == 'Fragments';
          var w = 1, h = 1;
          // PoE2DB WebP canvases have a small border around each 104px cell.
          if ((base || unique || fragment) &&
              bytes.lengthInBytes >= 30 &&
              bytes.getUint32(12) == 0x56503858) {
            int dimension(int offset) =>
                1 +
                bytes.getUint16(offset, Endian.little) +
                65536 * bytes.getUint8(offset + 2);
            final unit = const {80, 156, 236, 312}.contains(dimension(24))
                ? 78
                : 104;
            w = (dimension(24) / unit).round().clamp(1, 4);
            h = (dimension(27) / unit).round().clamp(1, 4);
          }
          final rgba = await _rgba(bytes);
          // The game centres the square focus illustration in a 2×3 slot.
          final focus = item.id.startsWith('unique:Foci:') && w == 2 && h == 2;
          index.add(
            item.id,
            rgba,
            w,
            focus ? 3 : h,
            centerSquare: focus,
            base: base,
            tablet: base && item.en.endsWith(' tablet'),
            unique: unique,
            markedOnly: unique && bases.contains(item.asset),
            fragment: fragment,
            keyEmblem: item.en.contains('Reliquary Key'),
            single:
                item.group == 'LineageSupportGems' || item.group == 'UncutGems',
          );
        }),
      );
    }
    // The trade CDN shows the gold Titan Mitts variant. Only use this
    // ordinary base icon when the offer itself carries unique markers.
    const mammoth = 'unique:Gloves:caged mammoth:titan mitts';
    if (assets.byId(mammoth) != null) {
      final bytes = await artworkBundle.load('assets/artwork/GlovesStr07.png');
      index.add(
        mammoth,
        await _rgba(bytes),
        2,
        2,
        unique: true,
        markedOnly: true,
      );
    }
    // The catalog uses the plain crest shield. The in-game unique also
    // has a flaming variant, sampled from a confirmed 2×3 vendor offer.
    const phoenix =
        'unique:Crest_Shields:rise of the phoenix:omen crest shield';
    if (assets.byId(phoenix) != null) {
      final bytes = await artworkBundle.load('assets/artwork/phoenix-2x3.rgb');
      index.addOfferSignature(phoenix, Uint8List.sublistView(bytes), 2, 3);
    }
    return index;
  }

  Future<Map<String, Uint8List>>? _icons;
  Future<Map<String, Uint8List>> _load(TradeAssets assets) async {
    final files = <String, Future<Uint8List>>{};
    final result = <String, Uint8List>{};
    final items = assets.all.toList();
    for (var i = 0; i < items.length; i += 12) {
      await Future.wait(
        items.skip(i).take(12).map((item) async {
          result[item.id] = await files.putIfAbsent(
            item.asset,
            () => _decode(item.asset),
          );
        }),
      );
    }
    return result;
  }

  Future<Uint8List> _decode(String path) async =>
      iconSignature(await _rgba(await artworkBundle.load(path)));

  Future<Uint8List> _rgba(ByteData bytes) async {
    final codec = await ui.instantiateImageCodec(
      Uint8List.sublistView(bytes),
      targetWidth: 32,
      targetHeight: 32,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final rgba = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        return Uint8List.sublistView(rgba!);
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<Map<String, Uint8List>> _prepare(TradeAssets assets) async {
    try {
      return await (_icons ??= _load(assets));
    } catch (error, stack) {
      _icons = null;
      diagnostics.error('stash-icons', error, stack);
      throw StashError.artwork;
    }
  }

  // The settings window is hidden by the caller for this single capture.
  Future<StashCapture> capture() async {
    viewport = null;
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 90));
      final game = win.GetForegroundWindow();
      if (game.address == 0 || !isGameWindow(game)) continue;
      return _scanWindow(game.address);
    }
    throw StashError.game;
  }

  Future<StashScan> recognize(
    StashCapture capture,
    TradeAssets currency,
    TradeAssets all,
  ) async {
    _lastCrop = null;
    try {
      final scan = capture.tab.grid
          ? await capture.read(index: await prepareQuad(all))
          : await capture.read(
              icons: capture.needsIcons ? await _prepare(currency) : const {},
            );
      viewport = capture.viewport;
      layout = capture.layout;
      folderOffset = capture.special?.dy ?? 0;
      return scan;
    } finally {
      _lastCrop = capture.reportCrop;
    }
  }
}

Future<StashCapture> _scanWindow(int window) =>
    Isolate.run(() => _withFrame(window, StashCapture.new));

// Keep the full crop in the worker unless a visible offer grid changed.
T _withFrame<T>(
  int window,
  T Function(StashFrame, StashViewport) read, {
  bool inventory = false,
  bool fullWidth = false,
}) => using((arena) {
  final rect = arena<win.RECT>();
  if (!win.GetClientRect(
    win.HWND(Pointer.fromAddress(window)),
    rect,
  ).value) {
    throw StashError.frame;
  }
  final height = rect.ref.bottom;
  final width = fullWidth
      ? rect.ref.right
      : math.min(
          rect.ref.right,
          inventory
              ? (height * .625).ceil()
              : math.max(height * 82 ~/ 100, rect.ref.right ~/ 2),
        );
  if (height < 720 ||
      height > 4320 ||
      width < height * .62 ||
      width > height * 3) {
    throw StashError.frame;
  }
  final capture = DynamicLibrary.executable()
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint8>, Int32, Int32),
        int Function(int, Pointer<Uint8>, int, int)
      >(inventory ? 'ExileInventory' : 'ExileStash');
  final size = width * height * 4;
  final buffer = arena<Uint8>(size);
  if (capture(window, buffer, width, height) != 1) throw StashError.frame;
  final frame = StashFrame(
    buffer.asTypedList(size),
    width,
    height,
  );
  return read(frame, (
    window: window,
    width: rect.ref.right,
    height: height,
  ));
});

typedef OfferSignature = ({
  StashViewport viewport,
  StashTab tab,
  Uint8List samples,
});
// Run in a worker. Only the result of the map-specific crop leaves the
// capture callback. The native reader also checks focus on either side.
T? readGameMap<T>(T? Function(StashFrame, StashViewport) inspect) {
  final game = win.GetForegroundWindow();
  if (game.address == 0 || !isGameWindow(game)) return null;
  final result = _withFrame(game.address, inspect, fullWidth: true);
  return win.GetForegroundWindow().address == game.address ? result : null;
}

typedef OfferProbe = ({OfferSignature signature, StashCapture? capture});

OfferProbe? probeOffers(
  StashFrame frame,
  StashViewport viewport,
  Set<StashTab> enabled,
  OfferSignature? previous, {
  OfferMarks? marks,
}) {
  marks?.removeFrom(frame, viewport.window);
  final title = enabled.contains(StashTab.inventory)
      ? QuadLayout.inventoryTitle(frame)
      : QuadLayout.offerTitle(frame, viewport.width);
  if (title == null || !enabled.contains(title.tab)) return null;
  if (title.hoveredOffer(frame)) {
    return previous != null &&
            previous.viewport == viewport &&
            previous.tab == title.tab
        ? (signature: previous, capture: null)
        : null;
  }
  final layout = QuadLayout.detect(frame, offer: title);
  if (layout == null) return null;
  final scale = QuadLayout.scale(viewport.height);
  final left = 18 + layout.dx, top = 135 + layout.dy;
  int pixel(int x, int y) =>
      4 *
      (((top + y) * scale).floor() * frame.width +
          ((left + x) * scale).floor());
  final p = frame.bgra;
  // Sample only the grid, not the tribute counter, animated scenery or
  // overlay. Require changes within one slot so scattered noise across
  // the panel doesn't restart recognition while prices are pending.
  final samples = Uint8List(layout.tab.capacity * 14 * 14 * 3);
  final old = previous?.viewport == viewport && previous?.tab == layout.tab
      ? previous?.samples
      : null;
  final differences = Uint8List(layout.tab.capacity);
  var changed = false, n = 0;
  for (var y = 2; y < layout.tab.rows * 56; y += 4) {
    for (var x = 2; x < 672; x += 4) {
      final k = pixel(x, y);
      var different = false;
      for (var c = 0; c < 3; c++) {
        final v = samples[n] = p[k + c];
        if (old != null && (old[n] - v).abs() > 20) different = true;
        n++;
      }
      if (different && ++differences[y ~/ 56 * layout.cells + x ~/ 56] >= 3) {
        changed = true;
      }
    }
  }
  if (old != null && !changed) return (signature: previous!, capture: null);
  return (
    signature: (viewport: viewport, tab: layout.tab, samples: samples),
    capture: StashCapture(frame, viewport, detected: layout),
  );
}

Future<OfferProbe?> scanOffers(
  Set<StashTab> enabled,
  OfferSignature? previous, {
  OfferMarks? marks,
}) async {
  final game = win.GetForegroundWindow();
  if (game.address == 0 || !isGameWindow(game)) return null;
  final window = game.address;
  final result = await Isolate.run(
    () => _withFrame(
      window,
      (frame, viewport) =>
          probeOffers(frame, viewport, enabled, previous, marks: marks),
      inventory: enabled.contains(StashTab.inventory),
    ),
  );
  return win.GetForegroundWindow().address == window ? result : null;
}
