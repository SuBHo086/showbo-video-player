<div align="center">

<img src="assets/logo.png" width="112" alt="ShowBo logo">

# ShowBo Video Player

**A private, fully offline video and music player for Android and Windows.**

No ads. No account. No tracking.

[![Latest release](https://img.shields.io/github/v/release/SuBHo086/showbo-video-player?label=release&color=F16447)](https://github.com/SuBHo086/showbo-video-player/releases/latest)
![Platforms: Android and Windows](https://img.shields.io/badge/platforms-Android%20%7C%20Windows-1D0A1A)
![Built with Flutter](https://img.shields.io/badge/built%20with-Flutter-1D0A1A)

[Website](https://showbo.vercel.app) · [Download](#download) · [Features](#features) · [Build from source](#build-from-source)

</div>

---

ShowBo plays the videos and music already on your device. It finds them for you, remembers where you stopped, and keeps everything it knows on the device.

## Contents

- [Download](#download)
- [Features](#features)
- [Controls](#controls)
- [Privacy](#privacy)
- [Build from source](#build-from-source)
- [Architecture](#architecture)
- [Contributing](#contributing)
- [License](#license)
- [Credits](#credits)

## Download

| Platform | Requires | File |
| --- | --- | --- |
| **Windows** | Windows 10 or 11, 64-bit | [ShowBo-Setup.exe](https://github.com/SuBHo086/showbo-video-player/releases/latest/download/ShowBo-Setup.exe) |
| **Android**, most phones | Android 7.0 or later, 64-bit | [ShowBo-arm64.apk](https://github.com/SuBHo086/showbo-video-player/releases/latest/download/ShowBo-arm64.apk) |
| **Android**, older phones | Android 7.0 or later, 32-bit | [ShowBo-older-phones.apk](https://github.com/SuBHo086/showbo-video-player/releases/latest/download/ShowBo-older-phones.apk) |

Release notes and earlier versions are on the [Releases page](https://github.com/SuBHo086/showbo-video-player/releases).

### Installing

- **Windows:** the installer isn't code-signed yet, so Windows may show "Windows protected your PC". Choose **More info**, then **Run anyway**.
- **Android:** open the downloaded file and allow installs from your browser when asked. Then open ShowBo and allow access to your videos and music.

> [!IMPORTANT]
> **Updating from 0.8.20 or older on Android?** Uninstall the old version first, just this once, because the signing key changed in 0.8.21. This clears ShowBo's settings, history and groups, but not your videos or music.

## Features

### Video

- Plays common formats, including MP4, MKV, MOV, AVI and WebM, with HEVC and AV1 support
- Resumes where you stopped, with the speed, audio track and subtitles you chose, plus "Continue watching" and "Up next"
- Audio track and subtitle selection, including a second subtitle at the same time
- Subtitle timing, font, size, colour and position controls
- Custom playback speed, zoom, screen fit, rotation and control lock
- Brightness, contrast, saturation, gamma and hue adjustment
- Frame-by-frame stepping and screenshots
- Repeat a video or a folder, loop part of a video (A–B), chapters, and your own bookmarks
- Small window over other apps, and background playback on Android
- Sleep timer, and even loudness for quiet talking and loud scenes
- Subtitle files next to a video load by themselves (Android 10 and later asks for the folder once), and styled ASS subtitles can keep their own look
- Volume up to 200% for quiet videos, which you can turn off

### Music

- Browse by song, album or artist, and make your own playlists
- "Play next", a queue you can reorder, and a sleep timer
- 10-band equalizer
- Lyrics from the file itself or from a `.lrc` file you choose
- Background playback with media controls
- Nine visualizer styles that follow the song

### Library

- Finds the videos and songs on your device and sorts them by folder
- Search across the library, with thumbnails and watched marks
- Sort by name, date, size, length or last played, and filter by quality, length, size, date and what you have watched
- Hide folders, or lock videos behind the device's own lock
- Share videos and see file details
- Your own groups, plus automatic groups for series and film sets
- Delete from inside the app, always after a confirmation. Files go to the Recycle Bin on Windows and to the trash on Android 11 and later; on older Android versions deletion is permanent.

### Appearance

- Dark, light and system modes, with accent colours and gradient backgrounds
- English, Bengali and Hindi
- Several play-control layouts, including a side rail, a free layout you arrange by dragging, and a Studio workspace for large screens; save the ones you like
- Several panel styles and progress bar styles
- A large-screen layout with a sidebar you can arrange, thumbnail grids and a sortable song table

## Controls

### Keyboard and mouse

| Input | Action |
| --- | --- |
| <kbd>Space</kbd> or <kbd>K</kbd> | Play or pause |
| <kbd>←</kbd> / <kbd>→</kbd> | Skip back or forward |
| <kbd>↑</kbd> / <kbd>↓</kbd> or mouse wheel | Volume up or down |
| <kbd>M</kbd> | Mute |
| <kbd>F</kbd>, <kbd>F11</kbd> or double-click | Full screen |
| <kbd>Esc</kbd> | Leave full screen, or go back |
| <kbd>C</kbd> | Subtitles on or off |
| <kbd>S</kbd> | Take a screenshot |
| <kbd>,</kbd> / <kbd>.</kbd> | Previous or next frame |
| <kbd>+</kbd> / <kbd>-</kbd> or <kbd>Ctrl</kbd> + mouse wheel | Zoom in or out |
| <kbd>0</kbd> | Reset zoom |
| <kbd>P</kbd> | Small window |
| <kbd>L</kbd> | Loop from here, to here, then off |
| <kbd>B</kbd> | Add a bookmark |
| <kbd>Ctrl</kbd> + <kbd>K</kbd> | Search every action |

Drop a video, song or subtitle file on the window to open it. Every key can be changed in **Settings → Keyboard shortcuts**.

### Touch

| Gesture | Action |
| --- | --- |
| Double-tap the left or right side | Skip back or forward |
| Double-tap the middle | Play or pause |
| Swipe sideways | Seek |
| Swipe up or down on the left | Brightness |
| Swipe up or down on the right | Volume |
| Touch and hold | Change to the hold speed until you let go |
| Pinch | Zoom |

You can change the skip step and the hold speed in Settings.

## Privacy

- **No data collection.** ShowBo has no analytics, accounts, ads or cloud service.
- **No internet permission.** Release builds for Android don't request it, so Android itself blocks the app from going online. The Windows version has no code that sends your data anywhere.
- **Stored on your device.** Settings, history and groups stay in the app's own storage. On Windows that is `%APPDATA%\ShowBo`.
- **Your files are left alone.** ShowBo never edits your media, and deletes a file only when you ask and confirm.

The Instagram link in **About** opens outside the app, and only if you select it.

| Android permission | Why it's needed |
| --- | --- |
| Videos and music (storage on older versions) | To list and play your files |
| Foreground service for media playback | To keep playing in the background |

## Build from source

### Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) 3.50.3 or later (Dart 3.14.3)
- **Android:** Android Studio or the Android SDK
- **Windows:** Visual Studio with the "Desktop development with C++" workload, and Developer Mode turned on
- **Windows installer (optional):** [Inno Setup 6](https://jrsoftware.org/isinfo.php)

### Get started

```sh
git clone https://github.com/SuBHo086/showbo-video-player.git
cd showbo-video-player
flutter pub get
flutter run
```

### Test

```sh
flutter analyze
flutter test
```

### Release builds

```sh
# Android: needs a signing key, see below
flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm

# Windows
flutter build windows --release
```

To package the Windows build, compile `windows/installer/showbo.iss` with Inno Setup.

### Signing the Android app

Android release builds stop with an error if there is no signing key. Create one outside the repository:

```sh
keytool -genkeypair -v -keystore showbo-release.jks -alias showbo -keyalg RSA -keysize 4096 -validity 10000
```

Then create `android/key.properties`, using forward slashes in the path:

```properties
storeFile=C:/path/to/showbo-release.jks
storePassword=...
keyAlias=showbo
keyPassword=...
```

> [!WARNING]
> Never commit the key or `android/key.properties` (Git already ignores the latter). Keep a backup of both: without the key and its password, existing users can't install updates over their current version.

## Architecture

ShowBo is one Flutter codebase with a small native layer for each platform. Playback uses [libmpv](https://mpv.io) through [media_kit](https://pub.dev/packages/media_kit), behind a `PlaybackEngine` interface so the screens never talk to the player library directly.

| Path | Contents |
| --- | --- |
| `lib/engine/` | Playback interface, its media_kit implementation and subtitle timing |
| `lib/library/` | Media library, search and automatic groups |
| `lib/music/` | Music playback and lyrics |
| `lib/platform/` | Dart side of the native bridge (`showbo/device` channel) |
| `lib/store/` | Settings and history, saved as versioned JSON |
| `lib/ui/` | Screens, shared widgets and design tokens |
| `android/app/src/main/kotlin/` | Android native code (Kotlin) |
| `windows/runner/` | Windows native code (C++) |
| `test/` | Automated tests |

## Contributing

Bug reports and suggestions are welcome in [Issues](https://github.com/SuBHo086/showbo-video-player/issues). For a bug, please include:

- your ShowBo version, from **Settings → About**
- your device and its Android or Windows version
- the steps that cause the problem, and the file format if it involves playback

## License

No license has been chosen yet, so the source code is under its author's copyright by default. Please ask before reusing or redistributing it.

## Credits

Made by **SuBHo** ([@subho.dev_86](https://www.instagram.com/subho.dev_86/)).

Built with [Flutter](https://flutter.dev), [media_kit](https://github.com/media-kit/media-kit) and [mpv](https://mpv.io).
