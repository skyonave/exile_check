// Standalone MSVC regression test. Exercises native detection without a game,
// Windows OCR languages, screenshots, or network access.
#include "../windows/runner/expedition_scan.cpp"
#include <cassert>
#include <cstdio>

bool ReadExpeditionDxgi(HWND, POINT, int, int, void*, int) { return false; }

namespace {
void check(int h, int rowCount, bool letters, int borders, bool expected) {
  const int w = h * 82 / 100, edge = h / 2;
  const RGBQUAD parchment{135, 188, 198, 0}, dark{18, 20, 22, 0};
  std::vector<RGBQUAD> data(w * h);
  for (int y = h / 8; y < 9 * h / 10; ++y) {
    std::fill_n(data.data() + y * w + h / 16, edge - h / 16, parchment);
  }
  for (int i = 0; i < rowCount; ++i) {
    const int top = h / 4 + i * h / 8;
    for (int y = top; y < top + h / 65; ++y) {
      for (int x = edge - h / (letters ? 7 : 10); x < edge - h / 70; ++x) {
        if (!letters || x % 6 < 3) data[y * w + x] = dark;
      }
    }
    if (i < borders) {
      for (int y = top + h / 42; y < top + h / 34; ++y) {
        std::fill_n(data.data() + y * w + h / 16, edge - h / 16, dark);
      }
    }
  }
  const Frame frame{w, h, data.data()};
  const int detected = pageEdge(frame);
  assert(detected > 0);
  const auto candidates = lines(frame, detected);
  // All cases would have passed the old edge + dark rows check.
  assert(static_cast<int>(candidates.size()) == rowCount);
  assert(hasRewardLayout(frame, detected, candidates) == expected);
}
}  // namespace

int main() {
  for (int h : {720, 1080, 1440, 2160}) {
    check(h, 4, true, 0, false);   // patterned floor without separators
    check(h, 4, false, 4, false);  // shadows instead of letters
    check(h, 4, true, 1, false);   // one unrelated horizontal edge
    check(h, 4, true, 2, true);    // partly occluded page
    check(h, 1, true, 1, true);    // a single visible reward
  }
  std::puts("Expedition layout checks passed");
}
