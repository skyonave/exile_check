import 'dart:ffi';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;
import '../services/chat_bindings.dart';
import '../services/diagnostics.dart';
import 'rewards.dart';

typedef Scan = ({int window, String data});
typedef ScanPage = ({
  int window,
  int hash,
  int edge,
  int height,
  int skippedGems,
  List<RewardLine> lines,
});

class MissingOcr implements Exception {}

class MissingFrame implements Exception {
  const MissingFrame([this.reason = 'black']);
  final String reason;
}

int _lastMethod = 0;

Future<Scan?> scanGame(int previous) async {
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
  return (window: window, data: result.text);
}

({int code, int method, String text}) _scan(int window, int previous) {
  final scan = DynamicLibrary.executable()
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Uint16>, Int32, Pointer<Int32>),
        int Function(int, int, Pointer<Uint16>, int, Pointer<Int32>)
      >('ExileScan');
  return using((arena) {
    const length = 16384;
    final buffer = arena<Uint16>(length);
    final method = arena<Int32>();
    final count = scan(window, previous, buffer, length, method);
    if (count >= length) throw StateError('OCR failed');
    return (
      code: count,
      method: method.value,
      text: count > 0 ? String.fromCharCodes(buffer.asTypedList(count)) : '',
    );
  });
}

ScanPage parsePage(Scan scan, RewardReader reader) {
  final lines = scan.data.split('\n');
  final meta = lines.first.split(' ').map(int.parse).toList();
  final rewards = <RewardLine>[];
  var skippedGems = 0;
  for (final line in lines.skip(1)) {
    final parts = line.split('\t');
    final items = reader.read(parts.skip(1));
    if (items.isNotEmpty) {
      rewards.add((y: int.parse(parts.first), rewards: items));
    } else if (parts.skip(1).any(RewardReader.gemLabel)) {
      skippedGems++;
    }
  }
  return (
    window: scan.window,
    hash: meta[0],
    edge: meta[1],
    height: meta[2],
    skippedGems: skippedGems,
    lines: rewards,
  );
}
