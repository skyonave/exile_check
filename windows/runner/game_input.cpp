#include "game_input.h"
#include "price_movement.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>

namespace {
using Value = flutter::EncodableValue;
using Channel = flutter::MethodChannel<Value>;
std::unique_ptr<Channel> channel;
HWND checker = nullptr;
constexpr UINT kCheckPrice = WM_APP + 0x512;
constexpr UINT_PTR kWatch = 0xEC51;

HWND menuGame = nullptr;
int menuId = 0;
UINT openingKey = 0;

HWND priceGame = nullptr;
PriceMovement movement;
unsigned modifiers = 0;
HHOOK priceFilter = nullptr;

bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

LRESULT CALLBACK PriceFilter(int code, WPARAM w, LPARAM l) {
  if (code == HC_ACTION && priceGame) {
    const auto& event = *reinterpret_cast<const KBDLLHOOKSTRUCT*>(l);
    const auto key = event.vkCode;
    const bool down = (event.flags & LLKHF_UP) == 0;
    if (!down && (key == VK_LCONTROL || key == VK_RCONTROL)) {
      if (!Down(key == VK_LCONTROL ? VK_RCONTROL : VK_LCONTROL)) movement.release();
    } else if (PriceMovement::movement(key) && !(event.flags & LLKHF_INJECTED)) {
      // Holding a direction first and then pressing Ctrl isn't a price check.
      const bool match = key == movement.trigger && !Down(key) &&
                         Down(VK_SHIFT) == ((modifiers & MOD_SHIFT) != 0) &&
                         Down(VK_MENU) == ((modifiers & MOD_ALT) != 0) &&
                         !Down(VK_LWIN) && !Down(VK_RWIN);
      const auto action = movement.handle(key, down, GetForegroundWindow() == priceGame,
                                          Down(VK_CONTROL), match);
      if (action == PriceMovement::Action::check) {
        // Dispatch outside the input callback. The suppressed shortcut won't
        // also cause a WM_HOTKEY from hotkey_manager.
        if (!PostMessageW(checker, kCheckPrice, key, reinterpret_cast<LPARAM>(priceGame))) {
          movement.release();
          return CallNextHookEx(nullptr, code, w, l);
        }
      }
      if (action != PriceMovement::Action::pass) return 1;
    }
  }
  return CallNextHookEx(nullptr, code, w, l);
}

void StopPrice() {
  if (priceFilter) UnhookWindowsHookEx(priceFilter);
  priceFilter = nullptr;
  priceGame = nullptr;
  movement = {};
}

bool ArmPrice(HWND game, unsigned trigger, unsigned mods, bool begin) {
  if (!game || game != GetForegroundWindow()) return false;
  if (begin && !Down(VK_CONTROL)) return false;
  if (game != priceGame) StopPrice();
  priceGame = game;
  if (!begin || trigger) {
    movement.trigger = trigger;
    modifiers = mods;
  }
  if (begin) movement.checking = true;
  if (!priceFilter) {
    priceFilter = SetWindowsHookExW(WH_KEYBOARD_LL, PriceFilter, GetModuleHandleW(nullptr), 0);
  }
  if (!priceFilter || !SetTimer(checker, kWatch, 50, nullptr)) {
    StopPrice();
    return false;
  }
  return true;
}

// The menu initially leaves the game in the foreground. Listen only for a
// dismissal gesture until the first click into the menu or a focus change.
// No input data is forwarded to Flutter. The game receives the original input.
bool WatchMenu(bool enable) {
  const DWORD flags = enable ? RIDEV_INPUTSINK : RIDEV_REMOVE;
  const HWND target = enable ? checker : nullptr;
  RAWINPUTDEVICE devices[] = {{1, 2, flags, target}, {1, 6, flags, target}};
  return RegisterRawInputDevices(devices, 2, sizeof(RAWINPUTDEVICE)) != FALSE;
}

void StopMenu(bool dismiss) {
  if (!menuGame) return;
  WatchMenu(false);
  menuGame = nullptr;
  if (dismiss) channel->InvokeMethod("dismiss", std::make_unique<Value>(menuId));
}

void MenuGesture(HRAWINPUT handle) {
  if (GetForegroundWindow() != menuGame) return;
  RAWINPUT input{};
  UINT size = sizeof(input);
  if (GetRawInputData(handle, RID_INPUT, &input, &size, sizeof(RAWINPUTHEADER)) == UINT(-1)) return;
  if (input.header.dwType == RIM_TYPEKEYBOARD) {
    const auto& key = input.data.keyboard;
    if (key.Flags & RI_KEY_BREAK) {
      if (key.VKey == openingKey) openingKey = 0;
      return;
    }
    if (key.VKey != openingKey && key.VKey != VK_CONTROL &&
        key.VKey != VK_MENU && key.VKey != VK_SHIFT) StopMenu(true);
  } else if (input.header.dwType == RIM_TYPEMOUSE &&
             (input.data.mouse.usButtonFlags & (RI_MOUSE_LEFT_BUTTON_DOWN |
              RI_MOUSE_RIGHT_BUTTON_DOWN | RI_MOUSE_MIDDLE_BUTTON_DOWN |
              RI_MOUSE_BUTTON_4_DOWN | RI_MOUSE_BUTTON_5_DOWN))) {
    RECT area{};
    POINT pt{};
    if (GetCursorPos(&pt) && GetWindowRect(checker, &area) && !PtInRect(&area, pt)) {
      StopMenu(true);
    }
  }
}
}  // namespace

