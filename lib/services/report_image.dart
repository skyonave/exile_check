import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'bug_report.dart';
import 'diagnostics.dart';

/// Only a recognized grid or book reward column from the scan frame.
class ReportCrop {
  ReportCrop(this.pixels, this.width, this.height, this.geometry);
  final Uint8List pixels;
  final int width, height;
  final Map<String, int> geometry;
  final decisions = <Map<String, Object>>[];

  Future<ui.Image> image() async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    try {
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        pixelFormat: ui.PixelFormat.bgra8888,
      );
      try {
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }
}

Future<String?> encodeReportImage(ui.Image image) async {
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    if (data.lengthInBytes <= 5 * 1024 * 1024) {
      return base64Encode(Uint8List.sublistView(data));
    }
    // Only downsample unusually large grids that would exceed the server cap.
    final width = (image.width * .7).round(),
        height = (image.height * .7).round();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      return await encodeReportImage(await picture.toImage(width, height));
    } finally {
      picture.dispose();
    }
  } finally {
    image.dispose();
  }
}

Future<BugReport> prepareReport(
  BugReport report,
  Future<ui.Image> Function()? capture,
  String source, {
  Diagnostics? journal,
}) async {
  String? screenshot;
  if (capture != null) {
    try {
      screenshot = await encodeReportImage(await capture());
    } catch (error, stack) {
      (journal ?? diagnostics).error('report-image', error, stack);
    }
  }
  return report.withEvidence(
    diagnostics: await (journal ?? diagnostics).reportLog(),
    screenshot: screenshot,
    source: screenshot == null
        ? (source == 'excluded' ? 'excluded' : 'unavailable')
        : source,
  );
}
