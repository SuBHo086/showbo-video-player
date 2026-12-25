import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../engine/playback_engine.dart' show DecodeMode;
import '../platform/device.dart';

enum SortBy {
  match('Best match'),
  newest('Newest first'),
  oldest('Oldest first'),
  name('Name, A to Z'),
  nameDown('Name, Z to A'),
  largest('Largest first'),
  smallest('Smallest first'),
  longest('Longest first'),
  shortest('Shortest first'),
  played('Last played');

  const SortBy(this.label);
  final String label;
}

enum VideoOrientation { auto, landscape, portrait, phone }

enum DarkStyle { plum, oled, contrast }

/// Page backgrounds of the plum dark style.
/// Doodle pattern drawn faintly over the page background.
enum Doodle { off, media, shapes }

enum Backdrop { plum, sunset, ocean, forest, violet, slate, flat }

enum ProgressStyle { straight, curved }

enum ControlsPosition { bottom, top }

/// Where the play controls sit: classic one row, floating above the panel, stacked in their own row, or in the centre of the picture.
enum BarLayout { classic, floating, stacked, centre, video, rail, free, studio }

/// What the panels over the picture are made of.
enum PanelLook { glass, solid, clear, dark, darkSolid, frosted }

enum Motion { smooth, reduced }

enum TimeDisplay { total, remaining }

/// The last three show the picture in that shape, whatever the file says.
enum VideoFit { fit, fill, stretch, wide, tv, cinema }

enum SkipAnimation { ripple, simple, arrows, pulse, off }

enum VisualizerStyle { glow, ember, wave, nebula, fluid, aurora, flare, drift, echo, off }

enum CoverShape { circle, cd, rounded }

enum MusicBackdrop { glow, black, cover, blurred, animated, colours, theme, none, picture }

enum LoopMode { off, all, one }

/// The app's languages, each by its own name.
enum Language {
  english('en', 'English'),
  bengali('bn', 'বাংলা'),
  hindi('hi', 'हिन्दी');

  const Language(this.code, this.label);
  final String code, label;
}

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
  static const language = EnumSetting('language', Language.english, Language.values);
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
  static const panelLook = EnumSetting('panelLook', PanelLook.frosted, PanelLook.values);
  static const frost = NumSetting('frost', 0.16, 0.05, 0.9); // opacity of the Frosted look; the other looks use glass
  static const radius = NumSetting('radius', 18, 0, 28);
  static const iconSize = NumSetting('iconSize', 24, 20, 32);
  static const uiScale = NumSetting('uiScale', 1, 0.85, 1.3);
  static const timeline = NumSetting('timeline', 4, 2, 10);
  static const progressStyle = EnumSetting('progressStyle', ProgressStyle.straight, ProgressStyle.values);
  static const controlsPosition = EnumSetting('controlsPosition', ControlsPosition.bottom, ControlsPosition.values);
  static const barLayout = EnumSetting('barLayout', BarLayout.centre, BarLayout.values);
  static const railLeft = BoolSetting('railLeft', false); // Side rail layout: down the left edge instead of the right
  static const freeSpots = StringSetting('freeSpots', ''); // Free layout: where each group of controls sits
  static const studioLeft = NumSetting('studioLeft', 260, 0, 480); // Studio's side panels; 0 is folded away
  static const studioRight = NumSetting('studioRight', 320, 0, 480);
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
  static const videoSort = EnumSetting('videoSort', SortBy.newest, SortBy.values);
  static const autoplayNext = BoolSetting('autoplayNext', true);
  static const videoRepeat = EnumSetting('videoRepeat', LoopMode.off, LoopMode.values); // all = the folder or group
  static const backgroundPlay = BoolSetting('backgroundPlay', false); // phones: a video's sound goes on when you leave ShowBo
  static const pipOnLeave = BoolSetting('pipOnLeave', false); // phones: leaving a playing video shrinks it to a small window
  static const evenVolume = BoolSetting('evenVolume', false);
  static const playerTools = StringSetting('playerTools', 'subtitles,mute,speed,fit,screenshot,frames,settings,lock'); // shown, in this order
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
  static const styledSubs = BoolSetting('styledSubs', true); // ASS files in their own colours and places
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
  static const mirror = BoolSetting('mirror', false);
  static const upsideDown = BoolSetting('upsideDown', false);

  // Large screens (computer, tablet): the sidebar and grid the user can arrange
  static const deskSidebarRight = BoolSetting('deskSidebarRight', false);
  static const deskCompact = BoolSetting('deskCompact', false); // icons only
  static const deskSections = StringSetting('deskSections', 'home,folders,videos,music,groups'); // shown, in this order
  static const deskTile = EnumSetting('deskTile', TileSize.medium, TileSize.values);

  static const List<Setting<Object>> all = [
    language,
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
    frost,
    radius,
    iconSize,
    uiScale,
    timeline,
    progressStyle,
    controlsPosition,
    barLayout,
    railLeft,
    freeSpots,
    studioLeft,
    studioRight,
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
    videoSort,
    autoplayNext,
    videoRepeat,
    backgroundPlay,
    pipOnLeave,
    evenVolume,
    playerTools,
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
    styledSubs,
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
    mirror,
    upsideDown,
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
    frost,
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
  static const List<Setting<Object>> picture = [brightness, contrast, saturation, gamma, hue, fit, mirror, upsideDown];
  static const List<Setting<Object>> sound = [eqOn, eq, preamp, bassBoost, trebleBoost, balance, stereoWidth, mono, antiClip];
}

