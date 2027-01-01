// Standalone C++17 test. No input devices or live windows required.
#include "../windows/runner/price_movement.h"
#include <cassert>
#include <cstdio>
#include <initializer_list>

int main() {
  using Result = PriceMovement::Action;
  for (const char trigger : {'W', 'A', 'S', 'D'}) {
    PriceMovement move{};
    move.trigger = trigger;
    // Normal movement, another app and an unrelated combination.
    assert(move.handle(trigger, true, true, false, true) == Result::pass);
    assert(move.handle(trigger, true, false, true, true) == Result::pass);
    assert(move.handle(trigger, true, true, true, false) == Result::pass);
    assert(move.handle('Q', true, true, true, true) == Result::pass);
    assert(!move.checking);
    assert(move.handle(trigger, true, true, true, true) == Result::check);
    assert(move.handle(trigger, true, true, true, true) == Result::block);
    for (const char key : {'W', 'A', 'S', 'D'}) {
      assert(move.handle(key, true, true, true, true) == Result::block);
      assert(move.handle(key, true, false, true, true) == Result::pass);
    }
    assert(move.handle('C', true, true, true, true) == Result::pass);
    assert(move.handle(trigger, false, false, true, true) == Result::pass);
    assert(move.handle(trigger, true, true, true, true) == Result::check);
    move.release();
    assert(!move.checking && !move.triggerDown);
    assert(move.handle(trigger, true, true, false, true) == Result::pass);
  }
  PriceMovement standard{};
  assert(standard.handle('A', true, true, true, true) == Result::pass);
  standard.checking = true;
  assert(standard.handle('A', true, true, true, true) == Result::block);
  assert(standard.handle('A', false, true, true, true) == Result::pass);
  assert(standard.handle('W', true, true, false, true) == Result::pass);
  assert(!standard.checking);
  std::puts("Price movement checks passed");
}
