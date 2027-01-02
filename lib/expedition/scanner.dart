import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;
import '../services/chat_bindings.dart';
import '../services/diagnostics.dart';
import '../services/report_image.dart';
import 'rewards.dart';

typedef Scan = ({int window, String data});
typedef BookScan = ({Scan scan, ReportCrop? crop});
typedef ScanPage = ({
  int window,
  int hash,
  int edge,
  int height,
  int skippedGems,
  int verisiumPiles,
  List<RewardLine> lines,
});

class MissingOcr implements Exception {}

class MissingFrame implements Exception {
  const MissingFrame([this.reason = 'black']);
  final String reason;
}

int _lastMethod = 0;

Future<BookScan?> scanGame(int previous) async {
  final game = win.GetForegroundWindow();
  if (game.address == 0 || !isGameWindow(game)) return null;
  final window = game.address;
  final result = await Isolate.run(() => _scan(window, previous));
  if (win.GetForegroundWindow().address != window) return null;
  if (result.code < 0) {
    _lastMethod = 0;
    switch (result.code) {
      case -2:
        throw MissingOcr();
      case -3:
        throw const MissingFrame();
      case -4:
        throw const MissingFrame('bitmap');
      case -5:
        throw const MissingFrame('window+screen+dxgi');
      default:
        throw StateError('OCR failed');
    }
  }
  if (result.method != 0 && result.method != _lastMethod) {
    const methods = ['none', 'window', 'screen crop', 'DXGI crop'];
    diagnostics.event('expedition source=${methods[result.method]}');
    _lastMethod = result.method;
  }
  return (scan: (window: window, data: result.text), crop: result.crop);
}

({int code, int method, String text, ReportCrop? crop}) _scan(
  int window,
  int previous,
) {
  final scan = DynamicLibrary.executable()
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Uint32,
          Pointer<Uint16>,
          Int32,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
        ),
        int Function(
          int,
          int,
          Pointer<Uint16>,
          int,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
        )
      >('ExileScanBook');
  return using((arena) {
    const length = 16384;
    final buffer = arena<Uint16>(length);
    final method = arena<Int32>();
    final pixels = arena<Pointer<Uint8>>();
    final bounds = arena<Int32>(5);
    final count = scan(
      window,
      previous,
      buffer,
      length,
      method,
      pixels,
      bounds,
    );
    ReportCrop? crop;
    if (pixels.value != nullptr) {
      // package:ffi uses CoTaskMemFree on Windows.
      final ptr = arena.using(pixels.value, calloc.free);
      final w = bounds[2], h = bounds[3];
      crop = ReportCrop(Uint8List.fromList(ptr.asTypedList(w * h * 4)), w, h, {
        'left': bounds[0],
        'top': bounds[1],
        'width': w,
        'height': h,
        'viewportWidth': bounds[4],
      });
    }
    if (count >= length) throw StateError('OCR failed');
    return (
      code: count,
      method: method.value,
      crop: crop,
      text: count > 0 ? String.fromCharCodes(buffer.asTypedList(count)) : '',
    );
  });
}

ScanPage parsePage(Scan scan, RewardReader reader) {
  final lines = scan.data.split('\n');
  final meta = lines.first
      .replaceFirst('missing ', '')
      .split(' ')
      .map(int.parse)
      .toList();
  final rewards = <RewardLine>[];
  var skippedGems = 0;
  var verisiumPiles = 0;
  for (final line in lines.skip(1)) {
    final parts = line.split('\t');
    final items = reader.read(parts.skip(1));
    if (items.isNotEmpty) {
      rewards.add((y: int.parse(parts.first), rewards: items));
    } else if (parts.skip(1).any(RewardReader.gemLabel)) {
      skippedGems++;
    } else if (parts.skip(1).any(RewardReader.verisiumPile)) {
      verisiumPiles++;
    }
  }
  return (
    window: scan.window,
    hash: meta[0],
    edge: meta[1],
    height: meta[2],
    skippedGems: skippedGems,
    verisiumPiles: verisiumPiles,
    lines: rewards,
  );
}