/// A user-made group of videos, e.g. "Movies to finish".
class VideoGroup {
  VideoGroup({required this.id, required this.name, List<String>? uris}) : uris = uris ?? [];
  final String id;
  String name;
  final List<String> uris; // order = order added
}

/// A place in a video the user saved.
@immutable
class Bookmark {
  const Bookmark(this.at, [this.name = '']);
  final Duration at;
  final String name; // empty: shown by its time
}

/// Settings, watch positions, watched marks and groups, saved as versioned JSON in the app's private folder.
/// Nothing here leaves the device (no internet permission, Android backup off).
class AppStore extends ChangeNotifier {
  AppStore._(this._file);

  static const _version = 4;

  /// Every setting is saved, touched or not, so an older file holds the old defaults too. Those are skipped, once, so a new
  /// default reaches everyone who had not picked something else.
  static bool _outdated(Setting<Object> s, Object? raw, Object? version) {
    final v = version is int ? version : 0;
    return (v < 3 && s == S.volumeBoost) || (v < 4 && (s == S.barLayout && raw == 'floating' || s == S.panelLook && raw == 'glass'));
  }

  final File? _file; // null in tests: memory only

  final Map<String, Object> _values = {};
  final Map<String, int> _positions = {}; // uri -> ms
  final Map<String, int> _lastPlayed = {}; // uri -> epoch ms
  final Set<String> _watched = {};
  final Map<String, Map<String, Object>> _choices = {}; // uri -> speed, tracks and sync picked while watching it
  final List<VideoGroup> groups = [];

  /// Song lists the user made; the same shape as [groups].
  final List<VideoGroup> playlists = [];

  final Map<String, List<Bookmark>> _bookmarks = {}; // uri -> by time

  /// Folder names left out of the library.
  final Set<String> hiddenFolders = {};

  /// Videos shown only after the device's own screen lock is opened. The files stay where they are.
  final Set<String> locked = {};

  /// Keys the user changed: action name -> key, '' for none.
  final Map<String, String> shortcuts = {};

  /// The user's own equalizer presets, by name.
  final Map<String, List<double>> eqPresets = {};

  /// Lyrics the user loaded from a file, by song address.
  final Map<String, String> lyrics = {};

