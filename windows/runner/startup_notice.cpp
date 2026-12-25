#include "startup_notice.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <shellscalingapi.h>
#include <algorithm>
#include <string>

namespace {
constexpr wchar_t kNotice[] = L"ExileCheckStartupNotice";

LRESULT CALLBACK NoticeProc(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
  switch (message) {
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_NCHITTEST: return HTTRANSPARENT;
    case WM_TIMER:
      KillTimer(hwnd, 1);
      DestroyWindow(hwnd);
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      HDC dc = BeginPaint(hwnd, &paint);
      RECT rect;
      GetClientRect(hwnd, &rect);
      const auto px = [h = rect.bottom](int n) { return MulDiv(n, h, 48); };
      HBRUSH brush = static_cast<HBRUSH>(GetStockObject(DC_BRUSH));
      SetDCBrushColor(dc, RGB(28, 32, 39));
      FillRect(dc, &rect, brush);
      SetDCBrushColor(dc, RGB(81, 89, 102));
      FrameRect(dc, &rect, brush);
      SetDCBrushColor(dc, RGB(121, 215, 187));
      RECT dot{px(16), px(20), px(24), px(28)};
      FillRect(dc, &dot, brush);
      HFONT font = CreateFontW(-px(15), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE,
          FALSE, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
      auto previous = SelectObject(dc, font);
      SetBkMode(dc, TRANSPARENT);
      SetTextColor(dc, RGB(239, 213, 165));
      wchar_t text[256]{};
      GetWindowTextW(hwnd, text, 256);
      rect.left = px(36);
      rect.right -= px(14);
      DrawTextW(dc, text, -1, &rect, DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
      SelectObject(dc, previous);
      DeleteObject(font);
      EndPaint(hwnd, &paint);
      return 0;
    }
  }
  return DefWindowProcW(hwnd, message, w, l);
}

void ShowNotice(const std::string& value) {
  wchar_t text[256]{};
  if (!MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, text, 256)) return;
  WNDCLASSW cls{};
  cls.hInstance = GetModuleHandleW(nullptr);
  cls.lpfnWndProc = NoticeProc;
  cls.lpszClassName = kNotice;
  if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
  POINT cursor{};
  GetCursorPos(&cursor);
  HMONITOR display = MonitorFromPoint(cursor, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(display, &info)) return;
  UINT dpi = 96, dpi_y = 96;
  GetDpiForMonitor(display, MDT_EFFECTIVE_DPI, &dpi, &dpi_y);
  const auto px = [dpi](int n) { return MulDiv(n, dpi, 96); };
  const RECT work = info.rcWork;
  const int width = std::min<int>(work.right - work.left, px(390));
  const int height = px(48);
  HWND hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE |
      WS_EX_TRANSPARENT | WS_EX_LAYERED, kNotice, text, WS_POPUP,
      (work.left + work.right - width) / 2, work.bottom - height - px(36),
      width, height, nullptr, nullptr, cls.hInstance, nullptr);
  if (!hwnd) return;
  SetLayeredWindowAttributes(hwnd, 0, 249, LWA_ALPHA);
  SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, width + 1, height + 1, px(12), px(12)), FALSE);
  if (!SetTimer(hwnd, 1, 2600, nullptr)) { DestroyWindow(hwnd); return; }
  ShowWindow(hwnd, SW_SHOWNOACTIVATE);
}
}  // namespace

void RegisterStartupNotice(flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<flutter::EncodableValue> channel(
      messenger, "exile_check/startup", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "show" && call.arguments()) {
      if (auto text = std::get_if<std::string>(call.arguments())) ShowNotice(*text);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}
