import 'package:flutter/material.dart';
import '../catalog/trade_assets.dart';
import '../market/ninja.dart';

class ExileUi extends InheritedWidget {
  const ExileUi({
    super.key,
    required this.en,
    required this.assets,
    required this.switchLanguage,
    required super.child,
  });
  final bool en;
  final TradeAssets assets;
  final VoidCallback switchLanguage;
  @override
  bool updateShouldNotify(ExileUi oldWidget) =>
      en != oldWidget.en || assets != oldWidget.assets;
}

extension UiText on BuildContext {
  ExileUi? get ui => dependOnInheritedWidgetOfExactType<ExileUi>();
  bool get en => ui?.en ?? false;
  String tr(String ru, String english) => en ? english : ru;
  String price(num value) =>
      fmt(value.abs() >= .1 ? (value * 100).round() / 100 : value);
  String fmt(num value) =>
      en ? amount(value).replaceAll(',', '.') : amount(value);
}

class Money extends StatelessWidget {
  const Money(this.id, this.label, {super.key, this.size = 23, this.style});
  final String id, label;
  final double size;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final icon = context.ui?.assets.byId(id);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Tooltip(
            message: context.tr(icon.ru, icon.en),
            child: Image.asset(
              icon.asset,
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(unit(id), style: style),
            ),
          ),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            icon == null ? '$label ${unit(id)}' : label,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
