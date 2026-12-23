<p align="center"><img src="assets/logo.png" width="96" alt="ShowBo logo"></p>

# ShowBo Video Player

A private video and music player for Android and Windows. Free, no ads, no account, and fully offline: the app has no internet permission and sends nothing anywhere.

Made by SuBHo.

## Features

- **Library found for you:** every video and song on the device, by folder, with thumbnails, watched marks and "continue watching".
- **Groups:** your own collections, plus Auto groups that sort series and film sets from their titles.
- **Player:** gestures, audio and subtitle tracks (with a second subtitle), speed, picture and sound tuning, resume, up next, lock.
- **Music:** songs, albums and artists, a 10-band equalizer, lyrics (from the file or a `.lrc` you load), background playback with media controls, and a music visualizer that measures the song itself.
- **Make it yours:** themes, accent colour, panel styles, progress bar styles, skip animations, light effects for slower phones.
- **Large screens:** a sidebar you can arrange, thumbnail grids, a sortable song table, side panels, keyboard and mouse controls.

## Download

Get the Android APK or the Windows installer from [Releases](../../releases).

Windows shows "Windows protected your PC" because the app isn't digitally signed: click **More info → Run anyway**.

## Build it yourself

Needs Flutter 3.50+.

```
flutter pub get
flutter build apk --release --split-per-abi   # Android
flutter build windows --release               # Windows (Visual Studio C++ build tools, Developer Mode on)
```

### Signing the Android app

Release builds need your own key; without it they stop. Make it once, outside this folder, and keep a backup: if the key or its password is lost, existing users can never be updated.

```
keytool -genkeypair -v -keystore showbo-release.jks -alias showbo -keyalg RSA -keysize 4096 -validity 10000
```

Then create `android/key.properties` (Git ignores it), with forward slashes in the path:

```
storeFile=C:/path/to/showbo-release.jks
storePassword=...
keyAlias=showbo
keyPassword=...
```

The Windows installer is built from `windows/installer/showbo.iss` with [Inno Setup 6](https://jrsoftware.org/isinfo.php).

## How it's built

- Flutter and Dart for the interface, one codebase for every platform.
- Playback by [libmpv](https://mpv.io) through [media_kit](https://pub.dev/packages/media_kit), behind a `PlaybackEngine` interface.
- A small native bridge per platform (`showbo/device` channel): Kotlin on Android (`android/app/src/main/kotlin`), C++ on Windows (`windows/runner/device_channel.cpp`).
- Settings saved as versioned JSON on the device.
