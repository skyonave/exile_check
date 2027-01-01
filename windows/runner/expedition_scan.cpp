// Called by the expedition worker or a manual currency tab scan.
#include <windows.h>
#include <shellapi.h>
#include "expedition_state.h"
#include "expedition_capture.h"
#include <roapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

namespace {
using namespace winrt::Windows;
using Media::Ocr::OcrEngine;
struct Frame {
  int width;
  int height;
  const RGBQUAD* pixels;
  const RGBQUAD& at(int x, int y) const { return pixels[y * width + x]; }
};
bool paper(RGBQUAD p) {
  return p.rgbRed > 164 && p.rgbGreen > 143 && p.rgbBlue > 98 &&
         p.rgbRed >= p.rgbBlue + 9 && p.rgbRed >= p.rgbGreen;
}
bool ink(RGBQUAD p) { return p.rgbRed < 95 && p.rgbGreen < 91 && p.rgbBlue < 85; }

// Some renderers return success but supply an all-black client bitmap.
bool hasImage(const Frame& f) {
  for (int y = 8; y < f.height; y += 24) {
    for (int x = 8; x < f.width; x += 24) {
      const auto p = f.at(x, y);
      if (p.rgbRed > 8 || p.rgbGreen > 8 || p.rgbBlue > 8) return true;
    }
  }
  return false;
}

// Reward lines share a right edge, even when the runes wrap above the name.
// Find the repeated transition from light parchment to the darker margin.
int pageEdge(const Frame& f) {
  std::vector<int> scores(f.width);
  const int margin = f.height / 160;
  for (int y = f.height / 9; y < f.height * 92 / 100; y += 2) {
    for (int x = f.height / 3; x < f.width - margin; x += 2) {
      if (!paper(f.at(x - 1, y)) || paper(f.at(x + 1, y)) ||
          paper(f.at(x + margin, y))) continue;
      int light = 0;
      for (int i = 1; i <= 12; ++i) {
        if (paper(f.at(x - i * f.height / 45, y))) ++light;
      }
      if (light >= 8) ++scores[x];
    }
  }
  int best = 0, edge = 0;
  for (int x = 2; x < f.width - 2; ++x) {
    const int score = scores[x] * 2 + scores[x-2] + scores[x+2];
    if (score > best) { best = score; edge = x; }
  }
  return best > f.height / 60 ? edge : 0;
}

struct Line { int top, bottom, left; };
std::vector<Line> lines(const Frame& f, int edge) {
  const int h = f.height;
  std::vector<Line> result;
  int top = 0, last = 0;
  for (int y = h / 9; y < h * 94 / 100; ++y) {
    int light = 0, dark = 0, right = 0;
    for (int dx = h / 220; dx < h / 6; ++dx) {
      const auto p = f.at(edge - dx, y);
      // Scrollable rows fade towards the edges of the parchment. Only
      // relax the paper threshold inside a previously verified page.
      if (p.rgbRed > 132 && p.rgbGreen > 114 && p.rgbBlue > 78 &&
          p.rgbRed >= p.rgbBlue + 9 && p.rgbRed >= p.rgbGreen) ++light;
      if (ink(p)) {
        ++dark;
        if (dx < h / 24) ++right;
      }
    }
    if (light > h / 23 && dark >= h / 250 && right > 0) {
      if (!top) top = y;
      last = y;
    }
    if (!top || y - last <= h / 300) continue;
    // At some scales only the lowercase body of the font meets the ink
    // threshold. Include the ascenders and brackets in the OCR crop below.
    if (last - top >= h / 170 && last - top < h / 28) {
      int blank = 0, left = edge - h / 220;
      for (; left > h / 20; --left) {
        bool filled = false;
        for (int row = top; row <= last; ++row) {
          if (ink(f.at(left, row))) { filled = true; break; }
        }
        blank = filled ? 0 : blank + 1;
        if (blank > h / 55 && edge - left > h / 12) break;
      }
      result.push_back({top - h/200, last + h/200, left});
    }
    top = 0;
    if (result.size() > 25) return {};
  }
  return result;
}

// A gold floor or a portal can supply both a parchment edge and dark patches.
// In the book the text sits just above a long horizontal separator. Check
// the layout before OCR, including when no language pack is installed.
bool hasRewardLayout(const Frame& f, int edge, const std::vector<Line>& rows) {
  const int h = f.height;
  if (edge < 32 * h / 100 || edge >= f.width || rows.empty()) return false;
  const int required = rows.size() == 1 ? 1 : 2;
  int confirmed = 0, last = -h;
  for (const auto& row : rows) {
    // Sample the label for distinct ink strokes separated by light paper.
    bool label = false;
    for (int y = row.top; y <= row.bottom && !label; ++y) {
      int strokes = 0;
      bool dark = false;
      for (int dx = h / 220; dx < h / 6; ++dx) {
        const auto p = f.at(edge - dx, y);
        if (paper(p)) dark = false;
        if (!dark && ink(p)) {
          dark = true;
          if (++strokes >= 10) { label = true; break; }
        }
      }
    }
    if (!label) continue;
    const int center = (row.top + row.bottom) / 2;
    const int end = std::min(f.height, center + h / 36);
    for (int y = center + h / 125; y < end; ++y) {
      if (y - last < h / 36) continue;  // Don't count one rule twice.
      int contrast = 0;
      for (int i = 1; i <= 32; ++i) {
        const int x = edge - i * h / 100;
        const auto above = f.at(x, y - h / 125);
        if (paper(above) && above.rgbGreen > f.at(x, y).rgbGreen + 42) ++contrast;
      }
      if (contrast < 20) continue;
      if (++confirmed >= required) return true;
      last = y;
      break;
    }
  }
  return false;
}

constexpr int kPitch = 88;
std::wstring recognize(const Frame& f, int edge, const std::vector<Line>& rows,
                       uint32_t previous) {
  const int width = 1450;
  const int height = static_cast<int>(rows.size()) * kPitch;
  std::vector<uint8_t> pixels(width * height, 255);
  uint32_t hash = 2166136261u;
  auto mix = [&hash](uint32_t x) { hash = (hash ^ x) * 16777619u; };
  mix(edge);
  mix(f.height);
  // Long skill descriptions lose their last words at the scale used for
  // short currency stacks. Keep one scale for the entire OCR bitmap.
  const bool long_labels = std::count_if(rows.begin(), rows.end(), [&](const Line& line) {
    return edge - line.left > f.height / 5;
  }) * 2 > static_cast<int>(rows.size());
  for (size_t i = 0; i < rows.size(); ++i) {
    const auto& line = rows[i];
    mix(line.top);
    mix(line.left);
    const int end = edge - f.height / 250;
    // Enlarge short reward labels with interpolation so thin letters and
    // stack brackets survive at common window sizes, including Full HD.
    const bool low_resolution = f.height < 900;
    const bool enlarge = !long_labels && f.height < 1900;
    const double target = enlarge ? (low_resolution ? 2400.0 : 2500.0) : 1900.0;
    const int cutoff = low_resolution ? (long_labels ? 70 : 65) : 68;
    const double scale = std::min(target / f.height, (width - 20.0) / (end - line.left));
    const int length = static_cast<int>((end - line.left) * scale);
    const int depth = std::min(kPitch - 4, static_cast<int>((line.bottom - line.top) * scale));
    for (int y = 0; y < depth; ++y) {
      const int offset = (static_cast<int>(i)*kPitch + (kPitch-depth)/2 + y)*width + 8;
      for (int x = 0; x < length; ++x) {
        // Interpolate before increasing contrast to preserve thin brackets.
        const double fx = x / scale, fy = y / scale;
        const int px = static_cast<int>(fx), py = static_cast<int>(fy);
        auto intensity = [&](int dx, int dy) {
          const auto& p = f.at(line.left + px + dx, line.top + py + dy);
          return (p.rgbRed + p.rgbGreen + p.rgbBlue) / 3;
        };
        int gray = intensity(0, 0);
        if (low_resolution || enlarge) {
          const double rx = fx - px, ry = fy - py;
          const double upper = gray * (1-rx) + intensity(1, 0) * rx;
          const double lower = intensity(0, 1) * (1-rx) + intensity(1, 1) * rx;
          gray = static_cast<int>(upper * (1-ry) + lower * ry);
        }
        pixels[offset+x] = static_cast<uint8_t>(std::clamp((gray-cutoff)*4, 0, 255));
        if (!(x%4) && !(y%3)) mix(gray < 90);
      }
    }
  }
  if (hash == previous && previous) return L"same";
  // Stack just the candidate text strips for local Windows OCR.
  Storage::Streams::DataWriter writer;
  writer.WriteBytes(pixels);
  auto bitmap = Graphics::Imaging::SoftwareBitmap::CreateCopyFromBuffer(
      writer.DetachBuffer(), Graphics::Imaging::BitmapPixelFormat::Gray8, width, height);
  std::vector<std::wstring> values(rows.size());
  bool supported = false;
  for (auto tag : {L"en-US", L"ru-RU"}) {
    auto engine = OcrEngine::TryCreateFromLanguage(Globalization::Language(tag));
    if (!engine) continue;
    supported = true;
    auto read = engine.RecognizeAsync(bitmap).get();
    // Windows sometimes splits "Skill Level 20:" and the skill name into
    // separate text lines. Tabs separate languages, not parts of a reward.
    std::vector<std::wstring> strips(rows.size());
    for (const auto& line : read.Lines()) {
      if (!line.Words().Size()) continue;
      const auto rect = line.Words().GetAt(0).BoundingRect();
      size_t i = static_cast<size_t>(rect.Y + rect.Height/2) / kPitch;
      if (i >= rows.size()) continue;
      if (!strips[i].empty()) strips[i] += L' ';
      strips[i] += line.Text();
    }
    for (size_t i = 0; i < strips.size(); ++i) {
      if (!strips[i].empty()) values[i] += L"\t" + strips[i];
    }
  }
  std::wstring output = std::to_wstring(hash) + L" " + std::to_wstring(edge) +
                        L" " + std::to_wstring(f.height);
  if (!supported) output = L"missing " + output;
  for (size_t i = 0; i < rows.size(); ++i) {
    output += L"\n" + std::to_wstring((rows[i].top+rows[i].bottom)/2) + values[i];
  }
  return output;
}
// Copy only the reward column from the exact OCR frame. A stray ink pixel
// must never extend the crop across the whole book. Dart owns the COM block.
RGBQUAD* rewardCrop(const Frame& image, int edge, const std::vector<Line>& rows,
                    int* bounds) {
  const int h = image.height;
  int left = edge - h / 4;
  for (const auto& row : rows) left = std::min(left, row.left);
  left = std::max({left, edge - h * 2 / 5, h / 20});
  const int top = std::max(h / 10, rows.front().top - h / 36);
  const int bottom = std::min(h * 95 / 100, rows.back().bottom + h / 36);
  const int width = edge - left, height = bottom - top;
  if (width <= 0 || height <= 0 || width * height > 12 * 1024 * 1024) return nullptr;
  auto* pixels = static_cast<RGBQUAD*>(CoTaskMemAlloc(width * height * sizeof(RGBQUAD)));
  if (!pixels) return nullptr;
  for (int y = 0; y < height; ++y) {
    std::copy_n(&image.at(left, top + y), width, pixels + y * width);
  }
  for (int i = 0; i < width * height; ++i) pixels[i].rgbReserved = 255;
  bounds[0] = left;
  bounds[1] = top;
  bounds[2] = width;
  bounds[3] = height;
  return pixels;
}

struct Apartment {
  HRESULT result = RoInitialize(RO_INIT_MULTITHREADED);
  ~Apartment() { if (SUCCEEDED(result)) RoUninitialize(); }
};

struct Capture {
  HDC memory = CreateCompatibleDC(nullptr);
  HBITMAP image = nullptr;
  void* bits = nullptr;

