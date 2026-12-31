import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../stash/highlight.dart';
import '../stash/reader.dart';
import 'desktop.dart';
import 'ui.dart';

const _gold = Color(0xffe7c487);
const _muted = Color(0xffabb6c5);

/// A docked inspector. The stash and its rows stay visible during review.
class StashEditor extends StatefulWidget {
  const StashEditor({
    super.key,
    required this.choices,
    required this.search,
    required this.count,
    required this.slot,
    required this.location,
    required this.name,
    required this.icon,
    required this.tab,
    required this.onCancel,
    required this.onSave,
    this.onChoose,
  });
  final List<String> choices;
  final List<String> Function(String) search;
  final int? count;
  final Unresolved? slot;
  final String? location;
  final String Function(String) name;
  final Widget Function(String) icon;
  final StashTab tab;
  final VoidCallback onCancel;
  final void Function(String, int) onSave;
  final ValueChanged<String?>? onChoose;
  @override
  State<StashEditor> createState() => _StashEditorState();
}

class _StashEditorState extends State<StashEditor> {
  late String? _id = widget.choices.singleOrNull;
  List<String>? _results;
  late final _count = TextEditingController(
    text: widget.count?.toString() ?? '',
  );
  final _focus = FocusNode();
  final _scroll = ScrollController();
  int get _min => widget.slot == null ? 0 : 1;
  bool get _valid => _id != null && (int.tryParse(_count.text) ?? -1) >= _min;
  @override
  void initState() {
    super.initState();
    _count.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _count.text.length,
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    _count.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _step(int delta) {
    final n = ((int.tryParse(_count.text) ?? 0) + delta).clamp(_min, 9999999);
    setState(() => _count.text = n.toString());
  }

  void _apply() {
    if (_valid) widget.onSave(_id!, int.parse(_count.text));
  }

  void _choose(String id) {
    widget.onChoose?.call(id);
    setState(() => _id = id);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final slot = widget.slot;
    final choices = _results ?? widget.choices;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(-1),
      },
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xff191d24),
          border: Border(
            left: BorderSide(color: _gold, width: 2),
            bottom: BorderSide(color: Color(0xff454852)),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (slot != null)
              Row(
                children: [
                  const Icon(Icons.gps_fixed, size: 15, color: _gold),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      widget.location!,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 174,
                    height: 27,
                    child: TextField(
                      key: const ValueKey('stash-search'),
                      autofocus: widget.choices.isEmpty,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: t('Найти предмет', 'Find item'),
                        prefixIcon: const Icon(Icons.search, size: 16),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 26,
                        ),
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xff0f1217),
                        contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      ),
                      onChanged: (text) {
                        if (_scroll.hasClients) _scroll.jumpTo(0);
                        setState(() {
                          _results = text.trim().isEmpty
                              ? null
                              : widget.search(text);
                          _id = _results == null
                              ? widget.choices.singleOrNull
                              : null;
                          widget.onChoose?.call(_id);
                        });
                      },
                      onSubmitted: (_) {
                        if (choices.length == 1) _choose(choices.single);
                      },
                    ),
                  ),
                ],
              ),
            if (slot != null) const SizedBox(height: 6),
            Row(
              children: [
                if (slot != null) ...[
                  CustomPaint(
                    size: const Size.square(96),
                    painter: _SlotMap(slot, widget.tab),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: SizedBox(
                    height: slot == null
                        ? 33
                        : choices.length > 3
                        ? 128
                        : 96,
                    child: choices.isEmpty
                        ? Center(
                            child: Text(
                              _results == null
                                  ? t('Введи название', 'Type an item name')
                                  : t('Ничего не найдено', 'No matches'),
                              style: const TextStyle(color: _muted),
                            ),
                          )
                        : Scrollbar(
                            controller: _scroll,
                            thumbVisibility: choices.length > 4,
                            child: ListView.builder(
                              controller: _scroll,
                              padding: EdgeInsets.zero,
                              itemCount: choices.length,
                              itemExtent: 32,
                              itemBuilder: (ctx, index) {
                                final id = choices[index];
                                final picked = _id == id;
                                return Material(
                                  color: picked
                                      ? const Color(0xff313038)
                                      : const Color(0xff14171d),
                                  child: InkWell(
                                    hoverColor: const Color(0xff303a48),
                                    splashFactory: NoSplash.splashFactory,
                                    onTap: () => _choose(id),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      child: Row(
                                        children: [
                                          widget.icon(id),
                                          const SizedBox(width: 7),
                                          Expanded(
                                            child: Tooltip(
                                              message: widget.name(id),
                                              child: Text(
                                                widget.name(id),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: picked
                                                      ? _gold
                                                      : const Color(0xffe1e6ef),
                                                  fontSize: 14,
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (picked && choices.length > 1)
                                            const Icon(
                                              Icons.check,
                                              size: 16,
                                              color: _gold,
                                            ),
                                          const SizedBox(width: 4),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                DeskButton(const Icon(Icons.remove, size: 14), () => _step(-1)),
                SizedBox(
                  width: 78,
                  height: 27,
                  child: TextFormField(
                    controller: _count,
                    focusNode: _focus,
                    autofocus: widget.choices.isNotEmpty,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(7),
                    ],
                    decoration: const InputDecoration(
                      prefixText: '× ',
                      isDense: true,
                      filled: true,
                      fillColor: Color(0xff0f1217),
                      contentPadding: EdgeInsets.symmetric(vertical: 4),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: Color(0xff474e5a)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: _gold),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onFieldSubmitted: (_) => _apply(),
                  ),
                ),
                DeskButton(const Icon(Icons.add, size: 14), () => _step(1)),
                const Spacer(),
                DeskButton(
                  const Icon(Icons.close, size: 18),
                  widget.onCancel,
                  tip: t('Отмена · Esc', 'Cancel · Esc'),
                ),
                const SizedBox(width: 6),
                Material(
                  color: _valid ? _gold : const Color(0xff303641),
                  child: InkWell(
                    onTap: _valid ? _apply : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            t('Применить', 'Apply'),
                            style: TextStyle(
                              color: _valid ? const Color(0xff16191f) : _muted,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.keyboard_return,
                            size: 14,
                            color: _valid ? const Color(0xff16191f) : _muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SlotMap extends CustomPainter {
  const _SlotMap(this.slot, this.tab);
  final Unresolved slot;
  final StashTab tab;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xff0b0e13);
    canvas.drawRect(Offset.zero & size, paint);
    canvas.save();
    canvas.scale(size.width / 672);
    canvas.translate(-18, -135);
    paint
      ..color = const Color(0xff394250)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    if (tab.grid) {
      for (var i = 0; i <= tab.cells; i++) {
        final d = i * 672 / tab.cells;
        canvas.drawLine(
          Offset(18 + d, 135),
          Offset(18 + d, 135 + 672 * tab.rows / tab.cells),
          paint,
        );
        if (i <= tab.rows) {
          canvas.drawLine(Offset(18, 135 + d), Offset(690, 135 + d), paint);
        }
      }
    } else {
      for (var i = 0; i < tab.capacity; i++) {
        canvas.drawRect(
          slotBounds((slot: i, width: 1, height: 1), tab: tab),
          paint,
        );
      }
    }
    final bounds = slotBounds(slot.area, tab: tab);
    canvas.drawRect(
      bounds,
      paint
        ..style = PaintingStyle.fill
        ..color = _gold,
    );
    canvas.drawRect(
      bounds.inflate(5),
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xffffebae),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SlotMap old) => old.slot != slot || old.tab != tab;
}
