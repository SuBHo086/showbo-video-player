import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../engine/playback_engine.dart' show DecodeMode;
import '../platform/device.dart';

enum VideoOrientation { auto, landscape, portrait, phone }

enum DarkStyle { plum, oled, contrast }

/// Page backgrounds of the plum dark style.
/// Doodle pattern drawn faintly over the page background.
enum Doodle { off, media, shapes }

enum Backdrop { plum, sunset, ocean, forest, violet, slate, flat }

enum ProgressStyle { straight, curved }

enum ControlsPosition { bottom, top }

/// Where the play controls sit: classic one row, floating above the panel, stacked in their own row, or in the centre of the picture.
enum BarLayout { classic, floating, stacked, centre, video }

/// What the panels over the picture are made of.
enum PanelLook { glass, solid, clear, dark, darkSolid, frosted }

enum Motion { smooth, reduced }

enum TimeDisplay { total, remaining }

enum VideoFit { fit, fill, stretch }

enum SkipAnimation { ripple, simple, arrows, pulse, off }

enum VisualizerStyle { glow, ember, wave, nebula, fluid, aurora, flare, drift, echo, off }

enum CoverShape { circle, cd, rounded }

enum MusicBackdrop { glow, black, cover, blurred, animated, colours, theme, none, picture }

enum LoopMode { off, all, one }

enum TileSize { small, medium, large }

/// One saved option: its key, default, and how to read it back safely from JSON.
abstract class Setting<T> {
  const Setting(this.key, this.fallback);
  final String key;
  final T fallback;
  T? decode(Object? raw);
  Object? encode(Object v) => v is Enum ? v.name : v;
}

class BoolSetting extends Setting<bool> {
  const BoolSetting(super.key, super.fallback);
  @override
  bool? decode(Object? raw) => raw is bool ? raw : null;
}

class IntSetting extends Setting<int> {
  const IntSetting(super.key, super.fallback, this.min, this.max);
  final int min, max;
  @override
  int? decode(Object? raw) => raw is int && raw >= min && raw <= max ? raw : null;
}

class NumSetting extends Setting<double> {
  const NumSetting(super.key, super.fallback, this.min, this.max);
  final double min, max;
  @override
  double? decode(Object? raw) => raw is num && raw >= min && raw <= max ? raw.toDouble() : null;
}

/// Fonts the device itself provides, so nothing is downloaded or bundled: (name, Android family, Windows family).
enum SubtitleFont {
  standard('Default', null, null),
  serif('Serif', 'serif', 'Georgia'),
  mono('Monospace', 'monospace', 'Consolas'),
  condensed('Condensed', 'sans-serif-condensed', 'Arial Narrow'),
  casual('Casual', 'casual', 'Comic Sans MS'),
  handwriting('Handwriting', 'cursive', 'Segoe Script');

  const SubtitleFont(this.label, this.android, this.windows);
  final String label;
  final String? android, windows;
  String? get family => Platform.isWindows ? windows : android;
}

class EnumSetting<E extends Enum> extends Setting<E> {
  const EnumSetting(super.key, super.fallback, this.values);
  final List<E> values;
  @override
  E? decode(Object? raw) => values.where((v) => v.name == raw).firstOrNull;
}

class StringSetting extends Setting<String> {
  const StringSetting(super.key, super.fallback);
  @override
  String? decode(Object? raw) => raw is String && raw.length <= 200 ? raw : null;
}

class BandsSetting extends Setting<List<double>> {
  const BandsSetting(super.key, super.fallback);
  @override
  List<double>? decode(Object? raw) {
    if (raw is! List || raw.length != fallback.length) return null;
    final v = [
      for (final x in raw)
        if (x is num && x >= -12 && x <= 12) x.toDouble(),
    ];
    return v.length == fallback.length ? v : null;
  }
}

