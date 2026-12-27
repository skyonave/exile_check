import 'dart:async';

import 'package:flutter/material.dart' show Durations;

/// Key-up can go to the game after the overlay loses focus.
/// Only check physical modifiers while a hide is pending.
class OverlayAutoHide {
  OverlayAutoHide(this.hide, {required this.keepOpen});

  final void Function() hide;
  final bool Function() keepOpen;

  Timer? _timer;
  bool _outside = false;
  bool _blurred = false;

  void exit() {
    _outside = true;
    _timer ??= Timer(Durations.medium1, _tryHide);
  }

  void enter() {
    _outside = false;
    if (!_blurred) reset();
  }

  void blur() {
    _blurred = true;
    _tryHide();
  }

  void focus() {
    _blurred = false;
    if (!_outside) reset();
  }

  void _tryHide() {
    _timer?.cancel();
    if (keepOpen()) {
      _timer = Timer(const Duration(milliseconds: 50), _tryHide);
      return;
    }
    reset();
    hide();
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _outside = _blurred = false;
  }
}
