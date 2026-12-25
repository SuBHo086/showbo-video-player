// Added by ShowBo (see third_party/README.md). Replaces media_kit's ANGLESurfaceManager.
#ifndef D3D11_SURFACE_MANAGER_H_
#define D3D11_SURFACE_MANAGER_H_

#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <cstdint>
#include <functional>
#include <mutex>

// Two textures: libmpv draws into one, and |Read| copies it to the one Flutter
// shows, so Flutter never sees a half-drawn frame. Throws std::runtime_error if
// Direct3D 11 is not usable; the caller then draws in software.
class D3D11SurfaceManager {
 public:
  // |adapter| is the graphics chip Flutter draws with (shared textures only work
  // on the same one). nullptr takes the default.
  D3D11SurfaceManager(IDXGIAdapter* adapter, int32_t width, int32_t height);

  int32_t width() const { return width_; }
  int32_t height() const { return height_; }
  HANDLE handle() const { return handle_; }
  ID3D11Device* device() const { return device_.Get(); }

  void SetSize(int32_t width, int32_t height);
  // Calls |render| with the texture to draw into and waits until it is drawn.
  void Draw(const std::function<void(ID3D11Texture2D*)>& render);
  // Hands the last drawn frame over to |handle|.
  void Read();

 private:
  void CreateTextures();

  int32_t width_, height_;
  // Guards the textures and the device's immediate context: libmpv draws on one
  // thread while Flutter reads on another.
  std::mutex mutex_;
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<IDXGIDevice2> dxgi_device_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> drawn_, shown_;
  HANDLE handle_ = nullptr;  // Belongs to |shown_|; not to be closed.
  Microsoft::WRL::Wrappers::Event finished_;
};

#endif  // D3D11_SURFACE_MANAGER_H_