/// Every option the app saves. Same list on every platform.
abstract final class S {
  // Look & feel
  static const themeMode = EnumSetting('themeMode', ThemeMode.system, ThemeMode.values);
  static const darkStyle = EnumSetting('darkStyle', DarkStyle.plum, DarkStyle.values);
  static const backdrop = EnumSetting('backdrop', Backdrop.plum, Backdrop.values);
  static const backdropAngle = NumSetting('backdropAngle', 180, 0, 360); // degrees, CSS style: 180 runs top to bottom
  static const backdropGlow = NumSetting('backdropGlow', 0.16, 0, 0.4);
  static const doodle = EnumSetting('doodle', Doodle.off, Doodle.values);
  static const doodleStrength = NumSetting('doodleStrength', 0.08, 0.02, 0.25);
  static const accent = IntSetting('accent', 0xFFF16447, 0xFF000000, 0xFFFFFFFF);
  static const glass = NumSetting('glass', 0.78, 0.3, 1.0);
  static const blur = BoolSetting('blur', true);
  static const panelLook = EnumSetting('panelLook', PanelLook.glass, PanelLook.values);
  static const radius = NumSetting('radius', 18, 0, 28);
  static const iconSize = NumSetting('iconSize', 24, 20, 32);
  static const uiScale = NumSetting('uiScale', 1, 0.85, 1.3);
  static const timeline = NumSetting('timeline', 4, 2, 10);
  static const progressStyle = EnumSetting('progressStyle', ProgressStyle.straight, ProgressStyle.values);
  static const controlsPosition = EnumSetting('controlsPosition', ControlsPosition.bottom, ControlsPosition.values);
  static const barLayout = EnumSetting('barLayout', BarLayout.floating, BarLayout.values);
  static const autoHide = IntSetting('autoHide', 3, 0, 10); // seconds, 0 = never
  static const motion = EnumSetting('motion', Motion.smooth, Motion.values);
  static const sideSliders = BoolSetting('sideSliders', true);
  static const volumeBoost = BoolSetting('volumeBoost', true);
  static const volumeGain = NumSetting('volumeGain', 1, 1, 2); // the last loudness above 100%, kept for the next video
  static const screenshotAsk = BoolSetting('screenshotAsk', false);
  static const screenshotJpeg = BoolSetting('screenshotJpeg', false);
  static const timeDisplay = EnumSetting('timeDisplay', TimeDisplay.total, TimeDisplay.values);
  static const skipAnimation = EnumSetting('skipAnimation', SkipAnimation.ripple, SkipAnimation.values);

  // Playback
  static const resume = BoolSetting('resume', true);
  static const history = BoolSetting('history', true);
  static const autoplayNext = BoolSetting('autoplayNext', true);
  static const skipSeconds = IntSetting('skipSeconds', 10, 5, 60);
  // Developer settings: hidden until the version number in About is tapped 7 times.
  static const devMode = BoolSetting('devMode', false);
  static const devStats = BoolSetting('devStats', false);
  static const devDecoding = EnumSetting('devDecoding', DecodeMode.auto, DecodeMode.values);
  static const devReadAhead = NumSetting('devReadAhead', 32, 8, 256); // MB of the file read ahead
  static const devSpareFrames = IntSetting('devSpareFrames', 0, 0, 8); // 0 = the engine's own number
  static const devVerboseLog = BoolSetting('devVerboseLog', false); // read when the app starts

  static const defaultSpeed = NumSetting('defaultSpeed', 1, 0.25, 4);
  static const holdSpeed = NumSetting('holdSpeed', 2, 1.25, 4); // playing speed while the right side of the screen is held
  static const askDeleteWhenDone = BoolSetting('askDeleteWhenDone', false);

  // Screen
  static const orientation = EnumSetting('orientation', VideoOrientation.auto, VideoOrientation.values);
  static const gestures = BoolSetting('gestures', true);

