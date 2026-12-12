#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "device_channel.h"
#include "flutter_window.h"
#include "utils.h"
#include "video_fast_path.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One ShowBo at a time: a video double-clicked in Explorer while ShowBo is open plays in the open window.
  HANDLE single = ::CreateMutexW(nullptr, TRUE, L"ShowBo.SingleInstance");
  if (single && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // Only a visible, answering ShowBo takes over; one that is closing (window already gone) is left alone and
    // this one starts normally, so a double-click never waits on it.
    HWND other = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"ShowBo");
    if (other && ::IsWindowVisible(other)) {
      int argc = 0;
      wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
      bool handed = true;
      if (argv && argc > 1) {
        COPYDATASTRUCT cd{kOpenFileMessage, static_cast<DWORD>((wcslen(argv[1]) + 1) * sizeof(wchar_t)), argv[1]};
        DWORD_PTR answer = 0;
        handed = ::SendMessageTimeoutW(other, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cd), SMTO_ABORTIFHUNG | SMTO_BLOCK, 3000, &answer) &&
                 answer;
      }
      if (argv) ::LocalFree(argv);
      if (handed) {
        if (::IsIconic(other)) ::ShowWindow(other, SW_RESTORE);
        ::SetForegroundWindow(other);
        return EXIT_SUCCESS;
      }
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  EnableVideoFastPath();  // copy-free hardware video; playback falls back to copying if this fails

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(60, 60);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"ShowBo", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
