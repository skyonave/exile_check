import 'dart:io';
import 'package:exile_check/services/artwork_bundle.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _MissingBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('Unavailable');
}

void main() {
  test(
    'reopens bundled artwork after the engine loses its asset directory',
    () async {
      final dir = Directory.systemTemp.createTempSync('stash_icons');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bundle = ArtworkBundle(_MissingBundle(), dir);
      const key = 'assets/artwork/test.webp';
      final icon = File('${dir.path}/$key')..createSync(recursive: true);
      icon.writeAsBytesSync([11, 12, 13]);
      expect((await bundle.load(key)).getUint8(0), 11);
      final buffer = await bundle.loadBuffer(key);
      expect(buffer.length, 3);
      buffer.dispose();
      await expectLater(
        bundle.load('assets/artwork/../artwork/test.webp'),
        throwsA(isA<FlutterError>()),
      );
      icon.deleteSync();
      await expectLater(bundle.load(key), throwsA(isA<FlutterError>()));
    },
  );
}