  // Subtitles
  static const subtitleScale = NumSetting('subtitleScale', 1, 0.5, 3);
  static const subtitleColor = IntSetting('subtitleColor', 0xFFFFFFFF, 0xFF000000, 0xFFFFFFFF);
  static const subtitleBg = NumSetting('subtitleBg', 0.55, 0, 1);
  static const subtitleBold = BoolSetting('subtitleBold', false);
  static const subtitleFont = EnumSetting('subtitleFont', SubtitleFont.standard, SubtitleFont.values);
  static const subtitleLift = NumSetting('subtitleLift', 4, 0, 85); // % of screen height; the player's drag changes it too

  // Sound (shared by video and music). Only filters the bundled engine actually contains are used.
  static const eqOn = BoolSetting('eqOn', true);
  static const eq = BandsSetting('eq10', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
  static const preamp = NumSetting('preamp', 0, -12, 12);
  static const bassBoost = NumSetting('bassBoost', 0, 0, 12);
  static const trebleBoost = NumSetting('trebleBoost', 0, 0, 12);
  static const balance = NumSetting('balance', 0, -1, 1);
  static const stereoWidth = NumSetting('stereoWidth', 0, 0, 1);
  static const mono = BoolSetting('mono', false);
  static const antiClip = BoolSetting('antiClip', true);

  // Music
  static const visualizer = EnumSetting('visualizer', VisualizerStyle.glow, VisualizerStyle.values);
  static const visualizerAccent = BoolSetting('visualizerAccent', false); // paint every style in the accent colour
  static const coverShape = EnumSetting('coverShape', CoverShape.circle, CoverShape.values);
  static const musicBackdrop = EnumSetting('musicBackdrop', MusicBackdrop.glow, MusicBackdrop.values);
  static const musicBackdropPicture = StringSetting('musicBackdropPicture', ''); // a copy of the picture the user chose, kept in the app's own folder
  static const visualizerIntensity = NumSetting('visualizerIntensity', 1, 0.4, 2);
  static const lightEffects = BoolSetting('lightEffects', false); // set on first run for low-memory phones
  static const repeat = EnumSetting('repeat', LoopMode.off, LoopMode.values);
  static const shuffle = BoolSetting('shuffle', false);

  // Picture
  static const brightness = IntSetting('brightness', 0, -100, 100);
  static const contrast = IntSetting('contrast', 0, -100, 100);
  static const saturation = IntSetting('saturation', 0, -100, 100);
  static const gamma = IntSetting('gamma', 0, -100, 100);
  static const hue = IntSetting('hue', 0, -100, 100);
  static const fit = EnumSetting('fit', VideoFit.fit, VideoFit.values);

  // Large screens (computer, tablet): the sidebar and grid the user can arrange
  static const deskSidebarRight = BoolSetting('deskSidebarRight', false);
  static const deskCompact = BoolSetting('deskCompact', false); // icons only
  static const deskSections = StringSetting('deskSections', 'home,folders,videos,music,groups'); // shown, in this order
  static const deskTile = EnumSetting('deskTile', TileSize.medium, TileSize.values);

  static const List<Setting<Object>> all = [
    themeMode,
    darkStyle,
    backdrop,
    backdropAngle,
    backdropGlow,
    doodle,
    doodleStrength,
    accent,
    glass,
    blur,
    panelLook,
    radius,
    iconSize,
    uiScale,
    timeline,
    progressStyle,
    controlsPosition,
    barLayout,
    autoHide,
    motion,
    sideSliders,
    volumeBoost,
    volumeGain,
    screenshotAsk,
    screenshotJpeg,
    timeDisplay,
    skipAnimation,
    resume,
    history,
    autoplayNext,
    skipSeconds,
    defaultSpeed,
    holdSpeed,
    devMode,
    devStats,
    devDecoding,
    devReadAhead,
    devSpareFrames,
    devVerboseLog,
    askDeleteWhenDone,
    orientation,
    gestures,
    subtitleScale,
    subtitleColor,
    subtitleBg,
    subtitleBold,
    subtitleFont,
    subtitleLift,
    eqOn,
    eq,
    preamp,
    bassBoost,
    trebleBoost,
    balance,
    stereoWidth,
    mono,
    antiClip,
    visualizer,
    visualizerAccent,
    visualizerIntensity,
    coverShape,
    musicBackdrop,
    musicBackdropPicture,
    lightEffects,
    repeat,
    shuffle,
    brightness,
    contrast,
    saturation,
    gamma,
    hue,
    fit,
    deskSidebarRight,
    deskCompact,
    deskSections,
    deskTile,
  ];
  static const List<Setting<Object>> desktop = [deskSidebarRight, deskCompact, deskSections, deskTile];
  static const List<Setting<Object>> look = [
    darkStyle,
    backdrop,
    backdropAngle,
    backdropGlow,
    doodle,
    doodleStrength,
    accent,
    glass,
    blur,
    panelLook,
    radius,
    iconSize,
    uiScale,
    timeline,
    progressStyle,
    controlsPosition,
    barLayout,
    autoHide,
    motion,
    sideSliders,
    volumeBoost,
    volumeGain,
    screenshotAsk,
    screenshotJpeg,
    timeDisplay,
    skipAnimation,
  ];
  static const List<Setting<Object>> picture = [brightness, contrast, saturation, gamma, hue, fit];
  static const List<Setting<Object>> sound = [eqOn, eq, preamp, bassBoost, trebleBoost, balance, stereoWidth, mono, antiClip];
}

/// A user-made group of videos, e.g. "Movies to finish".
class VideoGroup {
  VideoGroup({required this.id, required this.name, List<String>? uris}) : uris = uris ?? [];
  final String id;
  String name;
  final List<String> uris; // order = order added
}

/// Settings, watch positions, watched marks and groups, saved as versioned JSON in the app's private folder.
/// Nothing here leaves the device (no internet permission, Android backup off).
class AppStore extends ChangeNotifier {
  AppStore._(this._file);

