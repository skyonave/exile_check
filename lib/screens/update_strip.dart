import 'package:flutter/material.dart';
import '../services/update_controller.dart';
import 'ui.dart';

class UpdateStrip extends StatelessWidget {
  const UpdateStrip(this.updates, {super.key});
  final UpdateController updates;
  static const height = 46.0;
  static const gap = 10.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final release = updates.available;
      if (release == null) return const SizedBox.shrink();
      const gold = Color(0xffe7c487);
      final accent = updates.failed ? const Color(0xffffb29f) : gold;
      return Material(
        color: const Color(0xff20242c),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: const BorderSide(color: Color(0xff515966)),
        ),
        child: SizedBox(
          height: height,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(
                      updates.failed
                          ? Icons.error_outline
                          : Icons.system_update_alt_rounded,
                      color: accent,
                      size: 19,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        updates.busy
                            ? updates.status(context.en)
                            : updates.failed
                            ? context.tr('Не удалось обновить', 'Update failed')
                            : context.tr(
                                'Доступно обновление',
                                'Update available',
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: updates.failed
                              ? accent
                              : const Color(0xffe5e9f1),
                          fontWeight: FontWeight.w500,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    Text(
                      'v${release.version}',
                      style: const TextStyle(
                        color: gold,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 14),
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: gold,
                        foregroundColor: const Color(0xff211c14),
                        disabledBackgroundColor: const Color(0xff353941),
                        disabledForegroundColor: const Color(0xffb6becb),
                        minimumSize: const Size(102, 29),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: 'Segoe UI',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: updates.busy
                          ? null
                          : () => updates.check(install: true),
                      child: Text(
                        updates.failed
                            ? context.tr('Повторить', 'Retry')
                            : context.tr('Обновить', 'Update'),
                      ),
                    ),
                  ],
                ),
              ),
              if (updates.installing)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: gold,
                    backgroundColor: const Color(0xff343942),
                    value: updates.checking || updates.percent == 100
                        ? null
                        : updates.percent / 100,
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
