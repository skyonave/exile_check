import 'dart:math' as math;
import 'dart:typed_data';
import '../services/report_image.dart';
import 'quad.dart';
import 'reader.dart';

ReportCrop? gridCrop(
  StashFrame frame,
  int viewportWidth,
  StashTab tab,
  QuadLayout? layout,
  int dy,
) {
  if (!frame.valid) return null;
  final scale = layout == null ? frame.scale : QuadLayout.scale(frame.height);
  int left, top, right, bottom;
  if (layout != null) {
    left = 18 + layout.dx;
    top = 135 + layout.dy;
    right = left + 672;
    bottom = top + tab.rows * (672 ~/ tab.cells);
  } else {
    if (tab.sockets.isEmpty) return null;
    left = top = 10000;
    right = bottom = 0;
    for (final (i, (x, y, _)) in tab.sockets.indexed) {
      final (w, h) = tab.dimensions(i);
      left = math.min(left, x - w ~/ 2);
      top = math.min(top, y + dy - h ~/ 2);
      right = math.max(right, x + w ~/ 2);
      bottom = math.max(bottom, y + dy + h ~/ 2);
    }
  }
  final x = (left * scale).floor(), y = (top * scale).floor();
  final width = (right * scale).ceil() - x,
      height = (bottom * scale).ceil() - y;
  if (x < 0 || y < 0 || x + width > frame.width || y + height > frame.height) {
    return null;
  }
  final pixels = Uint8List(width * height * 4);
  for (var row = 0; row < height; row++) {
    final offset = row * width * 4;
    pixels.setRange(
      offset,
      offset + width * 4,
      frame.bgra,
      ((row + y) * frame.width + x) * 4,
    );
  }
  // Windows GDI may leave the fourth channel zero.
  for (var a = 3; a < pixels.length; a += 4) {
    pixels[a] = 255;
  }
  return ReportCrop(pixels, width, height, {
    'viewportWidth': viewportWidth,
    'viewportHeight': frame.height,
    'left': x,
    'top': y,
    'width': width,
    'height': height,
    'dx': layout?.dx ?? 0,
    'dy': layout?.dy ?? dy,
    if (tab.grid) ...{'columns': tab.cells, 'rows': tab.rows},
  });
}

Map<String, dynamic> recognitionData(StashRead read, ReportCrop? crop) => {
  'grid': ?crop?.geometry,
  'decisions': ?crop?.decisions,
  'counts': read.counts,
  'positions': [
    for (final entry in read.positions.entries)
      for (final area in entry.value)
        {
          'id': entry.key,
          'slot': area.slot,
          'width': area.width,
          'height': area.height,
          'count': ?read.stackSizes[area.slot],
        },
  ],
  'pending': [
    for (final p in read.pending)
      {
        'slot': p.slot,
        'width': p.width,
        'height': p.height,
        'count': p.count,
        'candidates': p.candidates,
      },
  ],
};
