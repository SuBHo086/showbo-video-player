#include "video_fast_path.h"

#include <windows.h>

#include <cstdint>
#include <cstring>
#include <map>
#include <mutex>
#include <string>

// Why this exists: libmpv's copy-free video path on Windows (hwdec "d3d11-egl": the graphics chip decodes and the
// frame is drawn straight from its memory) checks for "EGL_EXT_device_query" in the EGL *display* extension list.
// The ANGLE bundled with media_kit lists that extension only as a *client* extension, though querying the device
// works. So libmpv wrongly skips the copy-free path and copies every decoded frame to system memory and back
// ("d3d11va-copy"): about two processor cores for a 4K video, and stutter on many PCs.
//
// libmpv finds ANGLE's functions with GetProcAddress. We answer that one lookup ("eglQueryString") with a version that
// adds the extension to a display's list when ANGLE offers it as a client extension. Nothing else changes, and no
// library file is modified. If the copy-free path still can't start (driver, older GPU), libmpv falls back to copying
// on its own, as before.

namespace {

using QueryString = const char*(__stdcall*)(void* display, int32_t name);
constexpr int32_t kEglExtensions = 0x3055;  // EGL_EXTENSIONS
constexpr char kDeviceQuery[] = "EGL_EXT_device_query";

QueryString g_query = nullptr;
std::mutex g_mutex;
std::map<std::string, std::string> g_lists;  // ANGLE's list -> the same list with the extension added (kept alive)

const char* __stdcall QueryStringWithDeviceQuery(void* display, int32_t name) {
  const char* list = g_query(display, name);
  if (!list || !display || name != kEglExtensions || strstr(list, kDeviceQuery)) return list;
  const char* client = g_query(nullptr, kEglExtensions);
  if (!client || !strstr(client, kDeviceQuery)) return list;  // the device really can't be queried: leave it
  std::lock_guard<std::mutex> lock(g_mutex);
  auto& fixed = g_lists[list];
  if (fixed.empty()) fixed = std::string(list) + " " + kDeviceQuery;
  return fixed.c_str();
}

FARPROC WINAPI GetProcAddressForMpv(HMODULE module, LPCSTR name) {
  FARPROC found = ::GetProcAddress(module, name);
  if (found && !IS_INTRESOURCE(name) && strcmp(name, "eglQueryString") == 0) {
    g_query = reinterpret_cast<QueryString>(found);
    return reinterpret_cast<FARPROC>(&QueryStringWithDeviceQuery);
  }
  return found;
}

// Points libmpv's import of KERNEL32!GetProcAddress at GetProcAddressForMpv.
bool RedirectGetProcAddress(HMODULE mpv) {
  auto* base = reinterpret_cast<uint8_t*>(mpv);
  auto* dos = reinterpret_cast<IMAGE_DOS_HEADER*>(base);
  if (dos->e_magic != IMAGE_DOS_SIGNATURE) return false;
  auto* nt = reinterpret_cast<IMAGE_NT_HEADERS*>(base + dos->e_lfanew);
  const auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
  if (!dir.VirtualAddress) return false;
  for (auto* imp = reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR*>(base + dir.VirtualAddress); imp->Name; imp++) {
    if (_stricmp(reinterpret_cast<const char*>(base + imp->Name), "KERNEL32.dll") != 0 || !imp->OriginalFirstThunk) continue;
    // Matched by name: the address libmpv holds can differ from the one this program sees (KERNEL32 vs KERNELBASE).
    auto* names = reinterpret_cast<IMAGE_THUNK_DATA*>(base + imp->OriginalFirstThunk);
    for (auto* thunk = reinterpret_cast<IMAGE_THUNK_DATA*>(base + imp->FirstThunk); thunk->u1.Function; thunk++, names++) {
      if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
      const auto* entry = reinterpret_cast<IMAGE_IMPORT_BY_NAME*>(base + names->u1.AddressOfData);
      if (strcmp(reinterpret_cast<const char*>(entry->Name), "GetProcAddress") != 0) continue;
      DWORD old = 0;
      if (!VirtualProtect(&thunk->u1.Function, sizeof(thunk->u1.Function), PAGE_READWRITE, &old)) return false;
      thunk->u1.Function = reinterpret_cast<ULONG_PTR>(&GetProcAddressForMpv);
      VirtualProtect(&thunk->u1.Function, sizeof(thunk->u1.Function), old, &old);
      return true;
    }
  }
  return false;
}

}  // namespace

bool EnableVideoFastPath() {
  // Loaded now (the player opens this same copy later), so the redirect is in place before the first video.
  HMODULE mpv = ::LoadLibraryW(L"libmpv-2.dll");
  return mpv && RedirectGetProcAddress(mpv);
}
