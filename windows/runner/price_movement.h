#pragma once

// The price shortcut can itself be a movement key. In that case the first
// down must start the check before Windows delivers it to the game.
struct PriceMovement {
  enum class Action { pass, check, block };

  static bool movement(unsigned key) {
    return key == 'W' || key == 'A' || key == 'S' || key == 'D';
  }

  unsigned trigger = 0;
  bool checking = false;
  bool triggerDown = false;

  void release() {
    checking = false;
    triggerDown = false;
  }

  Action handle(unsigned key, bool down, bool game, bool ctrl, bool match) {
    if (!down) {
      if (key == trigger) triggerDown = false;
      // Always allow key-up, even if the player started moving before Ctrl.
      return Action::pass;
    }
    if (!ctrl) release();
    if (!game || !ctrl || !movement(key)) return Action::pass;
    if (key == trigger && match && !triggerDown) {
      triggerDown = checking = true;
      return Action::check;
    }
    return checking ? Action::block : Action::pass;
  }
};
