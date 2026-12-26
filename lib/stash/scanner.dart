import 'dart:ffi';
import 'dart:math' as math;
import 'dart:isolate';
import 'dart:typed_data' show Endian, Uint8List;
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart' as win;

import '../catalog/trade_assets.dart';
import '../services/chat_bindings.dart';
import 'reader.dart';
import 'quad.dart';

enum StashError { game, frame, tab }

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
  }
  late final ({StashTab tab, int dy})? special;

  final StashViewport viewport;
  final QuadLayout? layout;
  StashTab get tab => layout?.tab ?? special?.tab ?? StashTab.currency;
  final int _width;
  final TransferableTypedData _pixels;

  Future<StashScan> read({QuadIndex? index, Map<String, Uint8List>? icons}) =>
      Isolate.run(() {
        final frame = StashFrame(
          _pixels.materialize().asUint8List(),
          _width,
          viewport.height,
        );
        final result = tab.grid
            ? index!.read(frame, layout: layout)
            : frame.read(icons!, tab: tab, dy: special?.dy ?? 0);
        if (result == null) throw StashError.tab;
        return (tab: tab, read: result);
      });
}

// Manual and automatic scans can need the same index during its first load.
class StashScanner {
  StashViewport? viewport;
  QuadLayout? layout;
  int folderOffset = 0;
  Future<QuadIndex>? _quad;
  Future<QuadIndex> prepareQuad(TradeAssets assets) async {
    try {
      return await (_quad ??= _buildIndex(assets));
    } catch (_) {
      _quad = null;
      rethrow;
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
          final bytes = await rootBundle.load(item.asset);
          final base = item.group == 'Base', unique = item.uniqueBase != null;
          var w = 1, h = 1;
          // PoE2DB WebP canvases have a small border around each 104px cell.
          if ((base || unique) &&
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
          index.add(
            item.id,
            await _rgba(bytes),
            w,
            h,
            base: base,
            unique: unique,
            markedOnly: unique && bases.contains(item.asset),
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
      final bytes = await rootBundle.load('assets/artwork/GlovesStr07.png');
      index.add(
        mammoth,
        await _rgba(bytes),
        2,
        2,
        unique: true,
        markedOnly: true,
      );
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
      iconSignature(await _rgba(await rootBundle.load(path)));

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
    } catch (_) {
      _icons = null;
      rethrow;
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
    final scan = capture.tab.grid
        ? await capture.read(index: await prepareQuad(all))
        : await capture.read(icons: await _prepare(currency));
    viewport = capture.viewport;
    layout = capture.layout;
    folderOffset = capture.special?.dy ?? 0;
    return scan;
  }
}

Future<StashCapture> _scanWindow(int window) =>
    Isolate.run(() => _withFrame(window, StashCapture.new));

// Keep the full crop in the worker unless a visible offer grid changed.
T _withFrame<T>(int window, T Function(StashFrame, StashViewport) read) =>
    using((arena) {
      final rect = arena<win.RECT>();
      if (!win.GetClientRect(
        win.HWND(Pointer.fromAddress(window)),
        rect,
      ).value) {
        throw StashError.frame;
      }
      final height = rect.ref.bottom;
      final width = math.min(
        rect.ref.right,
        math.max(height * 82 ~/ 100, rect.ref.right ~/ 2),
      );
      if (height < 720 || height > 4320 || width < height * .62) {
        throw StashError.frame;
      }
      final capture = DynamicLibrary.executable()
          .lookupFunction<
            Int32 Function(IntPtr, Pointer<Uint8>, Int32, Int32),
            int Function(int, Pointer<Uint8>, int, int)
          >('ExileStash');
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
typedef OfferProbe = ({OfferSignature signature, StashCapture? capture});

OfferProbe? probeOffers(
  StashFrame frame,
  StashViewport viewport,
  Set<StashTab> enabled,
  OfferSignature? previous,
) {
  final layout = QuadLayout.detect(frame, viewportWidth: viewport.width);
  if (layout == null || !layout.tab.offers || !enabled.contains(layout.tab)) {
    return null;
  }
  final scale = QuadLayout.scale(viewport.height);
  final left = 18 + layout.dx, top = 135 + layout.dy;
  int pixel(int x, int y) =>
      4 *
      (((top + y) * scale).floor() * frame.width +
          ((left + x) * scale).floor());
  // Both panels have a gold title plate. A grid alone can also belong to
  // an unrelated menu. Ignore the text itself and check the sides.
  final p = frame.bgra;
  var gold = 0;
  final titleY = layout.tab == StashTab.vendor ? -73 : -121;
  for (final dx in [-65, -56, 56, 65]) {
    for (final dy in [-6, 0, 6]) {
      final i = pixel(336 + dx, titleY + dy);
      if (p[i + 2] > 150 && p[i + 1] > 115 && p[i + 2] > p[i] + 35) gold++;
    }
  }
  if (gold < 5) return null;
  // Sample only the grid, not the tribute counter, animated scenery or
  // overlay. Tolerate a few noisy pixels but catch a single changed stack.
  final samples = Uint8List(layout.tab.capacity * 14 * 14 * 3);
  final old = previous?.viewport == viewport && previous?.tab == layout.tab
      ? previous?.samples
      : null;
  var changed = 0, n = 0;
  for (var y = 2; y < layout.tab.rows * 56; y += 4) {
    for (var x = 2; x < 672; x += 4) {
      final k = pixel(x, y);
      for (var c = 0; c < 3; c++) {
        final v = samples[n] = p[k + c];
        if (old != null && (old[n] - v).abs() > 20) changed++;
        n++;
      }
    }
  }
  if (old != null && changed < 6) return (signature: previous!, capture: null);
  return (
    signature: (viewport: viewport, tab: layout.tab, samples: samples),
    capture: StashCapture(frame, viewport, detected: layout),
  );
}

Future<OfferProbe?> scanOffers(
  Set<StashTab> enabled,
  OfferSignature? previous,
) async {
  final game = win.GetForegroundWindow();
  if (game.address == 0 || !isGameWindow(game)) return null;
  final window = game.address;
  final result = await Isolate.run(
    () => _withFrame(
      window,
      (frame, viewport) => probeOffers(frame, viewport, enabled, previous),
    ),
  );
  return win.GetForegroundWindow().address == window ? result : null;
}
