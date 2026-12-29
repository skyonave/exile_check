import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final artworkBundle = ArtworkBundle(
  rootBundle,
  Directory(
    '${File(Platform.resolvedExecutable).parent.path}/data/flutter_assets',
  ),
);

// A Windows rebuild can replace the directory held by the running engine.
// Reopen bundled artwork by path only if the engine loses access.
class ArtworkBundle extends CachingAssetBundle {
  ArtworkBundle(this.primary, this.directory);

  final AssetBundle primary;
  final Directory directory;
  static final _art = RegExp(
    r'^assets/artwork/[a-zA-Z0-9_-]+\.(webp|png|rgb|json)$',
  );

  Future<Uint8List?> _recover(String key) async {
    if (key != 'AssetManifest.bin' && !_art.hasMatch(key)) return null;
    try {
      return await File('${directory.path}/$key').readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<ByteData> load(String key) async {
    try {
      return await primary.load(key);
    } on FlutterError {
      final bytes = await _recover(key);
      if (bytes == null) rethrow;
      return ByteData.sublistView(bytes);
    }
  }

  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) async {
    try {
      return await primary.loadBuffer(key);
    } on FlutterError {
      final bytes = await _recover(key);
      if (bytes == null) rethrow;
      return ui.ImmutableBuffer.fromUint8List(bytes);
    }
  }
}
