import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../services/bug_report.dart';
import '../services/diagnostics.dart';
import '../services/report_image.dart';
import 'desktop.dart';
import 'ui.dart';

class _PanelLayer extends RenderRepaintBoundary {}

/// Never walk up to an arbitrary layer (it could include nearby listings).
class ReportSurface extends SingleChildRenderObjectWidget {
  const ReportSurface({super.key, required super.child});
  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _PanelLayer();
}

class ReportBar extends StatefulWidget {
  const ReportBar({
    super.key,
    required this.report,
    required this.details,
    this.urgent = false,
    this.surface,
    this.crop,
    this.rewards = false,
    this.panel = true,
    this.send = sendBugReport,
    this.journal,
  });

  final BugReport Function() report;
  final Diagnostics? journal;
  final String details;
  final bool urgent;
  final GlobalKey? surface;
  final ReportCrop? crop;
  final bool rewards;
  final bool panel;
  final Future<ReportReceipt> Function(BugReport, bool) send;

  @override
  State<ReportBar> createState() => _ReportBarState();
}

class _ReportBarState extends State<ReportBar> {
  bool _includeImage = true;
  _PanelLayer? get _layer => widget.surface == null
      ? context.findAncestorRenderObjectOfType<_PanelLayer>()
      : widget.surface?.currentContext?.findRenderObject() as _PanelLayer?;
  bool get _hasImage => widget.crop != null || widget.panel;

  Future<ui.Image> _capture() {
    if (widget.crop case final crop?) return crop.image();
    final panel = _layer!;
    return panel.toImage(pixelRatio: View.of(context).devicePixelRatio);
  }

  Future<void> _preview() async {
    final t = context.tr;
    ByteData? bytes;
    if (_hasImage) {
      final image = await _capture();
      try {
        bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
    }
    final png = bytes == null ? null : Uint8List.sublistView(bytes);
    final log = await (widget.journal ?? diagnostics).reportLog();
    if (!mounted) return;
    final include = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.all(8),
        title: Text(t('Вложения', 'Attachments')),
        content: SizedBox(
          width: 600,
          height: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (png != null)
                  InteractiveViewer(
                    maxScale: 8,
                    child: Image.memory(png, fit: BoxFit.contain),
                  ),
                if (log != null)
                  ExpansionTile(
                    title: const Text('diagnostics.log'),
                    children: [
                      SelectableText(
                        log,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'Consolas',
                        ),
                      ),
                    ],
                  )
                else
                  Text(t('Журнал пуст', 'No log available')),
              ],
            ),
          ),
        ),
        actions: [
          if (png != null)
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Без снимка', 'Exclude')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              png != null ? t('Приложить', 'Include') : t('Закрыть', 'Close'),
            ),
          ),
        ],
      ),
    );
    if (mounted && include != null) setState(() => _includeImage = include);
  }

  bool _sending = false, _failed = false, _copied = false;
  ReportReceipt? _receipt;
  Timer? _limit;
  DateTime? _retryAt;

  @override
  void dispose() {
    _limit?.cancel();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending || _receipt != null || _retryAt != null) return;
    setState(() {
      _sending = true;
      _failed = false;
    });
    try {
      final en = context.en;
      final report = widget.report();
      final send = widget.send;
      final capture = _includeImage && _hasImage;
      final ready = !widget.panel || _layer != null || widget.crop != null
          ? await prepareReport(
              report,
              capture ? _capture : null,
              !_includeImage
                  ? 'excluded'
                  : widget.crop != null
                  ? (widget.rewards ? 'rewards' : 'grid')
                  : 'panel',
              journal: widget.journal,
            )
          : report;
      _receipt = await send(ready, en);
    } on ReportLimit catch (e) {
      if (!mounted) return;
      _retryAt = DateTime.now().add(e.delay);
      _limit = Timer(e.delay, () => setState(() => _retryAt = null));
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final receipt = _receipt;
    final retry = _retryAt;
    const muted = Color(0xffaeb7c5);
    const success = Color(0xff88dac4);
    final urgent = widget.urgent;
    final shot = _includeImage && _hasImage;
    final included = shot
        ? widget.crop == null
              ? t('снимок панели', 'panel image')
              : widget.rewards
              ? t('снимок наград', 'rewards image')
              : t('снимок сетки', 'grid image')
        : t('без снимка', 'no image');
    final notice = t(
      'Отправить разработчику версию, язык, ${widget.details} и очищенный журнал. Вложение — $included. Хранение 30 дней.',
      'Send the developer your version, language, ${widget.details} and sanitized log. Attachment — $included. Stored for 30 days.',
    );
    return Container(
      height: 32,
      color: urgent ? const Color(0xff3b2b21) : const Color(0xff1d2027),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          if (receipt != null) ...[
            const Icon(Icons.check_rounded, color: success, size: 18),
            Expanded(
              child: DeskButton(
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _copied
                            ? t('Номер скопирован', 'ID copied')
                            : 'EC-${receipt.id}',
                        style: const TextStyle(color: success, fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.copy_rounded, size: 14, color: success),
                  ],
                ),
                () async {
                  await Clipboard.setData(
                    ClipboardData(text: 'EC-${receipt.id}'),
                  );
                  if (mounted && _receipt == receipt) {
                    setState(() => _copied = true);
                  }
                },
                tip:
                    'EC-${receipt.id}\n${t("Скопировать номер", "Copy report ID")}',
              ),
            ),
            Text(
              '${t("До", "Until")} ${receipt.expiresAt.toIso8601String().split("T").first}',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
            DeskButton(
              const Icon(Icons.clear, size: 16, color: muted),
              () => setState(() {
                _receipt = null;
                _copied = false;
              }),
              tip: t('Скрыть номер', 'Dismiss'),
            ),
          ] else ...[
            DeskButton(
              Icon(
                !_hasImage
                    ? Icons.description_outlined
                    : shot
                    ? Icons.image_outlined
                    : Icons.hide_image_outlined,
                size: 16,
                color: muted,
              ),
              _sending ? null : _preview,
              tip: t(
                'Посмотреть вложения',
                'Preview attachments',
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  _failed
                      ? t('Нет подтверждения', 'Delivery unconfirmed')
                      : retry != null
                      ? '${t("Повтор после", "Retry after")} ${TimeOfDay.fromDateTime(retry).format(context)}'
                      : shot
                      ? t('Снимок и журнал', 'Image + log')
                      : t('Журнал', 'Log'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _failed || retry != null
                        ? const Color(0xffffb598)
                        : muted,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
            Flexible(
              flex: 2,
              child: DeskButton(
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _sending
                            ? Icons.hourglass_top
                            : Icons.bug_report_outlined,
                        size: 17,
                        color: muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _sending
                            ? t('Отправка…', 'Sending…')
                            : _failed
                            ? t('Повторить отправку', 'Retry report')
                            : urgent
                            ? t(
                                'Отправить отчёт об ошибке',
                                'Report this issue',
                              )
                            : t('Отправить отчёт', 'Send bug report'),
                        style: TextStyle(
                          fontSize: 13,
                          color: urgent ? const Color(0xffffd78e) : null,
                        ),
                      ),
                    ],
                  ),
                ),
                _sending || retry != null ? null : _submit,
                tip: notice,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
