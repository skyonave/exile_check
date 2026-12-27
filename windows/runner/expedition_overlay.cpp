#include "expedition_overlay.h"
#include "expedition_state.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <cstring>
#include <memory>

namespace {
struct Layer {
  HWND window = nullptr;
  HWND game = nullptr;
  HWND buttons = nullptr;
  RECT strip{};
  POINT offset{};
  SIZE viewport{};

  void Clear() {
    if (buttons) DestroyWindow(buttons);
    buttons = nullptr;
    if (window) DestroyWindow(window);
    window = game = nullptr;
  }
};

Layer prices, highlight, offers, offerMarks;
HWND checker = nullptr;
flutter::BinaryMessenger* overlayMessenger = nullptr;

void MoveButtons(const POINT& origin) {
  const auto& r = offers.strip;
  SetWindowPos(offers.buttons, HWND_TOPMOST, origin.x + r.left, origin.y + r.top,
               r.right - r.left, r.bottom - r.top, SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

// During a stash review the checker itself normally has focus. Price tags
// still require the game to be foreground, even if a review is open.
bool Locate(const Layer& layer, POINT& at) {
  const HWND active = GetForegroundWindow();
  RECT client{};
  at = layer.offset;
  if (&layer == &highlight &&
      (!IsWindowVisible(checker) || IsIconic(checker))) return false;
  return layer.game && (active == layer.game ||
         (&layer == &highlight && active == checker)) &&
         IsWindowVisible(layer.game) && !IsIconic(layer.game) &&
         GetClientRect(layer.game, &client) &&
         client.right == layer.viewport.cx && client.bottom == layer.viewport.cy &&
         ClientToScreen(layer.game, &at);
}

LRESULT CALLBACK LabelsProc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  if (hwnd == offers.buttons) {
    if (msg == WM_NCHITTEST) return HTCLIENT;
    if (msg == WM_SETCURSOR) {
      SetCursor(LoadCursorW(nullptr, IDC_HAND));
      return TRUE;
    }
    if (msg == WM_LBUTTONDOWN) {
      SetCapture(hwnd);
      return 0;
    }
    if (msg == WM_LBUTTONUP && GetCapture() == hwnd) {
      ReleaseCapture();
      POINT at{};
      RECT area{};
      POINT click{static_cast<short>(LOWORD(l)), static_cast<short>(HIWORD(l))};
      if (overlayMessenger && Locate(offers, at) && GetClientRect(hwnd, &area) &&
          PtInRect(&area, click)) {
        const int index = static_cast<int>(click.x * 3 / area.right);
        flutter::MethodChannel<flutter::EncodableValue> channel(
            overlayMessenger, "exile_check/offers", &flutter::StandardMethodCodec::GetInstance());
        channel.InvokeMethod("currency", std::make_unique<flutter::EncodableValue>(index));
      }
      return 0;
    }
  } else if (msg == WM_NCHITTEST) {
    return HTTRANSPARENT;
  }
  if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  if (msg == WM_TIMER) {
    auto& layer = hwnd == highlight.window ? highlight :
                  hwnd == offerMarks.window ? offerMarks :
                  hwnd == offers.window ? offers : prices;
    POINT origin{};
    if (!Locate(layer, origin)) {
      layer.Clear();
      if (&layer == &prices) expedition_labels_lost.store(true);
    } else {
      RECT previous{};
      GetWindowRect(hwnd, &previous);
      if (origin.x != previous.left || origin.y != previous.top) {
        SetWindowPos(hwnd, nullptr, origin.x, origin.y, 0, 0,
                     SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        if (layer.buttons) MoveButtons(origin);
      }
    }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, w, l);
}

bool Paint(Layer& layer, const flutter::EncodableList& args) {
  const bool sized = &layer != &prices;
  if (args.size() != (&layer == &offers ? 12u : sized ? 8u : 6u)) return false;
  layer.game = reinterpret_cast<HWND>(args[0].LongValue());
  const int width = std::get<int>(args[3]), height = std::get<int>(args[4]);
  const auto& pixels = std::get<std::vector<uint8_t>>(args[5]);
  layer.offset = {std::get<int>(args[1]), std::get<int>(args[2])};
  RECT client{};
  if (!GetClientRect(layer.game, &client)) return false;
  layer.viewport = sized ? SIZE{std::get<int>(args[6]), std::get<int>(args[7])}
                         : SIZE{client.right, client.bottom};
  POINT at{};
  if (!Locate(layer, at) || width <= 0 || width > (sized ? 2560 : 1024) ||
      height <= 0 || height > (&layer == &highlight ? 2560 : 8640) ||
      layer.offset.x < 0 || layer.offset.y < 0 ||
      layer.offset.x > client.right - width ||
      layer.offset.y > client.bottom - height ||
      pixels.size() != static_cast<size_t>(width) * height * 4) return false;

  if (!layer.window) {
    WNDCLASSW cls{};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpfnWndProc = LabelsProc;
    cls.lpszClassName = L"ExileGameOverlay";
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
    layer.window = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW |
        WS_EX_NOACTIVATE | WS_EX_TOPMOST, cls.lpszClassName, L"", WS_POPUP,
        0, 0, 0, 0, nullptr, nullptr, cls.hInstance, nullptr);
    if (!layer.window || !SetTimer(layer.window, 1, 80, nullptr)) return false;
    // A separate non-activating hit target leaves every other pixel
    // click-through, including the list when it overlaps game controls.
    if (&layer == &offers) {
      layer.buttons = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOOLWINDOW |
          WS_EX_NOACTIVATE | WS_EX_TOPMOST, cls.lpszClassName, L"", WS_POPUP,
          0, 0, 0, 0, layer.window, nullptr, cls.hInstance, nullptr);
      if (!layer.buttons || !SetLayeredWindowAttributes(layer.buttons, 0, 1, LWA_ALPHA)) return false;
    }
  }
  if (layer.buttons) {
    const int x = std::get<int>(args[8]), y = std::get<int>(args[9]);
    const int w = std::get<int>(args[10]), h = std::get<int>(args[11]);
    if (w < 3 || h <= 0 || x < 0 || y < 0 || x > width - w || y > height - h) return false;
    layer.strip = {x, y, x + w, y + h};
  }
  HDC memory = CreateCompatibleDC(nullptr);
  if (!memory) return false;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  auto image = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  bool ok = false;
  if (image && bits) {
    std::memcpy(bits, pixels.data(), pixels.size());
    auto old = SelectObject(memory, image);
    SIZE size{width, height};
    POINT source{0, 0};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    ok = UpdateLayeredWindow(layer.window, nullptr, &at, &size, memory, &source,
                              0, &blend, ULW_ALPHA) != FALSE;
    SelectObject(memory, old);
  }
  if (image) DeleteObject(image);
  DeleteDC(memory);
  if (ok) {
    ShowWindow(layer.window, SW_SHOWNOACTIVATE);
    if (layer.buttons) MoveButtons(at);
  }
  return ok;
}

void RegisterLayer(flutter::BinaryMessenger* messenger, const char* channel_name,
                   Layer& layer) {
  flutter::MethodChannel<flutter::EncodableValue> channel(
      messenger, channel_name, &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([&layer](const auto& call, auto result) {
    if (call.method_name() == "visible") {
      result->Success(flutter::EncodableValue(layer.window != nullptr));
    } else if (call.method_name() == "clear") {
      layer.Clear();
      result->Success();
    } else if (call.method_name() == "paint" && call.arguments()) {
      auto args = std::get_if<flutter::EncodableList>(call.arguments());
      bool ok = args && Paint(layer, *args);
      if (!ok) layer.Clear();
      result->Success(flutter::EncodableValue(ok));
    } else {
      result->NotImplemented();
    }
  });
}
}  // namespace

void ClearGameOverlays() {
  prices.Clear();
  offers.Clear();
  offerMarks.Clear();
  highlight.Clear();
  overlayMessenger = nullptr;
  checker = nullptr;
}

void RegisterGameOverlays(flutter::BinaryMessenger* messenger, HWND owner) {
  checker = owner;
  overlayMessenger = messenger;
  RegisterLayer(messenger, "exile_check/expedition", prices);
  RegisterLayer(messenger, "exile_check/offers", offers);
  RegisterLayer(messenger, "exile_check/offer_marks", offerMarks);
  RegisterLayer(messenger, "exile_check/stash", highlight);
}