  static const _version = 3;

  /// Every setting is saved, touched or not, so files from before version 3 all say "off" for 200% volume, then the default.
  /// That "off" is skipped, once, so the new default reaches everyone.
  static bool _outdated(Setting<Object> s, Object? version) => s == S.volumeBoost && (version is! int || version < 3);
  final File? _file; // null in tests: memory only

  final Map<String, Object> _values = {};
  final Map<String, int> _positions = {}; // uri -> ms
  final Map<String, int> _lastPlayed = {}; // uri -> epoch ms
  final Set<String> _watched = {};
  final Map<String, Map<String, Object>> _choices = {}; // uri -> speed, tracks and sync picked while watching it
  final List<VideoGroup> groups = [];

  /// The user's own equalizer presets, by name.
  final Map<String, List<double>> eqPresets = {};

  /// Lyrics the user loaded from a file, by song address.
  final Map<String, String> lyrics = {};

  static Future<AppStore> load() async {
    final s = AppStore._(File('${await Device.filesDir()}${Platform.pathSeparator}showbo.json'));
    try {
      if (await s._file!.exists()) s._read(jsonDecode(await s._file.readAsString()));
    } catch (_) {
      // A damaged file must never stop the app from opening; start with defaults and keep a copy to inspect.
      await s._file!.copy('${s._file.path}.damaged').catchError((_) => s._file);
    }
    return s;
  }

  @visibleForTesting
  factory AppStore.memory([Object? json]) => AppStore._(null).._read(json);

  T get<T extends Object>(Setting<T> s) => (_values[s.key] as T?) ?? s.fallback;
  bool isSet(Setting<Object> s) => _values.containsKey(s.key);

  /// Every value goes through the same check as loading, so a wrong type or out-of-range value is ignored, never stored.
  void set<T extends Object>(Setting<T> s, T v) {
    final ok = s.decode(s.encode(v));
    if (ok != null) update(() => _values[s.key] = ok);
  }

