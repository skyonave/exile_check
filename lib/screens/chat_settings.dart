import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import '../services/chat_bindings.dart';
import '../services/shortcut.dart';
import 'desktop.dart';
import 'ui.dart';

class ChatSettings extends StatefulWidget {
  const ChatSettings(
    this.initial,
    this.checker, {
    super.key,
    this.available = shortcutFree,
    this.menuKey,
    this.scanKey,
  });
  final List<ChatBinding> initial;
  final HotKey checker;
  final HotKey? menuKey;
  final HotKey? scanKey;
  final bool Function(HotKey) available;
  @override
  State<ChatSettings> createState() => _ChatSettingsState();
}

class _ChatSettingsState extends State<ChatSettings> {
  late final _entries = [
    for (final entry in widget.initial) _Draft(entry.key, entry.command),
  ];
  final _keys = FocusNode();
  final _scroll = ScrollController();
  _Draft? _recording;
  String? _error;
  @override
  void dispose() {
    _scroll.dispose();
    _keys.dispose();
    for (final e in _entries) {
      e.text.dispose();
    }
    super.dispose();
  }

  void _listen(_Draft? entry) {
    setState(() {
      _recording = entry;
      _error = null;
    });
    if (entry != null) _keys.requestFocus();
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    final row = _recording;
    if (row == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _listen(null);
      return KeyEventResult.handled;
    }
    if (HotKeyModifier.values.any(
      (m) => m.physicalKeys.contains(event.physicalKey),
    )) {
      return KeyEventResult.handled;
    }
    final candidate = pressedShortcut(event.physicalKey);
    final name = shortcutLabel(candidate, true);
    if (shortcutCode(candidate) == null ||
        name == shortcutLabel(widget.checker, true) ||
        (widget.menuKey != null &&
            name == shortcutLabel(widget.menuKey!, true)) ||
        (widget.scanKey != null &&
            name == shortcutLabel(widget.scanKey!, true)) ||
        _entries.any(
          (e) =>
              e != row && e.key != null && shortcutLabel(e.key!, true) == name,
        ) ||
        !widget.available(candidate)) {
      setState(
        () => _error = context.tr(
          'Клавиша занята или недоступна',
          'Shortcut unavailable',
        ),
      );
    } else {
      row.key = candidate;
      _listen(null);
    }
    return KeyEventResult.handled;
  }

  void _save() {
    final bindings = <ChatBinding>[];
    for (final entry in _entries) {
      final value = entry.text.text.trim();
      if (entry.key == null || !ChatBinding.valid(value)) {
        setState(
          () => _error = context.tr(
            'Укажи клавишу и одну /команду',
            'Choose a key and one /command',
          ),
        );
        return;
      }
      bindings.add(ChatBinding(entry.key!, value));
    }
    Navigator.pop(context, bindings);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xff171b21),
    insetPadding: const EdgeInsets.all(14),
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: Color(0xff485161)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 465, maxHeight: 440),
      child: Focus(
        focusNode: _keys,
        onKeyEvent: _key,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('Команды чата', 'Chat shortcuts'),
                style: const TextStyle(
                  color: Color(0xffe7c487),
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(
                  'Только в PoE 2 с закрытым чатом. Нажми на клавишу для замены.',
                  'Only in PoE 2 with chat closed. Click a shortcut to change it.',
                ),
                style: const TextStyle(color: Color(0xffacb7c8), fontSize: 14),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    children: [
                      for (final e in _entries)
                        Padding(
                          key: ObjectKey(e),
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Row(
                            children: [
                              Container(
                                width: 118,
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: _recording == e
                                        ? const Color(0xffe7c487)
                                        : const Color(0xff495364),
                                  ),
                                ),
                                child: DeskButton(
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      _recording == e
                                          ? context.tr('Нажми…', 'Press…')
                                          : e.key == null
                                          ? context.tr('Клавиша', 'Key')
                                          : shortcutLabel(e.key!, context.en),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        color: Color(0xffe7c487),
                                      ),
                                    ),
                                  ),
                                  () => _listen(_recording == e ? null : e),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: e.text,
                                  onTap: () => _listen(null),
                                  onChanged: (_) {
                                    if (_error != null) {
                                      setState(() => _error = null);
                                    }
                                  },
                                  style: const TextStyle(
                                    fontSize: 16,
                                    color: Color(0xffe0e5ed),
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    filled: true,
                                    fillColor: Color(0xff0f1217),
                                    hintText: '/hideout',
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 8,
                                      horizontal: 9,
                                    ),
                                  ),
                                ),
                              ),
                              DeskButton(
                                const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: Color(0xffaab5c4),
                                ),
                                () {
                                  _listen(null);
                                  _entries.remove(e);
                                  e.text.dispose();
                                },
                                tip: context.tr('Удалить', 'Delete'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: Color(0xffffb193))),
              Row(
                children: [
                  DeskButton(Text(context.tr('+ Команда', '+ Command')), () {
                    final entry = _Draft(null, '');
                    _entries.add(entry);
                    _listen(entry);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_scroll.hasClients) {
                        _scroll.jumpTo(_scroll.position.maxScrollExtent);
                      }
                    });
                  }),
                  const Spacer(),
                  DeskButton(
                    Text(context.tr('Отмена', 'Cancel')),
                    () => Navigator.pop(context),
                  ),
                  DeskButton(
                    Text(
                      context.tr('Сохранить', 'Save'),
                      style: const TextStyle(
                        color: Color(0xffe7c487),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    _save,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Draft {
  _Draft(this.key, String value) : text = TextEditingController(text: value);
  HotKey? key;
  final TextEditingController text;
}
