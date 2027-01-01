#include "expedition_capture.h"
#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace {
// Match the output by its actual desktop coordinates. The game may run on
// another adapter or to the left of the primary display.
bool FindOutput(RECT crop, IDXGIAdapter1** selected, IDXGIOutput1** output,
                D3D11_BOX* box) {
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
  for (UINT i = 0; ; ++i) {
    ComPtr<IDXGIAdapter1> adapter;
    if (FAILED(factory->EnumAdapters1(i, &adapter))) return false;
    for (UINT j = 0; ; ++j) {
      ComPtr<IDXGIOutput> current;
      if (FAILED(adapter->EnumOutputs(j, &current))) break;
      DXGI_OUTPUT_DESC desc{};
      if (FAILED(current->GetDesc(&desc)) || !desc.AttachedToDesktop ||
          desc.Rotation != DXGI_MODE_ROTATION_IDENTITY) continue;
      const auto& bounds = desc.DesktopCoordinates;
      if (crop.left < bounds.left || crop.top < bounds.top ||
          crop.right > bounds.right || crop.bottom > bounds.bottom) continue;
      if (FAILED(current->QueryInterface(IID_PPV_ARGS(output)))) return false;
      *selected = adapter.Detach();
      *box = {static_cast<UINT>(crop.left - bounds.left),
              static_cast<UINT>(crop.top - bounds.top), 0,
              static_cast<UINT>(crop.right - bounds.left),
              static_cast<UINT>(crop.bottom - bounds.top), 1};
      return true;
    }
  }
}

struct AcquiredFrame {
  IDXGIOutputDuplication* session;
  ~AcquiredFrame() { session->ReleaseFrame(); }
};
}  // namespace

// Last resort for flip-model games where both GDI reads returned black.
// Only the reward crop leaves GPU memory. No capture session survives the poll.
bool ReadExpeditionDxgi(HWND game, POINT origin, int width, int height, void* dest, int offset) {
  ComPtr<IDXGIAdapter1> adapter;
  ComPtr<IDXGIOutput1> output;
  D3D11_BOX box{};
  RECT crop{origin.x, origin.y, origin.x + width, origin.y + height};
  if (!FindOutput(crop, adapter.GetAddressOf(), output.GetAddressOf(), &box)) return false;
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
          0, nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, &context))) return false;
  ComPtr<IDXGIOutputDuplication> session;
  if (game != GetForegroundWindow() || FAILED(output->DuplicateOutput(device.Get(), &session)))
    return false;
  DXGI_OUTDUPL_FRAME_INFO info{};
  ComPtr<IDXGIResource> resource;
  if (FAILED(session->AcquireNextFrame(100, &info, &resource))) return false;
  AcquiredFrame release{session.Get()};
  POINT now{offset, 0};
  if (game != GetForegroundWindow() || !ClientToScreen(game, &now) ||
      now.x != origin.x || now.y != origin.y) return false;
  ComPtr<ID3D11Texture2D> source, staging;
  if (FAILED(resource.As(&source))) return false;
  D3D11_TEXTURE2D_DESC desc{};
  source->GetDesc(&desc);
  if (desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM ||
      box.right > desc.Width || box.bottom > desc.Height) return false;
  desc.Width = static_cast<UINT>(width);
  desc.Height = static_cast<UINT>(height);
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  desc.BindFlags = desc.MiscFlags = 0;
  if (FAILED(device->CreateTexture2D(&desc, nullptr, &staging))) return false;
  context->CopySubresourceRegion(staging.Get(), 0, 0, 0, 0, source.Get(), 0, &box);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (FAILED(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return false;
  const size_t stride = sizeof(RGBQUAD) * width;
  for (int y = 0; y < height; ++y) {
    std::memcpy(static_cast<BYTE*>(dest) + stride * y,
                static_cast<const BYTE*>(mapped.pData) + mapped.RowPitch * y, stride);
  }
  context->Unmap(staging.Get(), 0);
  return true;
}