  bool initialize(int w, int h) {
    if (!memory) return false;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = w;
    info.bmiHeader.biHeight = -h;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    image = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    return image && bits && SelectObject(memory, image);
  }

  bool read(HWND owner, POINT origin, const Frame& frame) {
    HDC source = GetDC(owner);
    if (!source) return false;
    const BOOL ok = BitBlt(memory, 0, 0, frame.width, frame.height,
                           source, origin.x, origin.y,
                           owner ? SRCCOPY : SRCCOPY | CAPTUREBLT);
    GdiFlush();
    ReleaseDC(owner, source);
    return ok && hasImage(frame);
  }

  ~Capture() {
    if (memory) DeleteDC(memory);
    if (image) DeleteObject(image);
  }
};

// GetDC(game) can contain only the black swap-chain background. Read the
// visible client crop in physical pixels instead. Never OCR a stale location.
bool activeCrop(HWND game, int w, int h, POINT& origin, int offset) {
  RECT client{};
  origin = {offset, 0};
  return game == GetForegroundWindow() && IsWindowVisible(game) &&
         !IsIconic(game) && GetClientRect(game, &client) &&
         client.right >= w + offset && client.bottom == h && ClientToScreen(game, &origin);
}

// Both readers use the same foreground checks and renderer fallbacks.
int captureFrame(HWND game, Capture& dc, Frame& frame, int* method,
                 int requested_width = 0, bool right = false) {
  *method = 0;
  RECT area{};
  if (!game || game != GetForegroundWindow() || IsIconic(game) ||
      !GetClientRect(game, &area) || area.bottom < 500 || area.bottom > 8640) return 0;
  const int h = area.bottom;
  const int w = std::min<int>(area.right, right ? requested_width :
                             std::max(h * 82 / 100, requested_width));
  const int offset = right ? area.right - w : 0;
  if (w < h/2) return 0;
  if (!dc.initialize(w, h)) return -4;
  POINT origin{}, after{};
  if (!activeCrop(game, w, h, origin, offset)) return 0;
  frame = {w, h, static_cast<const RGBQUAD*>(dc.bits)};
  *method = 1;
  if (!dc.read(game, {offset, 0}, frame)) {
    if (!activeCrop(game, w, h, origin, offset)) return 0;
    *method = 2;
    if (!dc.read(nullptr, origin, frame)) {
      *method = 3;
      if (!activeCrop(game, w, h, origin, offset)) return 0;
      if (!ReadExpeditionDxgi(game, origin, w, h, dc.bits, offset)) return -5;
      if (!hasImage(frame)) return -3;
    }
  }
  if (!activeCrop(game, w, h, after, offset) ||
      origin.x != after.x || origin.y != after.y) return 0;
  return 1;
}
}  // namespace

