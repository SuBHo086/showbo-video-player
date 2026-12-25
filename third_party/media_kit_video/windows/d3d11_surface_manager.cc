// Added by ShowBo (see third_party/README.md). Replaces media_kit's ANGLESurfaceManager.
#include "d3d11_surface_manager.h"

#include <stdexcept>

#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d3d11.lib")

namespace {
void Check(HRESULT result, const char* what) {
  if (FAILED(result)) throw std::runtime_error(what);
}
}  // namespace

D3D11SurfaceManager::D3D11SurfaceManager(IDXGIAdapter* adapter, int32_t width, int32_t height) : width_(width), height_(height) {
  Check(::D3D11CreateDevice(adapter, adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE, nullptr,
                            D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION, &device_, nullptr, &context_),
        "D3D11CreateDevice");
  if (device_->GetFeatureLevel() < D3D_FEATURE_LEVEL_10_0) throw std::runtime_error("Direct3D feature level 10_0 needed");
  Check(device_.As(&dxgi_device_), "IDXGIDevice2");
  dxgi_device_->SetGPUThreadPriority(5);  // as media_kit did; allowed: -7 to 7
  finished_.Attach(::CreateEventW(nullptr, FALSE, FALSE, nullptr));
  if (!finished_.IsValid()) throw std::runtime_error("CreateEvent");
  CreateTextures();
}

void D3D11SurfaceManager::SetSize(int32_t width, int32_t height) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (width == width_ && height == height_) return;
  width_ = width;
  height_ = height;
  CreateTextures();
}

void D3D11SurfaceManager::CreateTextures() {
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = width_;
  desc.Height = height_;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  Check(device_->CreateTexture2D(&desc, nullptr, drawn_.ReleaseAndGetAddressOf()), "CreateTexture2D");
  desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
  Check(device_->CreateTexture2D(&desc, nullptr, shown_.ReleaseAndGetAddressOf()), "CreateTexture2D (shared)");
  Microsoft::WRL::ComPtr<IDXGIResource> resource;
  Check(shown_.As(&resource), "IDXGIResource");
  Check(resource->GetSharedHandle(&handle_), "GetSharedHandle");
}

void D3D11SurfaceManager::Draw(const std::function<void(ID3D11Texture2D*)>& render) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    render(drawn_.Get());
    if (FAILED(dxgi_device_->EnqueueSetEvent(finished_.Get()))) return;
  }
  // Waits without the lock, or a busy graphics chip would hold up Flutter's
  // window in |Read|. A lost graphics device never signals, hence the limit.
  ::WaitForSingleObject(finished_.Get(), 1000);
}

void D3D11SurfaceManager::Read() {
  std::lock_guard<std::mutex> lock(mutex_);
  context_->CopyResource(shown_.Get(), drawn_.Get());
  context_->Flush();
}
