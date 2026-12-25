#ifndef RUNNER_DEVICE_CHANNEL_H_
#define RUNNER_DEVICE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Windows side of the "showbo/device" channel: the same calls MainActivity.kt answers on Android
// (media library, thumbnails, music analysis, media controls, recycle bin, volume, brightness), plus fullscreen.
void RegisterDeviceChannel(flutter::BinaryMessenger* messenger, HWND window);

// WM_COPYDATA tag: a second ShowBo passes the file it was started with (UTF-16 path) to the running one.
constexpr ULONG_PTR kOpenFileMessage = 0x53484F57;  // "SHOW"

// Runs work that background threads handed back to the UI thread, and files handed over by a second ShowBo
// or dropped on the window.
// True if [message] was ours.
bool HandleDeviceMessage(UINT message, WPARAM wparam, LPARAM lparam);

// Restores screen brightness and stops background work before the window closes.
void ShutdownDeviceChannel();

#endif  // RUNNER_DEVICE_CHANNEL_H_