// Use the very same WinRT engines as the scanner. No game capture or
// elevation is needed to check the language packs.
extern "C" __declspec(dllexport) int ExileOcrLanguages() noexcept {
  try {
    Apartment apartment;
    if (FAILED(apartment.result)) return -1;
    int mask = 0;
    if (OcrEngine::TryCreateFromLanguage(Globalization::Language(L"ru-RU"))) mask |= 1;
    if (OcrEngine::TryCreateFromLanguage(Globalization::Language(L"en-US"))) mask |= 2;
    return mask;
  } catch (...) { return -1; }
}

// Runs on a worker isolate. Elevate only the system DISM executable, with a
// fixed capability and no command interpreter, script or user-supplied path.
extern "C" __declspec(dllexport) DWORD ExileInstallOcr(int language) noexcept {
  if (language != 1 && language != 2) return ERROR_INVALID_PARAMETER;
  try {
    Apartment apartment;
    if (FAILED(apartment.result)) return static_cast<DWORD>(apartment.result);
    wchar_t system[MAX_PATH]{};
    const UINT length = GetSystemDirectoryW(system, MAX_PATH);
    if (!length || length >= MAX_PATH) return ERROR_PATH_NOT_FOUND;
    const std::wstring dism = std::wstring(system) + L"\\Dism.exe";
    SHELLEXECUTEINFOW info{};
    info.cbSize = sizeof(info);
    info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
    info.lpVerb = L"runas";
    info.lpFile = dism.c_str();
    info.lpDirectory = system;
    info.lpParameters = language == 1
        ? L"/Online /Quiet /NoRestart /Add-Capability /CapabilityName:Language.OCR~~~ru-RU~0.0.1.0"
        : L"/Online /Quiet /NoRestart /Add-Capability /CapabilityName:Language.OCR~~~en-US~0.0.1.0";
    info.nShow = SW_HIDE;
    if (!ShellExecuteExW(&info)) return GetLastError();
    if (!info.hProcess) return ERROR_INVALID_HANDLE;
    DWORD code = ERROR_GEN_FAILURE;
    if (WaitForSingleObject(info.hProcess, INFINITE) != WAIT_OBJECT_0 ||
        !GetExitCodeProcess(info.hProcess, &code)) code = GetLastError();
    CloseHandle(info.hProcess);
    return code;
  } catch (...) { return ERROR_GEN_FAILURE; }
}

