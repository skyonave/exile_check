import 'dart:async';
import 'package:flutter/material.dart';
import '../services/release_updates.dart';
import '../services/update_controller.dart';
import 'desktop.dart';
import 'ui.dart';

class UpdateButton extends StatefulWidget {
  const UpdateButton(this.updates, {super.key}) : _banner = false;
  const UpdateButton.banner(this.updates, {super.key}) : _banner = true;
  final UpdateController updates;
  final bool _banner;

  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  Timer? _feedback;

  Future<void> _press() async {
    final updates = widget.updates;
    _feedback?.cancel();
    await updates.check(install: updates.available != null);
    if (!mounted ||
        widget._banner ||
        updates.failed ||
        updates.available != null) {
      return;
    }
    setState(() {
      _feedback = Timer(const Duration(seconds: 3), () {
        setState(() => _feedback = null);
      });
    });
  }

  @override
  void dispose() {
    _feedback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.updates,
    builder: (context, _) {
      final updates = widget.updates;
      final release = updates.available;
      if (widget._banner && release == null) return const SizedBox.shrink();
      final ready = release != null;
      final label = switch (updates) {
        UpdateController(checking: true) => context.tr(
          'Проверка…',
          'Checking…',
        ),
        UpdateController(installing: true) => switch (updates.stage) {
          UpdateStage.download => '↓ ${updates.percent}%',
          UpdateStage.verify => context.tr('Проверка…', 'Verifying…'),
          UpdateStage.extract => context.tr('Распаковка…', 'Extracting…'),
          UpdateStage.prepare => context.tr('Сохранение…', 'Saving…'),
          UpdateStage.restart => context.tr('Перезапуск…', 'Restarting…'),
        },
        UpdateController(failed: true) => context.tr('Повторить', 'Retry'),
        _ when ready => context.tr('Обновить', 'Update'),
        _ when _feedback?.isActive == true => context.tr(
          'Актуально',
          'Up to date',
        ),
        _ => context.tr('Проверить', 'Check'),
      };
      if (widget._banner && release != null) {
        return _banner(context, release.version, label);
      }
      return DeskButton(
        SizedBox(
          width: 88,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                color: updates.failed
                    ? const Color(0xffefa98d)
                    : ready
                    ? const Color(0xffe7c487)
                    : const Color(0xffaeb7c5),
                fontWeight: ready ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ),
        updates.busy ? null : _press,
        tip: updates.status(context.en),
      );
    },
  );

  Widget _banner(BuildContext context, String version, String label) {
    final updates = widget.updates;
    const gold = Color(0xffffd58a);
    final title = updates.installing
        ? context.tr('Обновление до v$version', 'Updating to v$version')
        : context.tr(
            'Доступно обновление v$version',
            'Update available · v$version',
          );
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: Color(0xff3d301d),
        border: Border(left: BorderSide(color: gold, width: 3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.system_update_alt, size: 19, color: gold),
          const SizedBox(width: 9),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: gold,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: updates.busy
                ? updates.status(context.en)
                : context.tr(
                    'Обновить и перезапустить Exile Check',
                    'Update and restart Exile Check',
                  ),
            child: FilledButton(
              onPressed: updates.busy ? null : _press,
              style: FilledButton.styleFrom(
                backgroundColor: gold,
                foregroundColor: const Color(0xff241a0b),
                disabledForegroundColor: gold,
                minimumSize: const Size(102, 28),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(label),
            ),
          ),
        ],
      ),
    );
  }
}
