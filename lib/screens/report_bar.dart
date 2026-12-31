import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/bug_report.dart';
import 'desktop.dart';
import 'ui.dart';

class ReportBar extends StatefulWidget {
  const ReportBar({
    super.key,
    required this.report,
    required this.details,
    this.caption,
    this.send = sendBugReport,
  });

  final BugReport Function() report;
  final String details;
  final String? caption;
  final Future<ReportReceipt> Function(BugReport, bool) send;

  @override
  State<ReportBar> createState() => _ReportBarState();
}

class _ReportBarState extends State<ReportBar> {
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
      _receipt = await widget.send(widget.report(), context.en);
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
    final notice = t(
      'Нажатие отправит разработчику версию, язык и ${widget.details}. '
          'Без скриншотов, буфера обмена и логов. Хранение 30 дней.',
      'Click to send the developer your app version, language and ${widget.details}. '
          'No screenshots, clipboard or logs. Stored for 30 days.',
    );
    return Container(
      height: 32,
      color: const Color(0xff1d2027),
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
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  _failed
                      ? t('Нет подтверждения', 'Delivery unconfirmed')
                      : retry != null
                      ? '${t("Повтор после", "Retry after")} ${TimeOfDay.fromDateTime(retry).format(context)}'
                      : widget.caption ??
                            t('Диагностика · 30 дней', 'Diagnostics · 30 days'),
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
            DeskButton(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _sending ? Icons.hourglass_top : Icons.bug_report_outlined,
                    size: 17,
                    color: muted,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _sending
                        ? t('Отправка…', 'Sending…')
                        : _failed
                        ? t('Повторить отправку', 'Retry report')
                        : t('Отправить отчёт', 'Send bug report'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
              _sending || retry != null ? null : _submit,
              tip: notice,
            ),
          ],
        ],
      ),
    );
  }
}