static int CaptureGrid(HWND game, RGBQUAD* buffer, int width, int height, bool right) noexcept {
  try {
    if (!buffer || height < 720 || height > 4320) return 0;
    Capture dc;
    Frame frame{};
    int method = 0;
    if (width <= 0 || width > height * 3) return 0;
    const int result = captureFrame(game, dc, frame, &method, width, right);
    if (result != 1) return result;
    if (frame.width != width || frame.height != height) return 0;
    std::copy_n(frame.pixels, width * height, buffer);
    return 1;
  } catch (...) { return -1; }
}


extern "C" __declspec(dllexport) int ExileStash(HWND game, RGBQUAD* buffer,
                                               int width, int height) noexcept {
  return CaptureGrid(game, buffer, width, height, false);
}

extern "C" __declspec(dllexport) int ExileInventory(HWND game, RGBQUAD* buffer,
                                                   int width, int height) noexcept {
  return CaptureGrid(game, buffer, width, height, true);
}

// Called only for a verified PoE 2 foreground window. Coordinates are physical
// client pixels. Re-check focus before reading and after the OCR work.
extern "C" __declspec(dllexport) int ExileScanBook(
    HWND game, uint32_t previous, wchar_t* buffer, int capacity,
    int* method, RGBQUAD** crop, int* bounds) noexcept {
  if (crop) *crop = nullptr;
  try {
    Capture dc;
    Frame frame{};
    const int result = captureFrame(game, dc, frame, method);
    if (result != 1) return result;
    Apartment apartment;
    if (FAILED(apartment.result)) return -1;
    if (expedition_labels_lost.exchange(false)) previous = 0;
    const int edge = pageEdge(frame);
    if (!edge) return 0;
    const auto rows = lines(frame, edge);
    if (!hasRewardLayout(frame, edge, rows)) return 0;
    auto text = recognize(frame, edge, rows, previous);
    if (game != GetForegroundWindow() || text.empty()) return 0;
    if (!crop && text.rfind(L"missing ", 0) == 0) return -2;
    if (text.size() >= static_cast<size_t>(capacity)) return -1;
    std::copy(text.begin(), text.end(), buffer);
    if (crop && bounds && text != L"same") {
      RECT area{};
      if (!GetClientRect(game, &area) || area.bottom != frame.height ||
          area.right < frame.width || game != GetForegroundWindow()) return 0;
      bounds[4] = area.right;
      *crop = rewardCrop(frame, edge, rows, bounds);
    }
    return static_cast<int>(text.size());
  } catch (...) { return -1; }
}

extern "C" __declspec(dllexport) int ExileScan(HWND game, uint32_t previous,
                                               wchar_t* buffer, int capacity,
                                               int* method) noexcept {
  return ExileScanBook(game, previous, buffer, capacity, method, nullptr, nullptr);
}
