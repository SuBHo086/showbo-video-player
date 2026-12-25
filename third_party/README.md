# Patched packages

Copies of two [media_kit](https://github.com/media-kit/media-kit) packages (MIT, see each `LICENSE`), used through
`dependency_overrides` in `pubspec.yaml`. Only their `windows` folders differ from pub.dev; examples are left out.

| Package | From | Changed |
| --- | --- | --- |
| `media_kit_libs_windows_video` | 1.0.11 | Bundles the official libmpv of 2026-11-23 (mpv 0.42.0, FFmpeg 9.1) in place of the 2023-09-24 one, and no ANGLE |
| `media_kit_video` | 2.0.1 | Draws with libmpv's Direct3D 11 interface (`d3d11_surface_manager.*`) in place of OpenGL through ANGLE. Fixes a crash on opening a video (`video_output.cc`) |

**Why:** the 2023 engine has known security flaws, and pub.dev has no newer one for Windows yet.

**The crash:** Flutter could ask for a picture just after it was registered and before it was stored; `textures_.at()` then threw
on Flutter's thread and ended the app. It now shows nothing for that one frame. media_kit's own 2.0.1 has this fault.

**The timer:** this libmpv switches Windows' fine timer off for the whole program after its short waits, which held every animation to
64 frames a second. `KeepFineTimer` in `windows/runner/main.cpp` prevents it; check the frame rate again when libmpv changes.

**When to remove:** once a media_kit release on pub.dev includes
[media-kit#1481](https://github.com/media-kit/media-kit/pull/1481) (the same change) and looks the picture up without throwing. Then delete this folder and the overrides.