  /// Every setting and the saved equalizer presets as text, to keep or move to another device. No videos, history or groups.
  String exportSettings() => const JsonEncoder.withIndent('  ').convert({
    'showbo': 'settings',
    'version': _version,
    'settings': {for (final s in S.all) s.key: s.encode(get(s))},
    'eqPresets': eqPresets,
  });

  /// Reads text made by [exportSettings]. Anything that is not a valid value is skipped. Returns how many settings were applied,
  /// or null if the text is not a ShowBo settings backup.
  int? importSettings(String text) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (j is! Map || j['showbo'] != 'settings' || j['settings'] is! Map) return null;
    final st = j['settings'] as Map, presets = j['eqPresets'];
    var n = 0;
    update(() {
      for (final s in S.all) {
        final v = _outdated(s, j is Map ? j['version'] : null) ? null : s.decode(st[s.key]);
        if (v != null) {
          _values[s.key] = v;
          n++;
        }
      }
      if (presets is Map) {
        for (final e in presets.entries) {
          final v = S.eq.decode(e.value);
          if (e.key is String && v != null) eqPresets[e.key as String] = v;
        }
      }
    });
    return n;
  }

  void reset(List<Setting<Object>> settings) => update(() {
    for (final s in settings) {
      _values.remove(s.key);
    }
  });

  void _read(Object? j) {
    if (j is! Map) return;
    if (j['settings'] case final Map st) {
      for (final s in S.all) {
        final v = _outdated(s, j['version']) ? null : s.decode(st[s.key]);
        if (v != null) _values[s.key] = v;
      }
    }
    void ints(Object? m, Map<String, int> into) {
      if (m is! Map) return;
      for (final e in m.entries) {
        if (e.key is String && e.value is int) into[e.key as String] = e.value as int;
      }
    }

    ints(j['positions'], _positions);
    ints(j['lastPlayed'], _lastPlayed);
    if (j['watched'] case final List w) _watched.addAll(w.whereType<String>());
    if (j['choices'] case final Map m) {
      for (final MapEntry(key: uri, value: c) in m.entries) {
        if (uri is! String || c is! Map) continue;
        _choices[uri] = {
          if (S.defaultSpeed.decode(c['speed']) case final double v) 'speed': v,
          for (final k in const ['audio', 'sub', 'sub2'])
            if (c[k] case final String v) k: v,
          for (final k in const ['audioMs', 'subMs'])
            if (c[k] case final int v) k: v,
        };
      }
    }
    if (j['eqPresets'] case final Map p) {
      for (final e in p.entries) {
        final v = S.eq.decode(e.value);
        if (e.key is String && v != null) eqPresets[e.key as String] = v;
      }
    }
    if (j['lyrics'] case final Map m) {
      for (final e in m.entries) {
        if (e.key is String && e.value is String) lyrics[e.key as String] = e.value as String;
      }
    }
    if (j['groups'] case final List l) {
      for (final g in l) {
        if (g case {'id': final String id, 'name': final String name, 'uris': final List uris}) {
          groups.add(VideoGroup(id: id, name: name, uris: uris.whereType<String>().toList()));
        }
      }
    }
  }

  Map<String, Object?> toJson() => {
    'version': _version,
    'settings': {for (final s in S.all) s.key: s.encode(get(s))},
    'positions': _positions,
    'lastPlayed': _lastPlayed,
    'watched': _watched.toList(),
    'choices': _choices,
    'groups': [
      for (final g in groups) {'id': g.id, 'name': g.name, 'uris': g.uris},
    ],
    'eqPresets': eqPresets,
    'lyrics': lyrics,
  };

  void setLyrics(String uri, String? text) => update(() => text == null ? lyrics.remove(uri) : lyrics[uri] = text);

  void saveEqPreset(String name, List<double> bands) => update(() => eqPresets[name.trim()] = [...bands]);
  void deleteEqPreset(String name) => update(() => eqPresets.remove(name));

