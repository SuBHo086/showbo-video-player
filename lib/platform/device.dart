import 'dart:io' show Platform;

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
  );

  final int id;
  final String uri;
  final String name;
  final String folder;
  final Duration duration;
  final int size;
  final int width;
  final int height;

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
  static bool get isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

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

  /// The app's private folder for its own saved data.
  static Future<String> filesDir() async => (await _ch.invokeMethod<String>('filesDir'))!;

  /// [kind] is 'video' or 'audio'.
  static Future<bool> hasAccess([String kind = 'video']) async => await _ch.invokeMethod<bool>('hasAccess', {'kind': kind}) ?? false;

  /// Asks for both video and music access in one go; true when at least one was granted.
  static Future<bool> requestAccess() async => await _ch.invokeMethod<bool>('requestAccess') ?? false;

  static Future<List<SongItem>> songs() async {
    final list = await _ch.invokeListMethod<Map<Object?, Object?>>('songs') ?? const [];
    return [for (final m in list) SongItem.fromMap(m)];
  }

  static Future<Uint8List?> art(int songId) => _cached('a$songId', () => _ch.invokeMethod<Uint8List>('art', {'id': songId}));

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

  /// A phone with little memory (Android's own low-RAM flag, or under about 3 GB): heavy effects start off there.
  static Future<bool> isLowEnd() async {
    try {
      return await _ch.invokeMethod<bool>('lowEnd') ?? false;
    } catch (_) {
      return false; // not Android: assume a capable device
    }
  }

  static Future<void> mediaStop() => _ch.invokeMethod('mediaStop');

  /// Sends the app to the background instead of closing it (music keeps playing).
  static Future<void> moveToBack() => _ch.invokeMethod('moveToBack');

  /// Buttons from the notification, lock screen or headset: play, pause, next, prev, stop, seek.
  static void onMediaAction(void Function(String action, Duration position) handle) => _ch.setMethodCallHandler((call) async {
    if (call.arguments case {'action': final String a, 'position': final num p} when call.method == 'mediaAction') {
      handle(a, Duration(milliseconds: p.toInt()));
    }
  });

  static Future<List<VideoItem>> videos() async {
    final list = await _ch.invokeListMethod<Map<Object?, Object?>>('videos') ?? const [];
    return [for (final m in list) VideoItem.fromMap(m)];
  }

  static Future<Uint8List?> thumbnail(int id) => _cached('v$id', () => _ch.invokeMethod<Uint8List>('thumbnail', {'id': id}));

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
