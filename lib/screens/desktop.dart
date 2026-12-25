import 'package:flutter/material.dart';

const _ink = Color(0xffaeb7c5);
const _accent = Color(0xffe6c386);

class DeskButton extends StatelessWidget {
  const DeskButton(this.child, this.action, {super.key, this.tip});
  final Widget child;
  final VoidCallback? action;
  final String? tip;
  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.transparent,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        hoverColor: const Color(0xff303641),
        onTap: action,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: SizedBox(
            height: 34,
            child: Align(
              widthFactor: 1,
              child: DefaultTextStyle(
                style: TextStyle(
                  fontFamily: 'Segoe UI',
                  fontSize: 14,
                  color: action == null ? const Color(0xff69717d) : _ink,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
    return tip == null ? button : Tooltip(message: tip!, child: button);
  }
}

class DeskMenu<T> extends StatelessWidget {
  const DeskMenu(
    this.value,
    this.labels,
    this.choose, {
    super.key,
    this.tip,
    this.icon,
    this.placeholder,
  });
  final Widget Function(T)? icon;
  final String? placeholder;
  final T value;
  final Map<T, String> labels;
  final ValueChanged<T> choose;
  final String? tip;
  @override
  Widget build(BuildContext context) => DeskButton(
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[icon!(value), const SizedBox(width: 5)],
        Flexible(child: Text(labels[value] ?? placeholder ?? '')),
        const Icon(Icons.arrow_drop_down, color: _ink, size: 18),
      ],
    ),
    () async {
      final box = context.findRenderObject()! as RenderBox;
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(
        Offset(0, box.size.height),
        ancestor: overlay,
      );
      final next = await showMenu<T>(
        context: context,
        position: RelativeRect.fromRect(
          origin & Size(box.size.width, 0),
          Offset.zero & overlay.size,
        ),
        color: const Color(0xff1a1e24),
        surfaceTintColor: Colors.transparent,
        menuPadding: EdgeInsets.zero,
        popUpAnimationStyle: AnimationStyle.noAnimation,
        shape: const RoundedRectangleBorder(
          side: BorderSide(color: Color(0xff404653)),
        ),
        constraints: const BoxConstraints(minWidth: 140, maxWidth: 305),
        items: [
          for (final entry in labels.entries)
            PopupMenuItem<T>(
              value: entry.key,
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    icon!(entry.key),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Text(
                      entry.value,
                      style: TextStyle(
                        fontSize: 14,
                        color: entry.key == value ? _accent : _ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
      if (context.mounted && next != null && next != value) choose(next);
    },
    tip: tip,
  );
}

class FilterToggle extends StatelessWidget {
  const FilterToggle({
    super.key,
    required this.label,
    required this.tip,
    required this.active,
    required this.color,
    required this.icon,
    required this.onTap,
    this.leading,
    this.trailing,
  });
  final Widget? leading, trailing;
  final String label, tip;
  final bool active;
  final Color color;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    toggled: active,
    button: true,
    child: Tooltip(
      message: tip,
      child: Material(
        color: active
            ? Color.alphaBlend(
                color.withValues(alpha: .14),
                const Color(0xff171b21),
              )
            : const Color(0xff1b2028),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(
            color: active
                ? color.withValues(alpha: .7)
                : const Color(0xff454d5a),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          hoverColor: color.withValues(alpha: .12),
          splashFactory: NoSplash.splashFactory,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: leading == null ? 10 : 2),
            child: SizedBox(
              height: 34,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null)
                    leading!
                  else ...[
                    Icon(icon, size: 18, color: active ? color : _ink),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? color : const Color(0xffc7cfdb),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
