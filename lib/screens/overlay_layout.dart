import 'dart:math' as math;
import 'dart:ui';

/// The editor stays centred. Only the right edge changes when Trade opens.
class OverlayLayout {
  const OverlayLayout._(this.editor, this.tradeWidth, this.noticeHeight);
  final Rect editor;
  final double tradeWidth, noticeHeight;
  static const gap = 16.0;

  factory OverlayLayout.fit(
    Rect work, {
    required bool equipment,
    required int lines,
    double noticeHeight = 0,
  }) {
    final wide = equipment && work.width >= 1024;
    final maxWidth = math.max(0.0, work.width - 24);
    final width = wide
        ? (work.width - 810).clamp(500.0, 636.0)
        : math.min(maxWidth, equipment ? 620.0 : 550.0);
    final preferred = equipment
        ? (250.0 + lines * 39 + (wide ? 0 : 175)).clamp(652.0, 1010.0)
        : 318.0;
    final height = math.min(
      math.max(0.0, work.height - 30 - noticeHeight),
      preferred,
    );
    final editor = Rect.fromCenter(
      center: Offset(
        work.center.dx,
        math.max(work.center.dy, work.top + 15 + noticeHeight + height / 2),
      ),
      width: width,
      height: height,
    );
    final room = work.right - editor.right - gap - 10;
    return OverlayLayout._(
      editor,
      wide ? math.min(516.0, room) : 0,
      noticeHeight,
    );
  }

  Rect bounds(bool open) => Rect.fromLTWH(
    editor.left,
    editor.top - noticeHeight,
    editor.width + (tradeWidth == 0 ? 0 : gap + tradeWidth / (open ? 1 : 3)),
    editor.height + noticeHeight,
  );
}