  static Future<AppStore> load() async {
    final f = File('${await Device.filesDir()}${Platform.pathSeparator}showbo.json');
    if (!await f.exists() && !await File('${f.path}.bak').exists()) return AppStore._(f);
    // Another program (a virus scanner, a backup) can hold the file for a moment. Starting without it would lose everything at the next save.
    for (var i = 0; i < 5; i++) {
      try {
        final text = await f.readAsString();
        final s = AppStore._(f).._read(jsonDecode(text) as Map);
        File('${f.path}.bak').writeAsString(text).then((_) {}, onError: (_) {}); // the last one that could be read
        return s;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      } catch (_) {
        break; // damaged
      }
    }
    // A damaged file must never stop the app from opening: go back to the last good copy, else the defaults, and keep the file to inspect.
    await f.copy('${f.path}.damaged').then((_) {}, onError: (_) {});
    try {
      return AppStore._(f).._read(jsonDecode(await File('${f.path}.bak').readAsString()) as Map);
    } catch (_) {
      return AppStore._(f);
    }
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
        final v = _outdated(s, st[s.key], j is Map ? j['version'] : null) ? null : s.decode(st[s.key]);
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
        final v = _outdated(s, st[s.key], j['version']) ? null : s.decode(st[s.key]);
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
    if (j['layouts'] case final Map m) {
      for (final e in m.entries) {
        if (e.key is String && e.value is Map) layouts[e.key as String] = {for (final x in (e.value as Map).entries) '${x.key}': x.value};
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
    void lists(Object? l, List<VideoGroup> into) {
      if (l is! List) return;
      for (final g in l) {
        if (g case {'id': final String id, 'name': final String name, 'uris': final List uris}) {
          into.add(VideoGroup(id: id, name: name, uris: uris.whereType<String>().toList()));
        }
      }
    }

    lists(j['groups'], groups);
    lists(j['playlists'], playlists);
    if (j['bookmarks'] case final Map m) {
      for (final MapEntry(key: uri, value: l) in m.entries) {
        if (uri is! String || l is! List) continue;
        _bookmarks[uri] = [
          for (final b in l)
            if (b case {'at': final int at, 'name': final String name}) Bookmark(Duration(milliseconds: at), name),
        ];
      }
    }
    if (j['hiddenFolders'] case final List l) hiddenFolders.addAll(l.whereType<String>());
    if (j['locked'] case final List l) locked.addAll(l.whereType<String>());
    if (j['shortcuts'] case final Map m) {
      for (final e in m.entries) {
        if (e.key is String && e.value is String) shortcuts[e.key as String] = e.value as String;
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
    'playlists': [
      for (final g in playlists) {'id': g.id, 'name': g.name, 'uris': g.uris},
    ],
    'bookmarks': {
      for (final e in _bookmarks.entries)
        e.key: [
          for (final b in e.value) {'at': b.at.inMilliseconds, 'name': b.name},
        ],
    },
    'hiddenFolders': hiddenFolders.toList(),
    'locked': locked.toList(),
    'shortcuts': shortcuts,
    'layouts': layouts,
    'eqPresets': eqPresets,
    'lyrics': lyrics,
  };

  /// Everything saved, as text for a file the user keeps: settings, history, groups, playlists, bookmarks.
  /// [files] says which file each address was ("name|size"), so another device, with other addresses, can match them.
  String exportAll(Map<String, String> files) {
    final j = toJson();
    bool used(String uri) =>
        _positions.containsKey(uri) ||
        _lastPlayed.containsKey(uri) ||
        _watched.contains(uri) ||
        _choices.containsKey(uri) ||
        _bookmarks.containsKey(uri) ||
        locked.contains(uri) ||
        lyrics.containsKey(uri) ||
        [...groups, ...playlists].any((g) => g.uris.contains(uri));
    return const JsonEncoder.withIndent('  ').convert({
      'showbo': 'backup',
      ...j,
      'files': {
        for (final e in files.entries)
          if (used(e.key)) e.key: e.value,
      },
    });
  }

  /// Brings back a file made by [exportAll], replacing what is here now. [files] is this device's list, as in [exportAll]:
  /// a file with another address here but the same name and size is matched. False if the text is not a ShowBo backup.
  bool importAll(String text, Map<String, String> files) {
    final Object? j;
    try {
      j = jsonDecode(text);
    } catch (_) {
      return false;
    }
    if (j is! Map || j['showbo'] != 'backup') return false;
    final here = {for (final e in files.entries) e.value: e.key};
    final move = <String, String>{};
    if (j['files'] case final Map m) {
      for (final e in m.entries) {
        final to = here[e.value];
        if (e.key is String && to != null && !files.containsKey(e.key)) move[e.key as String] = to;
      }
    }
    Object? map(Object? v) => switch (v) {
      final Map m => {for (final e in m.entries) move[e.key] ?? '${e.key}': map(e.value)},
      final List l => [for (final x in l) map(x)],
      final String s => move[s] ?? s,
      _ => v,
    };
    final moved = {
      ...j,
      for (final k in const ['positions', 'lastPlayed', 'watched', 'choices', 'groups', 'playlists', 'bookmarks', 'locked', 'lyrics']) k: map(j[k]),
    };
    update(() {
      _values.clear();
      for (final m in [_positions, _lastPlayed, _choices, _bookmarks, shortcuts, layouts, eqPresets, lyrics]) {
        m.clear();
      }
      for (final s in [_watched, hiddenFolders, locked]) {
        s.clear();
      }
      groups.clear();
      playlists.clear();
      hiddenRevision++;
      _read(moved);
    });
    return true;
  }

  // ---- saved layouts: how the player's controls look and sit, under a name
  static const layoutSettings = <Setting<Object>>[
    S.barLayout, S.controlsPosition, S.playerTools, S.railLeft, S.freeSpots, S.studioLeft, S.studioRight, S.sideSliders, //
    S.panelLook, S.frost, S.glass, S.blur, S.progressStyle, S.timeline, S.radius, S.iconSize, S.autoHide,
  ];
  final layouts = <String, Map<String, Object?>>{};
  void saveLayout(String name) => update(() => layouts[name.trim()] = {for (final s in layoutSettings) s.key: s.encode(get(s))});
  void deleteLayout(String name) => update(() => layouts.remove(name));
  void useLayout(String name) => update(() {
    final l = layouts[name];
    if (l == null) return;
    for (final s in layoutSettings) {
      final v = s.decode(l[s.key]);
      v == null ? _values.remove(s.key) : _values[s.key] = v;
    }
  });

  // ---- bookmarks, hidden and locked
  List<Bookmark> bookmarksOf(String uri) => _bookmarks[uri] ?? const [];
  void addBookmark(String uri, Bookmark b) => update(() {
    _bookmarks[uri] = [...bookmarksOf(uri).where((x) => x.at != b.at), b]..sort((x, y) => x.at.compareTo(y.at));
  });
  void removeBookmark(String uri, Bookmark b) => update(() {
    final rest = bookmarksOf(uri).where((x) => x.at != b.at).toList();
    rest.isEmpty ? _bookmarks.remove(uri) : _bookmarks[uri] = rest;
  });

  int hiddenRevision = 0; // goes up when what the library leaves out changes
  void setFolderHidden(String folder, bool hidden) => update(() {
    hiddenRevision++;
    hidden ? hiddenFolders.add(folder) : hiddenFolders.remove(folder);
  });

  void setLocked(Iterable<String> uris, bool on) => update(() {
    hiddenRevision++;
    on ? locked.addAll(uris) : locked.removeAll(uris);
  });

  void setShortcut(String action, String? key) => update(() => key == null ? shortcuts.remove(action) : shortcuts[action] = key);

  void setLyrics(String uri, String? text) => update(() => text == null ? lyrics.remove(uri) : lyrics[uri] = text);

  void saveEqPreset(String name, List<double> bands) => update(() => eqPresets[name.trim()] = [...bands]);
  void deleteEqPreset(String name) => update(() => eqPresets.remove(name));

  Future<void>? _saving;
  bool _dirty = false;
  Completer<void>? _wait;
  Timer? _retry;

  /// True while the last save could not be written (disk full, file locked). The app shows this and keeps trying.
  final saveFailed = ValueNotifier(false);

  /// Writes to a temp file then renames, so a crash mid-write can't corrupt saved data.
  /// The first change is written at once; the ones that follow within a moment (a slider being dragged) are written together.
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
        final wait = _wait = Completer<void>();
        final timer = Timer(const Duration(milliseconds: 300), () => wait.isCompleted ? null : wait.complete());
        await wait.future;
        timer.cancel();
      }
      _saving = null;
    }();
    await _saving;
  }

  /// Writes what is still waiting; for when the app closes or goes to the background.
  Future<void> flush() async {
    if (_wait case final w? when !w.isCompleted) w.complete();
    await _saving;
  }

  /// Goes up with every change except a saved position: the whole app is drawn again only when this moves.
  int revision = 0;

  void update(VoidCallback change, {bool position = false}) {
    change();
    if (!position) revision++;
    notifyListeners();
    _save();
  }

  // ---- watch state
  Duration? positionOf(String uri) => _positions[uri] == null ? null : Duration(milliseconds: _positions[uri]!);
  bool isWatched(String uri) => _watched.contains(uri);
  int lastPlayedOf(String uri) => _lastPlayed[uri] ?? 0; // epoch ms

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
    }, position: true);
    return finished;
  }

  void setWatched(Iterable<String> uris, bool watched) => update(() {
    for (final uri in uris) {
      if (watched) {
        _watched.add(uri);
        _positions.remove(uri);
      } else {
        _watched.remove(uri);
      }
    }
  });

  /// Most recently watched first, only unfinished ones.
  List<String> get continueWatching => (_positions.keys.toList()..sort((a, b) => (_lastPlayed[b] ?? 0).compareTo(_lastPlayed[a] ?? 0)));

  void clearHistory() => update(() {
    _positions.clear();
    _lastPlayed.clear();
    _choices.clear();
    _watched.clear();
    for (final x in const ['bak', 'damaged']) {
      if (_file case final f?) File('${f.path}.$x').delete().then((_) {}, onError: (_) {}); // these hold the history too
    }
  });

  /// After a file is deleted from the device: drop everything that points at it.
  void forget(Iterable<String> uris) => update(() {
    final gone = uris.toSet();
    for (final g in [...groups, ...playlists]) {
      g.uris.removeWhere(gone.contains);
    }
    for (final u in gone) {
      _positions.remove(u);
      _lastPlayed.remove(u);
      _choices.remove(u);
      _watched.remove(u);
      _bookmarks.remove(u);
      locked.remove(u);
      lyrics.remove(u);
    }
  });

  // ---- groups
  VideoGroup createGroup(String name, {bool songs = false}) {
    final g = VideoGroup(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name.trim());
    update(() => (songs ? playlists : groups).add(g));
    return g;
  }

  void renameGroup(VideoGroup g, String name) => update(() => g.name = name.trim());
  void deleteGroup(VideoGroup g) => update(() {
    groups.remove(g);
    playlists.remove(g);
  });
  void moveInGroup(VideoGroup g, int from, int to) => update(() => g.uris.insert(to, g.uris.removeAt(from)));

  void addToGroup(VideoGroup g, Iterable<String> uris) => update(() => g.uris.addAll(uris.toSet().difference(g.uris.toSet())));

  void toggleInGroup(VideoGroup g, String uri) => update(() {
    if (!g.uris.remove(uri)) g.uris.add(uri);
  });
}
