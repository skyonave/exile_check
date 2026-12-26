import 'dart:async';
import 'package:flutter/material.dart';
import '../services/release_updates.dart';
import '../services/update_controller.dart';
import 'desktop.dart';
import 'ui.dart';

class UpdateButton extends StatefulWidget {
  const UpdateButton(this.updates, {super.key});
  final UpdateController updates;

  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  Timer? _feedback;

  Future<void> _press() async {
    final updates = widget.updates;
    _feedback?.cancel();
    await updates.check(install: updates.available != null);
    if (!mounted || updates.failed || updates.available != null) return;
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
      final ready = updates.available != null;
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
}
