#ifndef RUNNER_DEVICE_CHANNEL_H_
#define RUNNER_DEVICE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Windows side of the "showbo/device" channel: the same calls MainActivity.kt answers on Android
// (media library, thumbnails, music analysis, media controls, recycle bin, volume, brightness), plus fullscreen.
void RegisterDeviceChannel(flutter::BinaryMessenger* messenger, HWND window);

// Runs work that background threads handed back to the UI thread. True if [message] was ours.
bool HandleDeviceMessage(UINT message);

// Restores screen brightness and stops background work before the window closes.
void ShutdownDeviceChannel();

#endif  // RUNNER_DEVICE_CHANNEL_H_