  Future<void>? _saving;
  bool _dirty = false;
  Timer? _retry;

  /// True while the last save could not be written (disk full, file locked). The app shows this and keeps trying.
  final saveFailed = ValueNotifier(false);

  /// Writes to a temp file then renames, so a crash mid-write can't corrupt saved data.
  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    _dirty = true;
    if (_saving != null) return; // the running save picks up the change
    _saving = () async {
      while (_dirty) {
        _dirty = false;
        try {
          final tmp = File('${f.path}.tmp');
          await tmp.writeAsString(jsonEncode(toJson()), flush: true);
          await tmp.rename(f.path);
          saveFailed.value = false;
        } catch (_) {
          // Everything is still in memory: the next change saves it all, or this retry does.
          saveFailed.value = true;
          _retry?.cancel();
          _retry = Timer(const Duration(seconds: 10), _save);
          break;
        }
      }
    }();
    await _saving;
    _saving = null;
  }

  void update(VoidCallback change) {
    change();
    notifyListeners();
    _save();
  }

  // ---- watch state
  Duration? positionOf(String uri) => _positions[uri] == null ? null : Duration(milliseconds: _positions[uri]!);
  bool isWatched(String uri) => _watched.contains(uri);

  /// What was picked while watching this video: 'speed', 'audio', 'sub' ('no' = off), 'sub2', 'audioMs', 'subMs'. Only what was saved.
  Map<String, Object> choicesOf(String uri) => _choices[uri] ?? const {};

  /// Near the end counts as finished: the video is marked watched and the next open starts from the beginning.
  /// Returns true when this call finished the video. [choices] replaces what [choicesOf] gives.
  bool savePosition(String uri, Duration pos, Duration duration, {Map<String, Object>? choices}) {
    if (!get(S.history)) return false;
    // The last 15 seconds, or the last tenth of a short clip: a 12-second clip is not finished the moment it opens.
    final tenth = duration ~/ 10;
    final end = tenth < const Duration(seconds: 15) ? tenth : const Duration(seconds: 15);
    final finished = duration > Duration.zero && duration - pos <= end;
    update(() {
      if (finished || pos < const Duration(seconds: 5)) {
        _positions.remove(uri);
      } else {
        _positions[uri] = pos.inMilliseconds;
      }
      if (finished) _watched.add(uri);
      if (choices != null) choices.isEmpty ? _choices.remove(uri) : _choices[uri] = choices;
      _lastPlayed[uri] = DateTime.now().millisecondsSinceEpoch;
    });
    return finished;
  }

  void setWatched(String uri, bool watched) => update(() {
    if (watched) {
      _watched.add(uri);
      _positions.remove(uri);
    } else {
      _watched.remove(uri);
    }
  });

  /// Most recently watched first, only unfinished ones.
  List<String> get continueWatching => (_positions.keys.toList()..sort((a, b) => (_lastPlayed[b] ?? 0).compareTo(_lastPlayed[a] ?? 0)));

  void clearHistory() => update(() {
    _positions.clear();
    _lastPlayed.clear();
    _choices.clear();
    _watched.clear();
  });

  /// After a file is deleted from the device: drop everything that points at it.
  void forget(Iterable<String> uris) => update(() {
    for (final u in uris) {
      _positions.remove(u);
      _lastPlayed.remove(u);
      _choices.remove(u);
      _watched.remove(u);
      lyrics.remove(u);
      for (final g in groups) {
        g.uris.remove(u);
      }
    }
  });

  // ---- groups
  VideoGroup createGroup(String name) {
    final g = VideoGroup(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name.trim());
    update(() => groups.add(g));
    return g;
  }

  void renameGroup(VideoGroup g, String name) => update(() => g.name = name.trim());
  void deleteGroup(VideoGroup g) => update(() => groups.remove(g));

  void toggleInGroup(VideoGroup g, String uri) => update(() {
    if (!g.uris.remove(uri)) g.uris.add(uri);
  });
}