void HandleGameInput(UINT msg, WPARAM w, LPARAM l) {
  if (!checker) return;
  // window_manager resizes the hidden checker before it is shown. SetBounds
  // uses SetWindowPos without SWP_NOACTIVATE, even for an inactive menu.
  if (msg == WM_WINDOWPOSCHANGING && !IsWindowVisible(checker)) {
    auto* pos = reinterpret_cast<WINDOWPOS*>(l);
    if (!(pos->flags & SWP_SHOWWINDOW)) pos->flags |= SWP_NOACTIVATE;
  }
  if (msg == kCheckPrice && priceGame && priceGame == reinterpret_cast<HWND>(l) &&
      priceGame == GetForegroundWindow() && movement.trigger == w) {
    channel->InvokeMethod("price", std::make_unique<Value>(static_cast<int>(w)));
  } else if (msg == WM_TIMER && w == kWatch) {
    const auto active = GetForegroundWindow();
    if (menuGame && active != menuGame) StopMenu(active != checker);
    if (priceGame) {
      if (!Down(VK_CONTROL)) movement.release();
      if (active != priceGame && (active != checker || !movement.checking)) StopPrice();
      if (!movement.checking && !movement.trigger) StopPrice();
    }
    if (!menuGame && !priceGame) KillTimer(checker, kWatch);
  } else if (menuGame) {
    if (msg == WM_INPUT) MenuGesture(reinterpret_cast<HRAWINPUT>(l));
    if (msg == WM_ACTIVATE && LOWORD(w) != WA_INACTIVE) StopMenu(false);
    if (msg == WM_SHOWWINDOW && !w) StopMenu(false);
  }
}

void RegisterGameInput(flutter::BinaryMessenger* messenger, HWND owner) {
  checker = owner;
  channel = std::make_unique<Channel>(messenger, "exile_check/game_input",
                                     &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([](const auto& call, auto result) {
    const auto& name = call.method_name();
    if (name == "stopMenu") {
      StopMenu(false);
      result->Success();
      return;
    }
    if (name == "stopPrice") {
      StopPrice();
      result->Success();
      return;
    }
    const auto args = call.arguments() ? std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
    if (!args || args->size() != 3) {
      result->NotImplemented();
      return;
    }
    const auto game = reinterpret_cast<HWND>((*args)[0].LongValue());
    const int key = std::get<int>((*args)[1]), value = std::get<int>((*args)[2]);
    bool ok = false;
    if (name == "menu") {
      StopMenu(false);
      if (game && game == GetForegroundWindow() && SetTimer(checker, kWatch, 50, nullptr) &&
          WatchMenu(true)) {
        menuGame = game;
        menuId = value;
        openingKey = Down(key) ? key : 0;
        ShowWindow(checker, SW_SHOWNOACTIVATE);
        ok = true;
      }
    } else if (name == "arm" || name == "begin") {
      const bool trigger = PriceMovement::movement(key) && (value & MOD_CONTROL);
      if (trigger || name == "begin") {
        ok = ArmPrice(game, trigger ? key : 0, value, name == "begin");
      }
    } else {
      result->NotImplemented();
      return;
    }
    result->Success(Value(ok));
  });
}

void ClearGameInput() {
  StopMenu(false);
  StopPrice();
  if (checker) KillTimer(checker, kWatch);
  checker = nullptr;
  channel.reset();
}
