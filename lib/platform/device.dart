import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A video found in the phone's media index. Never modified by the app.
@immutable
class VideoItem {
  const VideoItem({
    required this.id,
    required this.uri,
    required this.name,
    required this.folder,
    required this.duration,
    required this.size,
    required this.width,
    required this.height,
    this.modified,
  });

  factory VideoItem.fromMap(Map<Object?, Object?> m) => VideoItem(
    id: (m['id'] as num).toInt(),
    uri: m['uri'] as String,
    name: (m['name'] as String?) ?? 'Video',
    folder: (m['folder'] as String?) ?? 'Other',
    duration: Duration(milliseconds: (m['durationMs'] as num?)?.toInt() ?? 0),
    size: (m['size'] as num?)?.toInt() ?? 0,
    width: (m['width'] as num?)?.toInt() ?? 0,
    height: (m['height'] as num?)?.toInt() ?? 0,
    modified: switch ((m['modified'] as num?)?.toInt() ?? 0) {
      > 0 && final s => DateTime.fromMillisecondsSinceEpoch(s * 1000),
      _ => null,
    },
  );

  final int id;
  final String uri;
  final String name;
  final String folder;
  final Duration duration;
  final int size;
  final int width;
  final int height;
  final DateTime? modified; // when the file last changed

  /// "1080p", "4K"… from the shorter side, so portrait clips read the same as landscape ones.
  String? get quality {
    final s = width < height ? width : height;
    if (s <= 0) return null;
    if (s >= 2160) return '4K';
    return '${s}p';
  }
}

/// A song from the device's music index.
@immutable
class SongItem {
  const SongItem({
    required this.id,
    required this.uri,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumId,
    required this.duration,
    required this.size,
  });

  factory SongItem.fromMap(Map<Object?, Object?> m) {
    String clean(Object? v, String fallback) => v is String && v.isNotEmpty && v != '<unknown>' ? v : fallback;
    return SongItem(
      id: (m['id'] as num).toInt(),
      uri: m['uri'] as String,
      title: clean(m['title'], 'Untitled'),
      artist: clean(m['artist'], 'Unknown artist'),
      album: clean(m['album'], 'Unknown album'),
      albumId: (m['albumId'] as num?)?.toInt() ?? 0,
      duration: Duration(milliseconds: (m['durationMs'] as num?)?.toInt() ?? 0),
      size: (m['size'] as num?)?.toInt() ?? 0,
    );
  }

  final int id;
  final String uri;
  final String title;
  final String artist;
  final String album;
  final int albumId;
  final Duration duration;
  final int size;
}

/// A file another app (or Explorer) asked ShowBo to open.
@immutable
class OpenedFile {
  const OpenedFile(this.uri, this.name, {required this.audio});
  factory OpenedFile.fromMap(Map<Object?, Object?> m) {
    final name = (m['name'] as String?) ?? 'Video';
    final type = (m['type'] as String?) ?? '';
    const songs = {'mp3', 'flac', 'm4a', 'aac', 'ogg', 'oga', 'opus', 'wav', 'wma', 'aif', 'aiff', 'ape', 'wv'};
    final audio = type.startsWith('audio/') || (type.isEmpty && songs.contains(name.split('.').last.toLowerCase()));
    return OpenedFile(m['uri'] as String, name, audio: audio);
  }
  final String uri;
  final String name;
  final bool audio;
  bool get subtitle => const {'srt', 'vtt', 'ass', 'ssa'}.contains(name.split('.').last.toLowerCase());
}

/// How loud each frequency band is over time, measured from the song itself on the device.
@immutable
class SpectrumData {
  const SpectrumData(this.fps, this.bands, this.data);
  final int fps;
  final int bands;
  final Uint8List data; // frames × bands, 0–255

  int get frames => data.length ~/ bands;

  /// Band levels 0–1 at [t]; silence past the end.
  void at(Duration t, List<double> into) {
    final f = (t.inMicroseconds * fps / 1e6).floor();
    for (var b = 0; b < bands && b < into.length; b++) {
      into[b] = f >= 0 && f < frames ? data[f * bands + b] / 255 : 0;
    }
  }
}

/// Bridge to the device ("showbo/device"): MainActivity.kt on Android, windows/runner/device_channel.cpp on Windows.
class Device {
  /// A computer with a mouse and keyboard rather than a phone.
  @visibleForTesting
  static bool? pretendDesktop; // tests run on a PC; this lets them draw the phone screens
  static bool get isDesktop => pretendDesktop ?? (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether the screen brightness can be changed here (many separate monitors can't). Phones always can.
  static Future<bool> brightnessSupported() async {
    try {
      return await _ch.invokeMethod<bool>('brightnessSupported') ?? true;
    } on MissingPluginException {
      return true; // Android doesn't need to ask
    }
  }

  /// Desktop only: fills the whole screen with the window, or puts it back.
  static Future<void> setFullscreen(bool on) => _ch.invokeMethod('setFullscreen', {'value': on});
  static Future<bool> isFullscreen() async => await _ch.invokeMethod<bool>('isFullscreen') ?? false;

  static const _ch = MethodChannel('showbo/device');
  static final _thumbs = <String, Future<Uint8List?>>{}; // insertion-ordered: oldest first
  static const _thumbLimit = 300; // ~15 KB each

  /// Android only: up to [length] bytes of a content:// file from [at], or null if it can't be read.
  static Future<Uint8List?> readBytes(String uri, int at, int length) async {
    try {
      return await _ch.invokeMethod<Uint8List>('readBytes', {'uri': uri, 'at': at, 'length': length});
    } on MissingPluginException {
      return null;
    }
  }

  /// The app's private folder for its own saved data.
  static Future<String> filesDir() async => (await _ch.invokeMethod<String>('filesDir'))!;

  /// [kind] is 'video' or 'audio'.
  static Future<bool> hasAccess([String kind = 'video']) async => await _ch.invokeMethod<bool>('hasAccess', {'kind': kind}) ?? false;

  /// Asks for both video and music access in one go; true when at least one was granted.
  /// Asks for one kind ('video' or 'audio'): 'granted', 'denied', or 'blocked' (refused twice; only the app's settings page can allow it now).
  static Future<String> requestAccess(String kind) async => await _ch.invokeMethod<String>('requestAccess', {'kind': kind}) ?? 'denied';

  /// Opens an https link in the user's own browser (ShowBo never goes online itself); false if nothing could open it.
  static Future<bool> openUrl(String url) async => await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;

  /// Saves a picture where the gallery or Pictures folder shows it, with no questions asked. Returns where it went
  /// ('Pictures/ShowBo'), or null if that didn't work (then the caller asks the user where to put it).
  static Future<String?> savePicture(String name, Uint8List bytes, {required bool jpeg}) async {
    try {
      if (isDesktop) {
        final dir = await _ch.invokeMethod<String>('picturesDir');
        if (dir == null) return null;
        await File('$dir\\$name').writeAsBytes(bytes);
        return dir;
      }
      final ok = await _ch.invokeMethod<bool>('savePicture', {'name': name, 'bytes': bytes, 'mime': jpeg ? 'image/jpeg' : 'image/png'}) ?? false;
      return ok ? 'Pictures/ShowBo' : null;
    } catch (_) {
      return null;
    }
  }

  /// Android's settings page for ShowBo, where blocked permissions can still be allowed.
  static Future<void> openAppSettings() => _ch.invokeMethod('openAppSettings');

  static Future<List<SongItem>> songs() async {
    final list = await _ch.invokeListMethod<Map<Object?, Object?>>('songs') ?? const [];
    return [for (final m in list) SongItem.fromMap(m)];
  }

  static Future<Uint8List?> art(int songId, [String? uri]) => _cached('a$songId', () => _ch.invokeMethod<Uint8List>('art', {'id': songId, 'uri': uri}));

  static final _spectra = <String, Future<SpectrumData?>>{};

  /// Analyses a song for the visualizer (a few seconds for a typical track). Null if it can't be read.
  static Future<SpectrumData?> spectrum(String uri) {
    final hit = _spectra.remove(uri);
    if (hit != null) return _spectra[uri] = hit;
    if (_spectra.length >= 6) _spectra.remove(_spectra.keys.first);
    return _spectra[uri] = _ch.invokeMapMethod<String, Object?>('spectrum', {'uri': uri}).then((m) {
      if (m == null) {
        _spectra.remove(uri); // a later try may succeed (e.g. after a newer request cancelled this one)
        return null;
      }
      return SpectrumData((m['fps'] as num).toInt(), (m['bands'] as num).toInt(), m['data'] as Uint8List);
    });
  }

  /// Shows or updates the music notification and lock-screen controls (starts background playback).
  static Future<void> mediaUpdate({required SongItem song, required bool playing, required Duration position}) => _ch.invokeMethod('mediaUpdate', {
    'title': song.title,
    'artist': song.artist,
    'songId': song.id,
    'playing': playing,
    'positionMs': position.inMilliseconds,
    'durationMs': song.duration.inMilliseconds,
  });

  /// Why ShowBo's last few runs ended, newest first, as Android recorded it. Null where the system doesn't keep this
  /// (Android 10 and older, Windows).
  static Future<List<String>?> lastExits() async {
    try {
      final list = await _ch.invokeListMethod<Map<Object?, Object?>>('lastExits');
      return list?.map(describeExit).toList();
    } catch (_) {
      return null;
    }
  }

  /// One line per ended run: when, why, memory in use, and Android's own note.
  static String describeExit(Map<Object?, Object?> m) {
    const reasons = {
      1: 'closed normally',
      2: 'stopped by a signal',
      3: 'ran out of memory (Android closed it)',
      4: 'crashed (app code)',
      5: 'crashed (video engine / native code)',
      6: 'froze and stopped answering (ANR)',
      7: 'failed to start',
      8: 'closed after a permission change',
      9: 'used too many resources',
      10: 'closed by the user',
      11: 'force-stopped by the user',
      12: 'closed because something it depends on stopped',
      13: 'closed for another reason',
      14: 'frozen by the phone',
      15: 'closed by a package change',
      16: 'closed by a package update',
    };
    final when = DateTime.fromMillisecondsSinceEpoch((m['time'] as num?)?.toInt() ?? 0);
    final mb = ((m['rssKb'] as num?) ?? 0) / 1024;
    final desc = (m['description'] as String?) ?? '';
    final trace = m['trace'] as String?;
    return [
      '${when.toString().substring(0, 19)}  ${reasons[m['reason']] ?? 'reason ${m['reason']}'}',
      if (mb > 0) 'memory in use: ${mb.round()} MB',
      if (desc.isNotEmpty) desc,
      ?trace,
    ].join('\n');
  }

  /// A phone with little memory (Android's own low-RAM flag, or under about 3 GB): heavy effects start off there.
  static Future<bool> isLowEnd() async {
    try {
      return await _ch.invokeMethod<bool>('lowEnd') ?? false;
    } catch (_) {
      return false; // not Android: assume a capable device
    }
  }

  /// The same notification and headset buttons for a video that is playing (no cover picture).
  static Future<void> mediaUpdateVideo({required String title, required bool playing, required Duration position, required Duration duration}) =>
      _ch.invokeMethod('mediaUpdate', {
        'title': title,
        'artist': '',
        'songId': -1,
        'playing': playing,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
      });

  static Future<void> mediaStop() => _ch.invokeMethod('mediaStop');

  /// Sends the app to the background instead of closing it (music keeps playing).
  static Future<void> moveToBack() => _ch.invokeMethod('moveToBack');

  /// Buttons from the notification, lock screen or headset: play, pause, next, prev, stop, seek.
  static void onMediaAction(void Function(String action, Duration position) handle) {
    _onMedia = handle;
    _listen();
  }

  /// A video or song opened from outside while the app runs (Android "Open with", or a second double-click in Explorer).
  static void onOpened(void Function(OpenedFile file) handle) {
    _onOpened = handle;
    _listen();
  }

  /// Who gets the headset and notification buttons now. The video player takes them while it is open and gives them back.
  static void Function(String, Duration)? get mediaHandler => _onMedia;
  static set mediaHandler(void Function(String, Duration)? h) {
    _onMedia = h;
    _listen();
  }

  static void Function(String, Duration)? _onMedia;
  static void Function(OpenedFile)? _onOpened;

  /// The open player takes subtitle files dropped on the window; null while none is open.
  static void Function(OpenedFile file)? onSubtitle;
  static void _listen() => _ch.setMethodCallHandler((call) async {
    switch (call.arguments) {
      case {'action': final String a, 'position': final num p} when call.method == 'mediaAction':
        _onMedia?.call(a, Duration(milliseconds: p.toInt()));
      case final Map<Object?, Object?> m when call.method == 'opened':
        _onOpened?.call(OpenedFile.fromMap(m));
      case {'on': final bool on} when call.method == 'pip':
        _onPip?.call(on);
    }
  });

  /// The command line the app started with (Windows passes a double-clicked file here).
  static List<String> launchArgs = const [];

  /// The file the app was started to open, once; null for a normal start.
  static Future<OpenedFile?> takeOpened() async {
    if (isDesktop) {
      final path = launchArgs.where((a) => !a.startsWith('-')).firstOrNull;
      launchArgs = const [];
      if (path != null && File(path).existsSync()) {
        return OpenedFile.fromMap({'uri': Uri.file(path).toString(), 'name': path.split(RegExp(r'[\\/]')).last, 'type': ''});
      }
      // else: maybe a file double-clicked while the app was still starting, kept by the window for us
    }
    final m = await _ch.invokeMapMethod<Object?, Object?>('takeOpened');
    return m == null ? null : OpenedFile.fromMap(m);
  }

  /// A small JPEG of the video near [at] for the seek preview; null if the system can't read this file.
  static Future<Uint8List?> frameAt(String uri, Duration at) async {
    try {
      return await _ch.invokeMethod<Uint8List>('frameAt', {'uri': uri, 'ms': at.inMilliseconds});
    } on PlatformException {
      return null;
    }
  }

  /// Lets go of the video the seek preview was reading.
  static Future<void> endPreview() async {
    if (!isDesktop) await _ch.invokeMethod('endPreview');
  }

  /// The whole soundtrack of a film measured like a song (up to 4 hours), for subtitle auto sync. Not cached.
  static Future<SpectrumData?> soundtrack(String uri) async {
    final m = await _ch.invokeMapMethod<String, Object?>('spectrum', {'uri': uri, 'long': true});
    return m == null ? null : SpectrumData((m['fps'] as num).toInt(), (m['bands'] as num).toInt(), m['data'] as Uint8List);
  }

  // ---- small window, sharing, file details

  /// Phones: called when the picture-in-picture window opens or closes.
  static void Function(bool on)? _onPip;
  static set onPip(void Function(bool)? f) {
    _onPip = f;
    _listen();
  }

  /// Phones: shrinks the video to the system's small window. False if the phone doesn't allow it.
  static Future<bool> enterPip(double shape) async => await _ch.invokeMethod<bool>('enterPip', {'shape': shape}) ?? false;

  /// Phones: whether leaving the app shrinks it to the small window by itself.
  static Future<void> setPipOnLeave(bool on) async {
    try {
      await _ch.invokeMethod('pipOnLeave', {'value': on});
    } on MissingPluginException {
      return; // tests
    }
  }

  /// Computers: a small window that stays above the others, or back to the window as it was.
  static Future<void> setMini(bool on, [double shape = 16 / 9]) => _ch.invokeMethod('setMini', {'value': on, 'shape': shape});

  /// The system's own share window for these files.
  static Future<bool> share(List<String> uris) async => await _ch.invokeMethod<bool>('share', {'uris': uris}) ?? false;

  /// Computers: opens the file's folder with the file selected.
  static Future<void> showInFolder(String uri) => _ch.invokeMethod('showInFolder', {'uri': uri});

  /// Where the file is and when it last changed; empty if the system won't say.
  static Future<({String path, DateTime? modified})> whereIs(String uri) async {
    if (isDesktop) {
      final path = Uri.parse(uri).toFilePath();
      final at = await File(path).lastModified().then<DateTime?>((t) => t).catchError((_) => null);
      return (path: path, modified: at);
    }
    final m = await _ch.invokeMapMethod<String, Object?>('whereIs', {'uri': uri}) ?? const {};
    final at = (m['modified'] as num?)?.toInt() ?? 0;
    return (path: m['path'] as String? ?? '', modified: at > 0 ? DateTime.fromMillisecondsSinceEpoch(at * 1000) : null);
  }

  /// Phones: subtitle files named like the video in its folder, best match first. Android lets ShowBo see them only in folders
  /// the user allowed with [allowSubtitleFolder] (Android 9 and older: anywhere).
  static Future<List<(String, Uint8List)>> subtitlesBeside(String uri) async {
    try {
      final l = await _ch.invokeListMethod<Map<Object?, Object?>>('subtitlesBeside', {'uri': uri}) ?? const [];
      return [for (final m in l) (m['name'] as String, m['bytes'] as Uint8List)];
    } catch (_) {
      return const [];
    }
  }

  /// Phones: asks for a folder whose subtitle files may be read. Returns the folders allowed so far.
  static Future<List<String>> allowSubtitleFolder() async => await _ch.invokeListMethod<String>('allowSubtitleFolder') ?? const [];
  static Future<List<String>> subtitleFolders() async => await _ch.invokeListMethod<String>('subtitleFolders') ?? const [];
  static Future<void> forgetSubtitleFolder(String name) => _ch.invokeMethod('forgetSubtitleFolder', {'name': name});

  /// Asks for the device's own screen lock (PIN, fingerprint, Windows Hello): 'ok', 'no', or 'none' if it has none.
  static Future<String> confirmOwner(String why) async => await _ch.invokeMethod<String>('confirmOwner', {'why': why}) ?? 'no';

  static Future<List<VideoItem>> videos() async {
    final list = await _ch.invokeListMethod<Map<Object?, Object?>>('videos') ?? const [];
    return [for (final m in list) VideoItem.fromMap(m)];
  }

  static Future<Uint8List?> thumbnail(int id, [String? uri]) => _cached('v$id', () => _ch.invokeMethod<Uint8List>('thumbnail', {'id': id, 'uri': uri}));

  /// Desktop: every video and song in one search of the drives. [quick]: names, sizes and dates only. Files in
  /// [known] (the saved library) keep their details when unchanged, so only new files are read.
  static Future<({List<Map<Object?, Object?>> videos, List<Map<Object?, Object?>> songs})> library({bool quick = false, List<Object?> known = const []}) async {
    final m = await _ch.invokeMapMethod<String, Object?>('library', {'quick': quick, 'known': known}) ?? const {};
    List<Map<Object?, Object?>> list(Object? v) => [for (final e in (v as List?) ?? const []) (e as Map).cast<Object?, Object?>()];
    return (videos: list(m['videos']), songs: list(m['songs']));
  }

  static Future<Uint8List?> _cached(String key, Future<Uint8List?> Function() load) {
    final hit = _thumbs.remove(key);
    if (hit != null) return _thumbs[key] = hit; // move to the end: most recently used
    if (_thumbs.length >= _thumbLimit) _thumbs.remove(_thumbs.keys.first);
    return _thumbs[key] = load();
  }

  /// Deletes the user's chosen videos. Android 11+ moves them to the system trash (restorable 30 days) after its own prompt.
  /// Returns false if the user declined or the system refused.
  static Future<bool> delete(List<String> uris) async => await _ch.invokeMethod<bool>('delete', {'uris': uris}) ?? false;

  /// Whether [delete] moves to a restorable trash (Android 11+) rather than deleting permanently.
  static Future<bool> deleteIsTrash() async => await _ch.invokeMethod<bool>('deleteIsTrash') ?? false;

  /// 0–1, or null to follow the phone's own brightness.
  static Future<void> setBrightness(double? v) => _ch.invokeMethod('setBrightness', {'value': v ?? -1.0});

  /// The window's brightness override, or null when it follows the phone.
  static Future<double?> brightness() async {
    final v = await _ch.invokeMethod<double>('getBrightness');
    return v == null || v < 0 ? null : v;
  }

  /// Phone media volume, 0–1.
  static Future<double> volume() async => await _ch.invokeMethod<double>('getVolume') ?? 0;
  static Future<void> setVolume(double v) => _ch.invokeMethod('setVolume', {'value': v});
}
