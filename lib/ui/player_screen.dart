import 'dart:async';
import 'dart:io' show File, FileSystemException;
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable, compute;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Text, Thumb;
import 'package:flutter/services.dart';

import '../engine/loudness.dart';
import '../engine/playback_engine.dart';
import '../engine/sleep_timer.dart';
import '../engine/subtitle_sync.dart';
import '../library/library.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'file_details.dart';
import 'format.dart';
import 'library_screen.dart' show Thumb;
import 'settings_screen.dart' show SettingsList;
import 'equalizer_sheet.dart';
import 'player_actions.dart';
import 'player_layouts.dart';
import 'player_more.dart';
import 'library_screen.dart' show deleteVideos, Thumb;
import 'speed_sheet.dart';
import 'stats_overlay.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

enum _Drag { seek, brightness, volume, pan }

/// One skip for the animation layer; [total] grows while the user keeps tapping the same side.
@immutable
class _SkipEvent {
  const _SkipEvent(this.forward, this.total, this.tick);
  final bool forward;
  final int total;
  final int tick;
}

/// Plays [items] starting at [index]; the list is the folder or group it was opened from, so next/previous follow it.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.engine, required this.store, required this.library, required this.items, required this.index});
  final PlaybackEngine engine;
  final AppStore store;
  final Library library;
  final List<VideoItem> items;
  final int index;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  PlaybackEngine get e => widget.engine;
  AppStore get store => widget.store;
  VideoItem get item => widget.items[_i];

  late int _i = widget.index;
  bool _ui = true, _gone = false, _sheet = false, _locked = false, _wasPlaying = false, _endHandled = false;
  bool? _rotate; // the rotate button's choice for this video: true landscape, false portrait
  bool? _appliedLand;
  bool _landApplied = false; // nothing asked of the phone yet, so the first apply always runs
  Timer? _hide, _hintTimer, _resumeTimer, _volumeWatch;
  void Function(String, Duration)? _musicButtons; // whoever had the headset buttons before this screen
  bool? _mediaPlaying; // what the notification was last told
  (IconData, String, double?, double)? _hint; // icon, text, bar fill 0–1, level in units (1 = 100%) for the colour
  Duration? _resumedAt;
  DateTime _lastSave = DateTime.now();
  double _volume = 0.5, _brightness = 0.5;
  String? _lastSub; // the subtitle the one-tap button brings back
  final _barKey = GlobalKey(), _picKey = GlobalKey();
  double _barRise = 0, _picH = 0; // px from the picture's bottom edge up to the control panel (0 while hidden); picture height
  double? _subDrag; // subtitle height in %, while the user holds the subtitles
  Duration? _skipTarget; // where the last skip was aimed
  Offset? _tapAt; // where a single finger or mouse button went down, to tell a tap from a drag
  Duration _tapTime = Duration.zero;
  Duration _lastTap = const Duration(days: -1); // when the last single tap ended
  Offset _lastTapAt = Offset.zero;
  bool _uiBeforeTap = true; // the controls as they were before the last single tap, to undo it if it was half a double-tap
  Timer? _tapWait; // a single tap waits this long for a second one before it shows or hides the controls
  static const _tapWindow = Duration(milliseconds: 200);
  bool _holding = false; // the right side is held: playing fast
  double _holdPrev = 1;
  bool _canBrightness = true, _fullscreen = false;
  final _keys = FocusNode(debugLabel: 'player keys');

  // gesture state
  _Drag? _drag;
  double _dragStartX = 0;
  Duration _seekTo = Duration.zero, _seekBase = Duration.zero;
  double? _tapX;
  _SkipEvent? _skip;
  DateTime _lastSkip = DateTime(0);

  // zoom: pinch with two fingers, Ctrl + wheel or + and − on a computer; drag to look around while zoomed
  double _zoom = 1;
  Offset _pan = Offset.zero;
  final _fingers = <int, Offset>{};
  bool _pinch = false; // two fingers went down: no seeking or volume until both lift
  double _pinchDist = 0, _pinchZoom = 1;
  Offset _pinchMid = Offset.zero, _pinchPan = Offset.zero;

  bool _frames = false; // frame-by-frame mode replaces the play controls
  List<(Duration, Duration)>? _cues; // the added subtitle file's lines, for auto sync
  final _syncStatus = ValueNotifier<String?>(null);
  Duration? _loopA, _loopB; // A–B loop: the first press sets A, the second B, the third clears
  bool _mini = false; // the small always-on-top window (computer) or picture-in-picture (phone)
  List<double>? _levels; // dB for each second, once the soundtrack has been measured
  String? _levelsFor;
  bool _opened = false, _restoring = false, _restored = false; // this video's own choices: brought back once, saved only after that

  @override
  void initState() {
    super.initState();
    _owner?._handOver(); // a file opened from outside replaces a video that was already playing
    _owner = this;
    e.addListener(_onEngine);
    e.position.addListener(_onPosition);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!Device.isDesktop) {
      // Headset buttons, the notification and the lock screen work for videos too, like for music.
      _musicButtons = Device.mediaHandler;
      Device.mediaHandler = _onMediaButton;
    }
    // The loudness above 100% is kept from the last video, but only while the phone's own volume is still at the top.
    final gain = store.get(S.volumeBoost) ? store.get(S.volumeGain) : 1.0;
    e.setGain(gain);
    Device.volume().then((v) {
      if (mounted) setState(() => _volume = gain > 1 && v >= .95 ? gain : v);
    });
    Device.brightness().then((v) {
      if (mounted) setState(() => _brightness = v ?? 0.5);
    });
    // The phone's volume buttons change the volume without telling us: the bar follows while the controls are up.
    if (!Device.isDesktop) _volumeWatch = Timer.periodic(const Duration(milliseconds: 500), (_) => _followVolume());
    Device.brightnessSupported().then((ok) {
      if (mounted && !ok) setState(() => _canBrightness = false);
    });
    Device.onPip = (on) => mounted ? setState(() => _mini = on) : null;
    Device.onSubtitle = (f) async {
      final Uint8List bytes;
      try {
        final file = File.fromUri(Uri.parse(f.uri));
        if (await file.length() > 8000000) return _showHint(Icons.closed_caption_disabled_rounded, 'Not a subtitle file'); // real ones are far smaller
        bytes = await file.readAsBytes();
      } on FileSystemException {
        if (mounted) _showHint(Icons.closed_caption_disabled_rounded, "That file couldn't be read");
        return;
      }
      if (!mounted) return;
      await _addSubtitle(f.name, bytes);
      if (mounted) _showHint(Icons.closed_caption_rounded, e.subtitleId == null ? 'Not a subtitle file' : f.name);
    };
    _life;
    sleepTimer.addListener(_onSleep);
    store.addListener(_onStore);
    _onStore();
    _play(_i, first: true);
  }

  /// Keeps the exact place when the app is closed or put away, not the one from a few seconds before.
  late final _life = AppLifecycleListener(
    onHide: () {
      if (_owner == this) _save();
    },
    onExitRequested: () async {
      if (_owner == this) _save();
      await store.flush();
      return AppExitResponse.exit;
    },
  );

  void _onSleep() => mounted ? setState(() {}) : null;

  /// Choices that reach outside this screen: background sound, the small window on leaving, styled subtitles, levelling.
  void _onStore() {
    e.backgroundPlay = store.get(S.backgroundPlay);
    final styled = (store.get(S.styledSubs), store.get(S.subtitleScale));
    if (styled != _styledAs) {
      _styledAs = styled;
      e.setStyledSubtitles(styled.$1, scale: styled.$2);
    }
    if (!Device.isDesktop) Device.setPipOnLeave(store.get(S.pipOnLeave) && e.playing);
    _measureLoudness();
    setState(() {}); // layout, shape, mirror, panel widths: whatever changed shows at once
  }

  (bool, double)? _styledAs;

  @override
  void dispose() {
    e.removeListener(_onEngine);
    e.position.removeListener(_onPosition);
    sleepTimer.removeListener(_onSleep);
    store.removeListener(_onStore);
    _hide?.cancel();
    _tapWait?.cancel();
    _hintTimer?.cancel();
    _resumeTimer?.cancel();
    _volumeWatch?.cancel();
    _keepGain?.cancel();
    _life.dispose();
    if (!Device.isDesktop && Device.mediaHandler == _onMediaButton) {
      Device.mediaHandler = _musicButtons;
      if (_owner == this) Device.mediaStop();
    }
    // A newer player screen may already be playing: then the player and the screen settings are its, not ours.
    if (_owner == this) {
      _owner = null;
      _save();
      e.close();
      Device.endPreview();
      SystemChrome.setPreferredOrientations([]); // back to following the phone
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      Device.setBrightness(null);
      Device.onPip = null;
      Device.onSubtitle = null;
      if (!Device.isDesktop) Device.setPipOnLeave(false);
      if (_mini && Device.isDesktop) Device.setMini(false);
      if (_fullscreen) Device.setFullscreen(false);
    }
    _keys.dispose();
    _syncStatus.dispose();
    super.dispose();
  }

  /// The player screen in charge of the player. Closing screens only clean up if they still are.
  static _PlayerScreenState? _owner;

  /// Called on the old screen when a new one takes over: keeps the place in this video, leaves full screen.
  void _handOver() {
    _save();
    if (_fullscreen) Device.setFullscreen(false);
  }

  Future<void> _play(int i, {bool first = false}) async {
    if (e.hasMedia && !first) _save();
    setState(() {
      _i = i;
      _rotate = null;
      _endHandled = false;
      _resumedAt = null;
      _zoom = 1;
      _pan = Offset.zero;
      _frames = false;
      _cues = null;
      _loopA = _loopB = null;
      _opened = _restoring = _restored = false;
    });
    _syncStatus.value = null;
    final uri = item.uri;
    final start = store.get(S.resume) ? store.positionOf(item.uri) : null;
    // Picture, sound and speed first: changing them once the video plays stutters and crackles.
    await _applyTuning();
    await e.setRate(store.choicesOf(uri)['speed'] as double? ?? store.get(S.defaultSpeed));
    await e.setFrameMode(false);
    final dev = store.get(S.devMode); // the developer choices only count while developer settings are on
    e.setDeveloperOptions(
      decoding: dev ? store.get(S.devDecoding) : DecodeMode.auto,
      readAheadMb: dev ? store.get(S.devReadAhead).round() : 32,
      spareFrames: dev ? store.get(S.devSpareFrames) : 0,
    );
    await e.open(Uri.parse(item.uri), title: item.name, start: start);
    if (!mounted) return;
    if (item.uri == uri) _opened = true;
    _restoreChoices();
    _subtitlesBeside();
    _measureLoudness();
    _mediaPlaying = null; // a new video: the notification gets its title
    _tellMedia();
    _applyOrientation();
    _poke();
    if (start != null) {
      setState(() => _resumedAt = start);
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 6), () => mounted ? setState(() => _resumedAt = null) : null);
    }
  }

  Future<void> _applyTuning() async {
    await e.setPicture(
      brightness: store.get(S.brightness),
      contrast: store.get(S.contrast),
      saturation: store.get(S.saturation),
      gamma: store.get(S.gamma),
      hue: store.get(S.hue),
    );
    await e.setSound(soundFrom(store));
  }

  /// The tracks and sync picked last time, as soon as the engine has listed this file's tracks.
  Future<void> _restoreChoices() async {
    if (!_opened || _restoring || e.duration <= Duration.zero || (e.audioTracks.isEmpty && e.subtitleTracks.isEmpty)) return;
    _restoring = true;
    final uri = item.uri, c = store.choicesOf(uri);
    bool has(List<EngineTrack> tracks, Object? id) => tracks.any((t) => t.id == id);
    if (has(e.audioTracks, c['audio'])) await e.selectAudio(c['audio'] as String);
    if (c['audioMs'] case final int ms) await e.setAudioDelay(Duration(milliseconds: ms));
    if (c['sub'] == 'no') await e.selectSubtitle(null);
    // A subtitle file added by hand is not in the video, so it is not here next time, nor is its sync.
    if (has(e.subtitleTracks, c['sub'])) {
      await e.selectSubtitle(c['sub'] as String);
      if (c['subMs'] case final int ms) await e.setSubtitleDelay(Duration(milliseconds: ms));
      if (has(e.subtitleTracks, c['sub2'])) await e.selectSecondarySubtitle(c['sub2'] as String);
    }
    if (mounted && item.uri == uri) _restored = true;
  }

  /// Phones: a subtitle file with the video's name in the same folder, if ShowBo may read that folder. Computers: the engine finds it.
  Future<void> _subtitlesBeside() async {
    if (Device.isDesktop) return;
    final uri = item.uri, found = await Device.subtitlesBeside(uri);
    if (found.isEmpty || !mounted || item.uri != uri) return;
    // The file's own tracks come first, so the choice made last time is known to be one of them or not.
    for (var i = 0; i < 20 && !_restored && e.audioTracks.isEmpty && e.subtitleTracks.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || item.uri != uri) return;
    final c = store.choicesOf(uri), before = e.subtitleId, keep = c['sub'] == 'no' || e.subtitleTracks.any((t) => t.id == c['sub']);
    for (final (name, bytes) in found.reversed) {
      final text = decodeSubtitle(bytes), cues = parseCues(text);
      if (cues.isEmpty) continue;
      await e.addSubtitle(text, title: name);
      _cues = cues;
      if (!mounted || item.uri != uri) return;
    }
    if (keep) {
      await e.selectSubtitle(c['sub'] == 'no' ? null : before);
    } else if (c['subMs'] case final int ms) {
      await e.setSubtitleDelay(Duration(milliseconds: ms));
    }
  }

  // ---- even loudness
  Future<void> _measureLoudness() async {
    if (!store.get(S.evenVolume)) {
      _levels = _levelsFor = null;
      e.setLevel(0);
      return;
    }
    final uri = item.uri;
    if (!_opened || _levelsFor == uri) return;
    _levelsFor = uri;
    _levels = null;
    final sound = await Device.soundtrack(uri);
    if (!mounted || _levelsFor != uri) return;
    if (sound == null) return _showHint(Icons.volume_up_rounded, "Can't even out this video's sound");
    final levels = await compute(_levelsOf, sound);
    if (mounted && _levelsFor == uri) _levels = levels;
  }

  static List<double> _levelsOf(SpectrumData s) => levelGains(s.data, fps: s.fps, bands: s.bands);

  void _applyLevel() {
    final l = _levels;
    if (l == null || l.isEmpty) return;
    final s = e.position.value.inMilliseconds / 1000, i = s.floor();
    if (i >= l.length) return;
    final next = i + 1 < l.length ? l[i + 1] : l[i];
    e.setLevel(l[i] + (next - l[i]) * (s - i));
  }

  /// What to remember for this video. The usual speed is left out, so a new "Starting speed" still reaches it.
  Map<String, Object> _choices() {
    final speed = _holding ? _holdPrev : e.rate;
    return {
        if (!_restored) ...store.choicesOf(item.uri),
        if (_restored) ...{
          if (e.audioTracks.length > 1) 'audio': ?e.audioId,
          if (e.audioDelay != Duration.zero) 'audioMs': e.audioDelay.inMilliseconds,
          if (e.subtitleId case final String id) ...{
            'sub': id,
            'sub2': ?e.secondarySubtitleId,
            if (e.subtitleDelay != Duration.zero) 'subMs': e.subtitleDelay.inMilliseconds,
          } else if (e.subtitleTracks.isNotEmpty && e.audioId != null) // the engine has said what plays, so this really is "off"
            'sub': 'no',
        },
      }
      ..remove('speed')
      ..addAll({if (speed != store.get(S.defaultSpeed)) 'speed': speed});
  }

  void _save() {
    if (e.duration > Duration.zero) store.savePosition(item.uri, e.position.value, e.duration, choices: _choices());
    _lastSave = DateTime.now();
  }

  void _onPosition() {
    _applyLevel();
    if (DateTime.now().difference(_lastSave) > const Duration(seconds: 5)) _save();
  }

  void _onMediaButton(String action, Duration position) {
    if (!mounted) return;
    switch (action) {
      case 'play':
        if (!e.playing) e.playOrPause();
      case 'pause':
        if (e.playing) e.playOrPause();
      case 'next':
        if (widget.items.length > 1 && _i < widget.items.length - 1) _play(_i + 1);
      case 'prev':
        if (widget.items.length > 1 && _i > 0) _play(_i - 1);
      case 'seek':
        e.seek(position);
      case 'stop':
        _closeMedia();
    }
  }

  /// The notification's Close: pause first, or the pause itself would bring the notification straight back.
  Future<void> _closeMedia() async {
    if (e.playing) await e.playOrPause();
    if (!mounted) return;
    _mediaPlaying = false; // it returns when the video plays again
    Device.mediaStop();
  }

  void _tellMedia() {
    if (Device.isDesktop || !e.hasMedia || _mediaPlaying == e.playing) return;
    _mediaPlaying = e.playing;
    Device.mediaUpdateVideo(title: item.name, playing: e.playing, position: e.position.value, duration: e.duration);
  }

  void _onEngine() {
    if (!mounted) return;
    setState(() {});
    _restoreChoices();
    _tellMedia();
    _applyOrientation();
    if (_wasPlaying && !e.playing) _save(); // paused
    if (_wasPlaying != e.playing && !Device.isDesktop) Device.setPipOnLeave(store.get(S.pipOnLeave) && e.playing);
    _wasPlaying = e.playing;
    if (_ui && e.playing && !(_hide?.isActive ?? false)) _armHide();
    if (e.completed && !_endHandled) {
      _endHandled = true;
      store.savePosition(item.uri, e.duration, e.duration); // marks it watched
      _onFinished();
    }
  }

  Future<void> _onFinished() async {
    if (sleepTimer.takeEnd()) return _poke();
    final repeat = store.get(S.videoRepeat);
    if (repeat == LoopMode.one || (repeat == LoopMode.all && widget.items.length == 1)) {
      await e.replay();
      _endHandled = false;
      return;
    }
    if (store.get(S.askDeleteWhenDone) && item.id >= 0) {
      _sheet = true;
      final deleted = await deleteVideos(context, widget.library, [item]);
      _sheet = false;
      if (!mounted) return;
      if (deleted && widget.items.length == 1) return Navigator.of(context).pop();
    }
    if (repeat == LoopMode.all || (store.get(S.autoplayNext) && _i < widget.items.length - 1)) {
      _play((_i + 1) % widget.items.length);
    } else {
      _poke();
    }
  }

  void _applyOrientation() {
    final bool? land =
        _rotate ??
        switch (store.get(S.orientation)) {
          VideoOrientation.auto => e.isLandscape,
          VideoOrientation.landscape => true,
          VideoOrientation.portrait => false,
          VideoOrientation.phone => null,
        };
    if (_landApplied && land == _appliedLand) return;
    _landApplied = true;
    _appliedLand = land;
    SystemChrome.setPreferredOrientations(switch (land) {
      true => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      false => [DeviceOrientation.portraitUp],
      null => [],
    });
  }

  void _toggleRotate() {
    final landNow = MediaQuery.orientationOf(context) == Orientation.landscape;
    setState(() => _rotate = !landNow);
    _applyOrientation();
    _poke();
  }

  /// The layout on screen: Studio needs a large one, elsewhere it looks like Stacked. The small window has none.
  BarLayout get _layout {
    final l = store.get(S.barLayout);
    return l == BarLayout.studio && (!isWide(context) || _mini) ? BarLayout.stacked : l;
  }

  TimelineMarks get _marks =>
      TimelineMarks(chapters: e.chapters, bookmarks: [for (final b in store.bookmarksOf(item.uri)) b.at], loop: _loopA == null ? null : (_loopA!, _loopB));

  void _armHide() {
    _hide?.cancel();
    final s = store.get(S.autoHide);
    if (s == 0 || _arranging || _layout == BarLayout.studio) return; // "never", or controls that must stay
    _hide = Timer(Duration(seconds: s), () {
      if (mounted && e.playing && !_sheet && _drag == null && _subDrag == null) setState(() => _ui = false);
    });
  }

  void _poke() {
    setState(() {
      _ui = true;
      _gone = false;
    });
    _armHide();
  }

  void _showHint(IconData icon, String text, [double? level, double units = 0]) {
    _hintTimer?.cancel();
    setState(() => _hint = (icon, text, level, units));
    _hintTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  /// One tap: subtitles off, or back on with the last one used (else the first).
  void _toggleSubtitles() {
    if (e.subtitleId != null) {
      _lastSub = e.subtitleId;
      e.selectSubtitle(null);
      _showHint(Icons.closed_caption_off_outlined, 'Subtitles off');
    } else {
      final t = e.subtitleTracks.where((t) => t.id == _lastSub).firstOrNull ?? e.subtitleTracks.first;
      e.selectSubtitle(t.id);
      _showHint(Icons.closed_caption_rounded, t.label);
    }
  }

  void _toggleMute() {
    e.setMuted(!e.muted);
    _showHint(e.muted ? Icons.volume_up_rounded : Icons.volume_off_rounded, e.muted ? 'Sound on' : 'Muted');
  }

  // ---- zoom
  void _setZoom(double zoom, Offset pan) {
    final z = zoom.clamp(1.0, 5.0);
    final room = (z - 1) / (2 * z); // how far the picture may move before an edge comes into view
    final p = Offset(pan.dx.clamp(-room, room), pan.dy.clamp(-room, room));
    setState(() => (_zoom = z, _pan = p));
    _pushZoom();
  }

  /// A mirrored picture moves the other way under the finger.
  void _pushZoom() => e.setZoom(_zoom, Offset(store.get(S.mirror) ? -_pan.dx : _pan.dx, store.get(S.upsideDown) ? -_pan.dy : _pan.dy));

  void _zoomBy(double factor) {
    _setZoom(_zoom * factor, _pan);
    _showHint(Icons.zoom_in_rounded, _zoom <= 1.001 ? 'Normal size' : '${_zoom.toStringAsFixed(1)}×');
  }

  /// Where the control panel sits against the picture, so the subtitles can slide up above it.
  void _measureBar() {
    final bar = _barKey.currentContext?.findRenderObject(), pic = _picKey.currentContext?.findRenderObject();
    var rise = 0.0, h = _picH;
    if (pic is RenderBox && pic.attached) {
      h = pic.size.height;
      if (_ui && bar is RenderBox && bar.attached) rise = math.max(0, pic.localToGlobal(Offset(0, h)).dy - bar.localToGlobal(Offset.zero).dy);
    }
    if ((rise - _barRise).abs() > 1 || (h - _picH).abs() > 1) {
      setState(() {
        _barRise = rise;
        _picH = h;
      });
    }
  }

  static const _subBase = 24.0; // px the subtitles always keep above the bottom edge (see the engine's padding)

  /// Px the subtitles must rise to clear the panel (0 when they already sit above it).
  double _subRaise(double liftPct) => _ui ? math.max(0, _barRise + 8 - (_subBase + _picH * liftPct / 100)) : 0;

  /// Starts from the saved position, not from where the controls push the lines, or the push would be saved as the position
  /// and the lines would stay up after the controls hide. The controls go away so the lines show where they really are.
  void _subDragStart(double liftPct) {
    setState(() {
      _ui = false;
      _subDrag = liftPct.clamp(0.0, 85.0);
    });
  }

  void _subDragUpdate(double dy) {
    if (_subDrag == null || _picH <= 0) return;
    setState(() => _subDrag = (_subDrag! - dy / _picH * 100).clamp(0.0, 85.0));
    _showHint(Icons.subtitles_rounded, 'Subtitles ${_subDrag!.round()}% up');
  }

  void _subDragEnd() {
    final v = _subDrag;
    setState(() => _subDrag = null);
    if (v != null) store.set(S.subtitleLift, v.roundToDouble());
  }

  void _fingerDown(PointerDownEvent d) {
    _tapAt = _fingers.isEmpty && (d.kind != PointerDeviceKind.mouse || d.buttons == kPrimaryButton) ? d.localPosition : null;
    _tapTime = d.timeStamp;
    _fingers[d.pointer] = d.localPosition;
    if (_fingers.length == 2 && store.get(S.gestures) && !_locked) {
      final p = _fingers.values.toList();
      _pinch = true;
      _drag = null;
      _pinchDist = (p[0] - p[1]).distance;
      _pinchMid = (p[0] + p[1]) / 2;
      _pinchZoom = _zoom;
      _pinchPan = _pan;
    }
  }

  void _fingerMove(PointerMoveEvent d) {
    if (!_fingers.containsKey(d.pointer)) return;
    _fingers[d.pointer] = d.localPosition;
    if (_tapAt != null && (d.localPosition - _tapAt!).distance > kTouchSlop) _tapAt = null;
    if (!_pinch || _fingers.length != 2 || _pinchDist < 1) return;
    final p = _fingers.values.toList(), size = context.size!;
    final z = _pinchZoom * (p[0] - p[1]).distance / _pinchDist;
    final move = (p[0] + p[1]) / 2 - _pinchMid;
    _setZoom(z, _pinchPan + Offset(move.dx / (size.width * z), move.dy / (size.height * z)));
    _showHint(Icons.zoom_in_rounded, _zoom <= 1.001 ? 'Normal size' : '${_zoom.toStringAsFixed(1)}×');
  }

  void _toggleUi() {
    if (!mounted) return;
    if (_arranging || _layout == BarLayout.studio) return;
    _uiBeforeTap = _ui;
    _ui ? setState(() => _ui = false) : _poke();
  }

  void _fingerUp(PointerEvent d) {
    final tap = d is PointerUpEvent && _tapAt != null && _fingers.length == 1 && !_pinch && d.timeStamp - _tapTime < const Duration(milliseconds: 300);
    final at = _tapAt, now = d.timeStamp;
    _tapAt = null;
    _fingers.remove(d.pointer);
    if (_fingers.isEmpty) _pinch = false;
    if (!tap) return;
    // With double-tap gestures on, a single tap waits a moment for a second tap (seek, play or pause, full screen).
    // A double-tap leaves the controls as they were. Without those gestures every tap toggles at once.
    if (!store.get(S.gestures) || _locked) return _toggleUi();
    final second = now - _lastTap < const Duration(milliseconds: 300) && (at! - _lastTapAt).distance < 100;
    if (second) {
      _lastTap = const Duration(days: -1);
      if (_tapWait?.isActive ?? false) {
        _tapWait!.cancel();
      } else if (_ui != _uiBeforeTap) {
        _uiBeforeTap ? _poke() : setState(() => _ui = false); // the wait had just run out: undo it
      }
      return;
    }
    _lastTap = now;
    _lastTapAt = at!;
    _tapWait?.cancel();
    _tapWait = Timer(_tapWindow, _toggleUi);
  }

  /// Hold the right side to play fast, like YouTube; let go and the speed goes back.
  void _holdStart(LongPressStartDetails d) {
    if (d.localPosition.dx < context.size!.width / 2 || !e.playing || _zoom > 1.001 || _holding) return;
    _tapWait?.cancel();
    _holdPrev = e.rate;
    HapticFeedback.mediumImpact();
    setState(() => _holding = true);
    e.setRate(store.get(S.holdSpeed));
  }

  void _holdEnd() {
    if (!_holding) return;
    e.setRate(_holdPrev);
    if (mounted) setState(() => _holding = false);
  }

  // ---- frame by frame
  void _toggleFrames() {
    setState(() => _frames = !_frames);
    e.setFrameMode(_frames);
    if (_frames && e.playing) e.playOrPause();
  }

  bool _stepping = false;

  /// One step at a time: a held key or fast taps wait for the frame instead of piling up seeks.
  Future<void> _step(bool forward) async {
    if (_stepping) return;
    _stepping = true;
    try {
      await e.frameStep(forward: forward);
    } finally {
      _stepping = false;
    }
    if (mounted) _poke();
  }

  /// Saves the picture on screen: straight into Pictures/ShowBo, or wherever the user chooses if they asked to be asked.
  Future<void> _saveFrame() async {
    final jpeg = store.get(S.screenshotJpeg);
    final png = await e.snapshot(jpeg: jpeg);
    if (!mounted) return;
    if (png == null) return _showHint(Icons.image_not_supported_outlined, 'No picture to save');
    final base = item.name.contains('.') ? item.name.substring(0, item.name.lastIndexOf('.')) : item.name;
    final at = formatTime(e.position.value).replaceAll(':', '-');
    final name = '$base $at.${jpeg ? 'jpg' : 'png'}';
    if (!store.get(S.screenshotAsk)) {
      final where = await Device.savePicture(name, png, jpeg: jpeg);
      if (!mounted) return;
      if (where != null) return _showHint(Icons.check_rounded, 'Saved to $where');
    }
    try {
      final saved = await FilePicker.saveFile(fileName: name, bytes: png, mimeType: jpeg ? 'image/jpeg' : 'image/png', dialogTitle: tr('Save this frame'));
      if (saved != null && mounted) _showHint(Icons.check_rounded, 'Picture saved');
    } catch (err) {
      if (mounted) _showHint(Icons.error_outline_rounded, "Couldn't save: $err");
    }
  }

  // ---- subtitle files
  Future<void> _addSubtitleFile() async {
    final f = await FilePicker.pickFile(
      dialogTitle: tr('Choose a subtitle file'),
      // Phones don't know subtitle file types, so they'd hide them: let any file be picked and check it here.
      type: Device.isDesktop ? FileType.custom : FileType.any,
      allowedExtensions: Device.isDesktop ? const ['srt', 'vtt', 'ass', 'ssa'] : null,
    );
    if (f != null && mounted) await _addSubtitle(f.name, await f.readAsBytes());
  }

  Future<void> _addSubtitle(String name, Uint8List bytes) async {
    final text = decodeSubtitle(bytes);
    final cues = parseCues(text);
    if (cues.isEmpty) {
      _syncStatus.value = "$name isn't a subtitle file ShowBo can read (SRT, VTT, ASS or SSA).";
      return;
    }
    await e.addSubtitle(text, title: name);
    _cues = cues;
    await _autoSync();
  }

  /// Lines the added subtitle file up with the speech in the soundtrack.
  Future<void> _autoSync() async {
    final cues = _cues, uri = item.uri;
    if (cues == null) return;
    _syncStatus.value = 'Syncing with the speech… a film can take a minute.';
    final sound = await Device.soundtrack(uri);
    if (!mounted || item.uri != uri) return;
    if (sound == null) {
      _syncStatus.value = "Couldn't read this video's sound. Use Subtitle sync below to adjust by hand.";
      return;
    }
    final shift = await compute(bestOffset, (cues: cues, data: sound.data, fps: sound.fps, bands: sound.bands, maxShiftSeconds: 90));
    if (!mounted || item.uri != uri) return;
    if (shift == null) {
      _syncStatus.value = 'No clear match with the speech, so the timing is unchanged. Use Subtitle sync below to adjust by hand.';
      return;
    }
    await e.setSubtitleDelay(shift);
    final s = (shift.inMilliseconds.abs() / 1000).toStringAsFixed(1);
    _syncStatus.value = shift == Duration.zero ? 'Already in sync with the speech.' : 'Synced: subtitles moved $s s ${shift.isNegative ? 'earlier' : 'later'}.';
    if (mounted) _showHint(Icons.subtitles_rounded, 'Subtitles synced');
  }

  void _toggleFullscreen() {
    _fullscreen = !_fullscreen;
    Device.setFullscreen(_fullscreen);
    setState(() {});
  }

  /// Keyboard on a computer: the keys in Settings, plus a few that always do the same.
  KeyEventResult _onKey(FocusNode _, KeyEvent k) {
    if (k is! KeyDownEvent && k is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = k.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (k is! KeyDownEvent) return KeyEventResult.handled;
      if (_mini && Device.isDesktop) {
        _toggleMini();
      } else {
        _fullscreen ? _toggleFullscreen() : Navigator.of(context).maybePop();
      }
      return KeyEventResult.handled;
    }
    final keys = shortcutsOf(store), pressed = KeyCombo.pressed(k);
    final a =
        keys[pressed] ??
        switch (key) {
          LogicalKeyboardKey.keyK when !pressed.ctrl => PlayerAction.play,
          LogicalKeyboardKey.f11 => PlayerAction.fullscreen,
          LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd => PlayerAction.zoomIn,
          LogicalKeyboardKey.numpadSubtract => PlayerAction.zoomOut,
          LogicalKeyboardKey.numpad0 => PlayerAction.zoomNormal,
          _ => pressed.shift && !pressed.ctrl && !pressed.alt ? keys[KeyCombo(key)] : null,
        };
    if (a == null || !a.here || (k is KeyRepeatEvent && !a.repeats)) return KeyEventResult.ignored;
    if (_can(a)) {
      _run(a);
      _poke();
    }
    return KeyEventResult.handled;
  }

  // ---- everything the player can do, for the buttons, More, the keys and the search

  /// Whether [a] means anything for this video; what doesn't is left out of the menus.
  bool _can(PlayerAction a) => switch (a) {
    PlayerAction.subtitles => e.subtitleTracks.isNotEmpty,
    PlayerAction.audioNext => e.audioTracks.length > 1,
    PlayerAction.previous => _i > 0,
    PlayerAction.next => _i < widget.items.length - 1,
    PlayerAction.upNext => widget.items.length > 1,
    PlayerAction.arrange => store.get(S.barLayout) == BarLayout.free,
    _ => true,
  };

  /// Whether [a] is a switch that is on now.
  bool _on(PlayerAction a) => switch (a) {
    PlayerAction.repeat => store.get(S.videoRepeat) != LoopMode.off,
    PlayerAction.abLoop => _loopA != null,
    PlayerAction.sleep => sleepTimer.on,
    PlayerAction.mirror => store.get(S.mirror),
    PlayerAction.background => store.get(S.backgroundPlay),
    PlayerAction.pip => _mini,
    PlayerAction.frames => _frames,
    PlayerAction.arrange => _arranging,
    _ => false,
  };

  void _run(PlayerAction a) {
    switch (a) {
      case PlayerAction.play:
        e.playOrPause();
      case PlayerAction.back || PlayerAction.forward:
        final forward = a == PlayerAction.forward;
        _frames ? _step(forward) : _skipBy(forward); // frame mode: arrows step frames, not 10 s
      case PlayerAction.previous:
        _play(_i - 1);
      case PlayerAction.next:
        _play(_i + 1);
      case PlayerAction.volumeUp || PlayerAction.volumeDown:
        _setVolume(_volume + (a == PlayerAction.volumeUp ? .05 : -.05));
        _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume / _maxVolume, _volume);
      case PlayerAction.mute:
        _toggleMute();
      case PlayerAction.subtitles:
        _toggleSubtitles();
      case PlayerAction.tracks:
        _tracks();
      case PlayerAction.audioNext:
        final at = e.audioTracks.indexWhere((t) => t.id == e.audioId), t = e.audioTracks[(at + 1) % e.audioTracks.length];
        e.selectAudio(t.id);
        _showHint(Icons.multitrack_audio_rounded, t.label);
      case PlayerAction.fullscreen:
        _toggleFullscreen();
      case PlayerAction.pip:
        _toggleMini();
      case PlayerAction.speed:
        _speed();
      case PlayerAction.speedUp || PlayerAction.speedDown:
        final r = roundSpeed(e.rate + (a == PlayerAction.speedUp ? speedStep : -speedStep));
        e.setRate(r);
        _showHint(Icons.speed_rounded, formatSpeed(r));
      case PlayerAction.speedNormal:
        e.setRate(1);
        _showHint(Icons.speed_rounded, formatSpeed(1));
      case PlayerAction.repeat:
        final next = LoopMode.values[(store.get(S.videoRepeat).index + 1) % LoopMode.values.length];
        store.set(S.videoRepeat, next);
        _showHint(next == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded, repeatNames[next]!);
      case PlayerAction.abLoop:
        _pressLoop();
      case PlayerAction.bookmark:
        store.addBookmark(item.uri, Bookmark(e.position.value));
        _showHint(Icons.bookmark_added_rounded, 'Bookmark at ${formatTime(e.position.value)}');
      case PlayerAction.chapters:
        _openSheet((ctx) => MarksSheet(engine: e, store: store, uri: item.uri));
      case PlayerAction.sleep:
        _openSheet((ctx) => SleepSheet(pause: _pauseForSleep, what: 'video'));
      case PlayerAction.upNext:
        _upNext();
      case PlayerAction.picture:
        _tuning();
      case PlayerAction.fit:
        _cycleFit();
      case PlayerAction.mirror:
        store.set(S.mirror, !store.get(S.mirror));
        _pushZoom();
      case PlayerAction.rotate:
        _toggleRotate();
      case PlayerAction.zoomIn:
        _zoomBy(1.25);
      case PlayerAction.zoomOut:
        _zoomBy(0.8);
      case PlayerAction.zoomNormal:
        _zoomBy(0);
      case PlayerAction.screenshot:
        _saveFrame();
      case PlayerAction.frames:
        _toggleFrames();
      case PlayerAction.framePrevious || PlayerAction.frameNext:
        _step(a == PlayerAction.frameNext);
      case PlayerAction.background:
        store.set(S.backgroundPlay, !store.get(S.backgroundPlay));
      case PlayerAction.share:
        Device.share([item.uri]);
      case PlayerAction.details:
        _openSheet((_) => FileDetails(item: item, engine: e));
      case PlayerAction.arrange:
        setState(() => _arranging = !_arranging);
        _poke();
      case PlayerAction.settings:
        _openSettings();
      case PlayerAction.lock:
        setState(() => _locked = true);
      case PlayerAction.search:
        _searchActions();
    }
  }

  void _pauseForSleep() {
    if (e.playing) e.playOrPause();
  }

  void _pressLoop() {
    final at = e.position.value;
    if (_loopA != null && _loopB == null && at - _loopA! > const Duration(milliseconds: 500)) {
      _loopB = at;
      e.setLoop(_loopA, _loopB);
      _showHint(Icons.repeat_on_rounded, '${formatTime(_loopA!)} – ${formatTime(at)}');
    } else if (_loopA == null) {
      _loopA = at;
      _showHint(Icons.repeat_on_rounded, 'From ${formatTime(at)}. Press again where it ends.');
    } else {
      _loopA = _loopB = null;
      e.setLoop(null, null);
      _showHint(Icons.repeat_rounded, 'Loop off');
    }
    setState(() {});
  }

  Future<void> _toggleMini() async {
    final shape = e.isLandscape == false ? 9 / 16 : 16 / 9;
    if (!Device.isDesktop) {
      if (!await Device.enterPip(shape) && mounted) _showHint(Icons.picture_in_picture_alt_rounded, "This phone doesn't allow a small window");
      return; // the phone tells us when it starts and ends
    }
    if (_fullscreen) _toggleFullscreen();
    await Device.setMini(!_mini, shape);
    if (mounted) setState(() => _mini = !_mini);
  }

  Future<void> _searchActions() async {
    _sheet = true;
    final a = await askAction(context, store, _can);
    _sheet = false;
    if (!mounted) return;
    if (a != null) _run(a);
    _poke();
  }

  void _more() => _openSheet(
    (ctx) => ListenableBuilder(
      listenable: Listenable.merge([store, sleepTimer, e]),
      builder: (_, _) => MoreSheet(
        store: store,
        can: _can,
        isOn: _on,
        shown: {
          PlayerAction.tracks,
          if (_layout == BarLayout.rail) ...[PlayerAction.speed, PlayerAction.settings, PlayerAction.picture, PlayerAction.rotate] else ...playerButtons(store),
        },
        // These switch in place; the others open something, so More closes first.
        onRun: (a) {
          if (const {PlayerAction.repeat, PlayerAction.mirror, PlayerAction.background}.contains(a)) return _run(a);
          Navigator.pop(ctx);
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _run(a) : null);
        },
      ),
    ),
  );

  bool _arranging = false; // free layout: the control groups can be dragged

  void _cycleFit() {
    final next = VideoFit.values[(store.get(S.fit).index + 1) % VideoFit.values.length];
    store.set(S.fit, next);
    setState(() {});
    _showHint(Icons.aspect_ratio_rounded, switch (next) {
      VideoFit.fit => 'Fit to screen',
      VideoFit.fill => 'Fill screen',
      VideoFit.stretch => 'Stretch',
      VideoFit.wide => '16:9',
      VideoFit.tv => '4:3',
      VideoFit.cinema => '21:9',
    });
  }

  void _skipBy(bool forward) {
    final step = store.get(S.skipSeconds);
    final now = DateTime.now();
    final chain = _skip != null && _skip!.forward == forward && now.difference(_lastSkip) < const Duration(milliseconds: 900);
    // Several skips in a row add up from where the last one was aimed, not from the picture's position, which lags behind them.
    final base = now.difference(_lastSkip) < const Duration(milliseconds: 900) && _skipTarget != null ? _skipTarget! : e.position.value;
    _skipTarget = base + Duration(seconds: forward ? step : -step);
    if (_skipTarget! < Duration.zero) _skipTarget = Duration.zero;
    e.seek(_skipTarget!);
    _lastSkip = now;
    setState(() => _skip = _SkipEvent(forward, chain ? _skip!.total + step : step, (_skip?.tick ?? 0) + 1));
  }

  Future<void> _openSheet(WidgetBuilder builder, {bool card = false}) async {
    _sheet = true;
    _hide?.cancel();
    // A side panel on large screens, so the picture stays in view; the speed card sits at the side on large screens and in landscape.
    await (card ? showSideCard<void>(context, builder) : showPanel<void>(context, builder));
    _sheet = false;
    if (mounted) _poke();
  }

  void _tracks() => _openSheet((_) => TracksSheet(engine: e, onAddFile: _addSubtitleFile, onAutoSync: _cues == null ? null : _autoSync, status: _syncStatus));

  /// The rest of the folder or group this video was opened from.
  void _upNext() => _openSheet(
    (ctx) => _queueList((i) {
      Navigator.pop(ctx);
      if (i != _i) _play(i);
    }),
  );

  Widget _queueList(void Function(int) onPick) => ListView.builder(
    shrinkWrap: true,
    itemCount: widget.items.length + 1,
    itemBuilder: (_, row) {
      if (row == 0) return const SectionHeader('Up next', icon: Icons.playlist_play_rounded);
      final i = row - 1, v = widget.items[i];
      return ListTile(
        selected: i == _i,
        leading: Thumb(item: v, store: store, width: 96),
        title: Name(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: v.duration > Duration.zero ? Text(formatTime(v.duration)) : null,
        trailing: i == _i ? const Icon(Icons.graphic_eq_rounded) : null,
        onTap: () => onPick(i),
      );
    },
  );

  /// The app's settings over the player; the video waits, and carries on when you come back.
  Future<void> _openSettings() async {
    final was = e.playing;
    if (was) e.playOrPause();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PageScaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: SettingsList(store: store, engine: e),
        ),
      ),
    );
    if (!mounted) return;
    if (was && !e.playing) e.playOrPause();
    _poke();
  }

  void _tuning() => _openSheet((_) => _TuningSheet(engine: e, store: store, apply: _applyTuning));

  void _speed() {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final card = isWide(context) || landscape;
    // The next panel opens after this one has closed, so the controls' hide timer isn't reset in between.
    void then(BuildContext ctx, VoidCallback next) {
      Navigator.pop(ctx);
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? next() : null);
    }

    _openSheet(
      (ctx) => SpeedSheet(
        engine: e,
        showOptions: !(landscape && !isWide(context)),
        onClose: () => Navigator.pop(ctx),
        onPicture: () => then(ctx, _tuning),
        onTracks: () => then(ctx, _tracks),
      ),
      card: card,
    );
  }

  void _followVolume() {
    // Not while the level is being set: a reading taken mid-drag is already old and would pull the bar back.
    bool setting() => _pushing || (_keepGain?.isActive ?? false);
    if (!_ui || _drag != null || setting()) return;
    Device.volume().then((v) {
      // The phone's volume moves in steps; ours is finer, so only a real change (a button press) moves the bar.
      if (mounted && !setting() && (v - math.min(_volume, 1)).abs() > 0.05) setState(() => _volume = v);
    });
  }

  /// 1 is the device's full volume; with 'Volume up to 200%' on, the bar goes on to 2.
  double get _maxVolume => store.get(S.volumeBoost) ? 2.0 : 1.0;

  void _setVolume(double v) {
    _volume = v.clamp(0.0, _maxVolume);
    setState(() {});
    _pushVolume();
  }

  // A drag sends dozens of values a second; the phone and the engine only hear the latest, one at a time, so nothing queues up and lags.
  bool _pushing = false;
  Timer? _keepGain;
  Future<void> _pushVolume() async {
    if (_pushing) return;
    _pushing = true;
    try {
      double? sent;
      while (mounted && sent != _volume) {
        sent = _volume;
        await Device.setVolume(math.min(sent, 1));
        await e.setGain(math.max(sent, 1));
      }
    } finally {
      _pushing = false;
    }
    _keepGain?.cancel();
    _keepGain = Timer(const Duration(milliseconds: 500), () => store.set(S.volumeGain, math.max(_volume, 1)));
  }

  void _setBrightness(double v) {
    _brightness = v.clamp(0.0, 1.0);
    Device.setBrightness(_brightness);
    setState(() {});
  }

  // ---- gestures
  void _dragStart(DragStartDetails d, Axis axis) {
    final size = context.size!, w = size.width;
    final mq = MediaQuery.of(context);
    final p = d.localPosition;
    // Swipes that begin in the system's own gesture areas (status bar pull-down at the top, home bar at the bottom,
    // back gesture at the sides) belong to the phone, not to brightness, volume or seeking.
    final top = math.max(size.height * 0.12, math.max(mq.systemGestureInsets.top, mq.viewPadding.top) + 32);
    final bottom = math.max(size.height * 0.10, math.max(mq.systemGestureInsets.bottom, mq.viewPadding.bottom) + 24);
    final side = math.max(mq.systemGestureInsets.left, mq.systemGestureInsets.right) + 16;
    if (_pinch || p.dy < top || p.dy > size.height - bottom || p.dx < side || p.dx > w - side) {
      _drag = null;
      return;
    }
    if (_zoom > 1) {
      _drag = _Drag.pan; // zoomed in: dragging looks around the picture
    } else if (axis == Axis.horizontal) {
      _drag = _Drag.seek;
      _dragStartX = d.localPosition.dx;
      _seekBase = _seekTo = e.position.value;
    } else {
      _drag = d.localPosition.dx < w / 2 && _canBrightness ? _Drag.brightness : _Drag.volume;
    }
  }

  void _dragUpdate(DragUpdateDetails d) {
    final size = context.size!;
    if (_pinch) _drag = null;
    switch (_drag) {
      case _Drag.pan:
        _setZoom(_zoom, _pan + Offset(d.delta.dx / (size.width * _zoom), d.delta.dy / (size.height * _zoom)));
      case _Drag.seek:
        // A full swipe across the screen moves two minutes, or the whole video if shorter.
        final span = e.duration < const Duration(minutes: 2) ? e.duration : const Duration(minutes: 2);
        _seekTo = _seekBase + span * ((d.localPosition.dx - _dragStartX) / size.width);
        if (_seekTo < Duration.zero) _seekTo = Duration.zero;
        if (_seekTo > e.duration) _seekTo = e.duration;
        e.scrub(_seekTo); // the picture follows the swipe
        final diff = _seekTo - _seekBase;
        _showHint(
          diff.isNegative ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
          '${formatTime(_seekTo)}  (${diff.isNegative ? '−' : '+'}${formatTime(diff.abs())})',
        );
      case _Drag.brightness:
        _setBrightness(_brightness - d.delta.dy / (size.height * 0.7));
        _showHint(Icons.light_mode_rounded, '${(_brightness * 100).round()}%', _brightness);
      case _Drag.volume:
        _setVolume(_volume - d.delta.dy / (size.height * 0.7));
        _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume / _maxVolume, _volume);
      case null:
        break;
    }
  }

  void _dragEnd(DragEndDetails _) {
    if (_drag == _Drag.seek) e.seek(_seekTo);
    _drag = null;
  }

  @override
  Widget build(BuildContext context) {
    final st = ShowBoStyle.of(context);
    final gestures = store.get(S.gestures) && !_locked;
    final roomy = MediaQuery.sizeOf(context).width >= Tokens.roomyBar; // room for title left and tools right of the transport
    final top = store.get(S.controlsPosition) == ControlsPosition.top;
    final liftPct = _subDrag ?? store.get(S.subtitleLift);
    final subtitlesOn = e.subtitleId != null || e.secondarySubtitleId != null;
    final look = SubtitleLook(
      scale: store.get(S.subtitleScale),
      color: Color(store.get(S.subtitleColor)),
      background: store.get(S.subtitleBg),
      bold: store.get(S.subtitleBold),
      lift: liftPct,
      font: store.get(S.subtitleFont).family,
    );
    // While the controls are shown the subtitles slide up above them, and glide back when they go.
    final raise = _subRaise(liftPct);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureBar();
    });
    final fit = switch (store.get(S.fit)) {
      VideoFit.fit => BoxFit.contain,
      VideoFit.fill => BoxFit.cover,
      _ => BoxFit.fill, // stretched to the screen, or to the box of the chosen shape
    };
    final shape = switch (store.get(S.fit)) {
      VideoFit.wide => 16 / 9,
      VideoFit.tv => 4 / 3,
      VideoFit.cinema => 21 / 9,
      _ => null,
    };

    final studio = _layout == BarLayout.studio;
    final video = store.get(S.barLayout) == BarLayout.video; // the video-site look: flat controls straight on the picture
    final muteButton = _Btn(
      icon: e.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: e.muted ? 'Sound on${Device.isDesktop ? ' (M)' : ''}' : 'Mute${Device.isDesktop ? ' (M)' : ''}',
      onTap: () {
        _toggleMute();
        _poke();
      },
    );
    final phoneVideo = video && !Device.isDesktop; // phones: title on top, big play in the middle, actions below the line
    final desktopTop = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Glass(
          circle: true,
          child: _Btn(icon: Icons.arrow_back_rounded, label: 'Back to library', onTap: () => Navigator.of(context).maybePop()),
        ),
        const SizedBox(width: Tokens.pad),
        // The title lives in the control panel, where it has the full width; the video-site look has no panel, so it goes up here.
        Expanded(
          child: video
              ? _OnPicture(
                  child: _TitleBlock(title: item.name, engine: e),
                )
              : const SizedBox(),
        ),
        const SizedBox(width: Tokens.pad),
        Wrap(
          spacing: Tokens.gap,
          children: [
            Glass(child: _tracksButton()),
            if (widget.items.length > 1)
              Glass(
                child: _Btn(icon: Icons.playlist_play_rounded, label: 'Up next', onTap: _upNext),
              ),
            Glass(
              child: _Btn(icon: Icons.tune_rounded, label: 'Picture & sound', onTap: _tuning),
            ),
            Device.isDesktop
                ? Glass(
                    child: _Btn(
                      icon: _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                      label: _fullscreen ? 'Exit full screen (F)' : 'Full screen (F)',
                      onTap: _toggleFullscreen,
                    ),
                  )
                : Glass(
                    child: _Btn(icon: Icons.screen_rotation_rounded, label: 'Rotate', onTap: _toggleRotate),
                  ),
          ],
        ),
      ],
    );

    final topRow = !phoneVideo
        ? desktopTop
        : _OnPicture(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Btn(icon: Icons.keyboard_arrow_down_rounded, label: 'Back to library', onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: Tokens.gap),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: Tokens.gap),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Marquee(
                          item.name,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          item.folder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
                _Btn(icon: Icons.closed_caption_outlined, label: 'Audio & subtitles', onTap: _tracks),
                _Btn(icon: Icons.settings_outlined, label: 'Settings', onTap: _openSettings),
              ],
            ),
          );
    void lock() {
      setState(() => _locked = true);
      _poke();
    }

    Widget toolOf(PlayerAction a) {
      final (icon, label) = switch (a) {
        PlayerAction.subtitles =>
          e.subtitleId != null ? (Icons.closed_caption_rounded, 'Turn subtitles off') : (Icons.closed_caption_off_outlined, 'Turn subtitles on'),
        PlayerAction.repeat when store.get(S.videoRepeat) == LoopMode.one => (Icons.repeat_one_rounded, repeatNames[LoopMode.one]!),
        _ => (a.icon, a.label),
      };
      final key = Device.isDesktop ? a.keyIn(store) : null;
      return _Btn(
        icon: icon,
        label: key == null ? label : '$label (${key.label})',
        lit: _on(a),
        onTap: () {
          _run(a);
          _poke();
        },
      );
    }

    final tools = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final a in playerButtons(store))
          // The phone's video-site look has these at the top or in the corner; mute sits by its clock.
          if (_can(a) &&
              !(video && a == PlayerAction.mute) &&
              !(phoneVideo && const {PlayerAction.subtitles, PlayerAction.settings, PlayerAction.lock}.contains(a)))
            a == PlayerAction.mute
                ? muteButton
                : a == PlayerAction.speed
                ? _SpeedButton(rate: e.rate, onTap: _speed)
                : toolOf(a),
        if (phoneVideo) toolOf(PlayerAction.picture),
        _Btn(icon: Icons.more_horiz_rounded, label: 'More', onTap: _more, dot: _loopA != null || sleepTimer.on),
      ],
    );

    final centre = store.get(S.barLayout) == BarLayout.centre;
    Widget transportOf({bool large = false}) => _Transport(
      engine: e,
      store: store,
      large: large,
      plain: video,
      onVideo: large || store.get(S.barLayout) == BarLayout.floating,
      onSkip: (f) {
        _skipBy(f);
        _poke();
      },
      onUse: _poke,
      onPrev: widget.items.length > 1 && _i > 0 ? () => _play(_i - 1) : null,
      onNext: widget.items.length > 1 && _i < widget.items.length - 1 ? () => _play(_i + 1) : null,
      showPrevNext: widget.items.length > 1,
      frames: _frames
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Btn(icon: Icons.chevron_left_rounded, label: 'Previous frame${Device.isDesktop ? ' (,)' : ''}', onTap: () => _step(false)),
                _Btn(icon: Icons.photo_camera_outlined, label: 'Save this frame as a picture', onTap: _saveFrame),
                _Btn(icon: Icons.chevron_right_rounded, label: 'Next frame${Device.isDesktop ? ' (.)' : ''}', onTap: () => _step(true)),
                TextButton(onPressed: _toggleFrames, child: const Text('Done')),
              ],
            )
          : null,
    );
    final bar = KeyedSubtree(
      key: _barKey,
      child: _StageBar(
        engine: e,
        store: store,
        transport: transportOf(),
        onUse: _poke,
        title: item.name,
        narrow: !roomy,
        tools: tools,
        lead: muteButton,
        corner: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Btn(icon: Icons.lock_open_rounded, label: 'Lock controls', onTap: lock),
            _Btn(icon: Icons.screen_rotation_rounded, label: 'Rotate', onTap: _toggleRotate),
          ],
        ),
        more: phoneVideo && _i < widget.items.length - 1
            ? TextButton.icon(
                onPressed: _upNext,
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                label: const Text('Up next'),
                iconAlignment: IconAlignment.end,
                icon: Thumb(item: widget.items[_i + 1], store: store, width: 52, badge: false),
              )
            : null,
        atTop: top,
        previewUri: item.uri,
        marks: _marks,
      ),
    );
    // The Centre layout puts the play controls in the middle of the picture, between the side sliders.
    final middle = centre || phoneVideo ? Center(child: transportOf(large: true)) : const SizedBox();

    // Computer: keys, mouse movement shows the controls (the pointer hides with them), wheel changes volume.
    final player = Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: _ui ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _ui ? _armHide() : _poke(),
        child: Listener(
          onPointerSignal: (s) {
            if (s is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed) {
              _zoomBy(math.exp(-s.scrollDelta.dy / 500)); // Ctrl + wheel zooms the picture
            } else if (s is PointerScrollEvent) {
              _setVolume(_volume - s.scrollDelta.dy / 1000);
              _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume / _maxVolume, _volume);
            }
          },
          child: Scaffold(
            backgroundColor: Tokens.stage,
            // The controls sit beside the video's tap and swipe area, not inside it: taps on buttons and drags on the
            // progress bar never count as double-taps or volume and brightness swipes.
            body: Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: studio ? StudioFrame.insets(store) : EdgeInsets.zero,
                  child: Listener(
                    onPointerDown: _fingerDown,
                    onPointerMove: _fingerMove,
                    onPointerUp: _fingerUp,
                    onPointerCancel: _fingerUp,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPressStart: gestures ? _holdStart : null,
                      onLongPressEnd: gestures ? (_) => _holdEnd() : null,
                      onLongPressCancel: gestures ? _holdEnd : null,
                      onDoubleTapDown: gestures ? (d) => _tapX = d.localPosition.dx : null,
                      onDoubleTap: gestures
                          ? () {
                              if (Device.isDesktop) return _toggleFullscreen(); // double-click means full screen on a computer
                              final w = context.size!.width, x = _tapX ?? w / 2;
                              if (x < w / 3) {
                                _skipBy(false);
                              } else if (x > w * 2 / 3) {
                                _skipBy(true);
                              } else {
                                e.playOrPause();
                              }
                            }
                          : null,
                      onHorizontalDragStart: gestures ? (d) => _dragStart(d, Axis.horizontal) : null,
                      onHorizontalDragUpdate: gestures ? _dragUpdate : null,
                      onHorizontalDragEnd: gestures ? _dragEnd : null,
                      onVerticalDragStart: gestures ? (d) => _dragStart(d, Axis.vertical) : null,
                      onVerticalDragUpdate: gestures ? _dragUpdate : null,
                      onVerticalDragEnd: gestures ? _dragEnd : null,
                      child: Stack(
                        key: _picKey,
                        fit: StackFit.expand,
                        children: [
                          Transform.flip(
                            flipX: store.get(S.mirror),
                            flipY: store.get(S.upsideDown),
                            child: shape == null
                                ? e.buildView(look: look, fit: fit)
                                : Center(
                                    child: AspectRatio(
                                      aspectRatio: shape,
                                      child: e.buildView(look: look, fit: fit),
                                    ),
                                  ),
                          ),
                          // The subtitles are drawn here, so they can glide above the controls and be held and slid exactly where they are.
                          if (subtitlesOn)
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (_, c) => Align(
                                  alignment: Alignment.bottomCenter,
                                  child: AnimatedPadding(
                                    duration: st.animate && _subDrag == null ? const Duration(milliseconds: 200) : Duration.zero,
                                    curve: Curves.easeOutCubic,
                                    padding: EdgeInsets.fromLTRB(16, 0, 16, _subBase + c.maxHeight * liftPct / 100 + raise),
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onVerticalDragStart: gestures && _zoom <= 1.001 ? (_) => _subDragStart(store.get(S.subtitleLift)) : null,
                                      onVerticalDragUpdate: gestures && _zoom <= 1.001 ? (d) => _subDragUpdate(d.delta.dy) : null,
                                      onVerticalDragEnd: gestures && _zoom <= 1.001 ? (_) => _subDragEnd() : null,
                                      onVerticalDragCancel: gestures && _zoom <= 1.001 ? _subDragEnd : null,
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: e.buildSubtitles(look: look, area: Size(c.maxWidth, c.maxHeight)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (e.buffering) const Center(child: CircularProgressIndicator()),
                          if (_holding)
                            IgnorePointer(
                              child: SafeArea(
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: Tokens.pad * 2),
                                    child: Glass(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap / 2),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.fast_forward_rounded, size: 20),
                                            const SizedBox(width: Tokens.gap),
                                            Text(formatSpeed(store.get(S.holdSpeed))),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (_skip != null) _SkipFx(event: _skip!, style: store.get(S.skipAnimation)),
                          if (_hint != null) Center(child: _HintPill(hint: _hint!)),
                        ],
                      ),
                    ),
                  ),
                ),
                // Beside the tap and swipe area, like the controls, so its copy button answers at once.
                if (store.get(S.devMode) && store.get(S.devStats))
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: Tokens.pad, top: Tokens.pad * 5),
                        child: StatsOverlay(engine: e, title: item.name),
                      ),
                    ),
                  ),
                if (e.error != null) _ErrorBanner(message: e.error!, onClose: e.dismissError),
                if (_zoom > 1.001)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(top: Tokens.pad * 5),
                        child: Glass(
                          child: TextButton.icon(
                            onPressed: () => _zoomBy(0),
                            icon: const Icon(Icons.zoom_out_map_rounded),
                            label: Text('${_zoom.toStringAsFixed(1)}× · Back to normal size'),
                          ),
                        ),
                      ),
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _ui ? 1 : 0,
                  duration: st.animate ? Duration(milliseconds: _ui ? 120 : 200) : Duration.zero, // quick in, a little slower out
                  // Once faded out, the controls leave the tree: the progress bar and clock stop redrawing the screen.
                  onEnd: () {
                    if (!_ui && mounted) setState(() => _gone = true);
                  },
                  child: _mini
                      ? _miniControls()
                      : studio
                      ? _studio(topRow: topRow, tools: tools, transport: transportOf())
                      : _gone && !_ui
                      ? const SizedBox.expand()
                      // One shared blur pass for all the frosted panels, not one per panel per video frame.
                      : BackdropGroup(
                          child: IgnorePointer(
                            ignoring: !_ui,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // Soft shade so white controls stay readable on bright scenes. Not a touch target.
                                const IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [Colors.black54, Colors.transparent, Colors.transparent, Colors.black54],
                                        stops: [0, 0.22, 0.7, 1],
                                      ),
                                    ),
                                  ),
                                ),
                                SafeArea(
                                  child: Padding(
                                    padding: const EdgeInsets.all(Tokens.pad),
                                    child: _locked
                                        ? Align(
                                            alignment: Alignment.centerRight,
                                            child: Glass(
                                              child: _Btn(icon: Icons.lock_rounded, label: 'Unlock controls', onTap: () => setState(() => _locked = false)),
                                            ),
                                          )
                                        : switch (_layout) {
                                            BarLayout.rail => _rail(toolOf),
                                            BarLayout.free => _free(topRow, transportOf(), tools, roomy),
                                            _ => _controls(topRow: topRow, bar: bar, middle: middle, top: top, beside: roomy),
                                          },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return PopScope(
      canPop: !_locked, // locked: an accidental Back must not close the video
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !mounted) return;
        _poke();
        _showHint(Icons.lock_rounded, 'Locked. Tap the lock to unlock.');
      },
      child: player,
    );
  }

  /// The small window: just play, and on a computer the way back. A phone draws its own buttons over its small window.
  Widget _miniControls() => !Device.isDesktop
      ? const SizedBox.expand()
      : IgnorePointer(
          ignoring: !_ui,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Glass(
                  circle: true,
                  child: _Btn(icon: e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, label: e.playing ? 'Pause' : 'Play', onTap: e.playOrPause),
                ),
              ),
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(Tokens.gap),
                  child: Glass(
                    child: _Btn(icon: Icons.open_in_full_rounded, label: 'Back to the full window', onTap: _toggleMini),
                  ),
                ),
              ),
            ],
          ),
        );

  PlayerTimeline _bar({bool bare = false, bool upright = false}) => PlayerTimeline(
    engine: e,
    store: store,
    onScrub: _poke,
    curved: !upright && store.get(S.progressStyle) == ProgressStyle.curved,
    previewUri: upright ? null : item.uri,
    bare: bare,
    marks: _marks,
  );

  Widget _rail(Widget Function(PlayerAction) toolOf) {
    final left = store.get(S.railLeft);
    final rail = RailControls(
      engine: e,
      timeline: _bar(bare: true, upright: true),
      top: [toolOf(PlayerAction.settings), toolOf(PlayerAction.speed)],
      essential: [
        _Btn(
          icon: e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          label: e.playing ? 'Pause' : 'Play',
          lit: true,
          onTap: () {
            e.playOrPause();
            _poke();
          },
        ),
        _tracksButton(),
        _Btn(icon: Icons.more_horiz_rounded, label: 'More', onTap: _more, dot: _loopA != null || sleepTimer.on),
      ],
      skips: [toolOf(PlayerAction.back), toolOf(PlayerAction.forward)],
      bottom: [
        if (widget.items.length > 1) toolOf(PlayerAction.upNext),
        toolOf(PlayerAction.picture),
        toolOf(Device.isDesktop ? PlayerAction.fullscreen : PlayerAction.rotate),
        _Btn(icon: Icons.swap_horiz_rounded, label: 'Move to the other side', onTap: () => store.set(S.railLeft, !left)),
      ],
    );
    final rest = Expanded(
      child: _controls(
        topRow: Row(
          children: [
            Glass(
              circle: true,
              child: _Btn(icon: Icons.arrow_back_rounded, label: 'Back to library', onTap: () => Navigator.of(context).maybePop()),
            ),
            const SizedBox(width: Tokens.gap),
            Flexible(
              child: Glass(
                padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap),
                child: _TitleBlock(title: item.name, engine: e),
              ),
            ),
          ],
        ),
        bar: const SizedBox(),
        middle: const SizedBox(),
        top: false,
        beside: true,
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: left ? [rail, const SizedBox(width: Tokens.pad), rest] : [rest, const SizedBox(width: Tokens.pad), rail],
    );
  }

  Widget _free(Widget topRow, Widget transport, Widget tools, bool roomy) => Column(
    children: [
      topRow,
      const SizedBox(height: Tokens.gap),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => FreeControls(
            store: store,
            arranging: _arranging,
            onDone: () => _run(PlayerAction.arrange),
            groups: {
              'title': ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * (roomy ? .4 : 1)),
                child: Glass(
                  padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap),
                  child: _TitleBlock(title: item.name, engine: e),
                ),
              ),
              'transport': FittedBox(
                fit: BoxFit.scaleDown,
                child: Glass(child: transport),
              ),
              'timeline': SizedBox(
                width: math.min(box.maxWidth, roomy ? Tokens.barMaxWidth * .75 : box.maxWidth),
                child: Glass(
                  padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap / 2),
                  child: _bar(),
                ),
              ),
              'tools': ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * (roomy ? .55 : 1)),
                child: Glass(
                  child: FittedBox(fit: BoxFit.scaleDown, child: tools),
                ),
              ),
            },
          ),
        ),
      ),
    ],
  );

  /// Hours, minutes, seconds and the frame, as editors write it.
  String _timecode(Duration at) {
    final fps = _fps <= 0 ? 25.0 : _fps, s = at.inMilliseconds / 1000;
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(at.inHours)}:${two(at.inMinutes % 60)}:${two(at.inSeconds % 60)}:${two(((s - s.floor()) * fps).floor())}';
  }

  double _fps = 0;
  String? _fpsFor;

  Widget _studio({required Widget topRow, required Widget tools, required Widget transport}) {
    if (_fpsFor != item.uri && _opened) {
      _fpsFor = item.uri;
      e.stats().then((s) => mounted ? setState(() => _fps = double.tryParse(s['container-fps'] ?? '') ?? 0) : null);
    }
    return StudioFrame(
      store: store,
      top: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 280), // clear of the buttons on both ends
            child: Name(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
          ),
          topRow,
        ],
      ),
      list: _queueList((i) => _play(i)),
      pages: [
        (
          'Audio & subtitles',
          Icons.subtitles_outlined,
          TracksSheet(engine: e, onAddFile: _addSubtitleFile, onAutoSync: _cues == null ? null : _autoSync, status: _syncStatus),
        ),
        ('Picture & sound', Icons.tune_rounded, _TuningSheet(engine: e, store: store, apply: _applyTuning)),
        ('Chapters & bookmarks', Icons.bookmarks_outlined, MarksSheet(engine: e, store: store, uri: item.uri, inPanel: true)),
        ('File details', Icons.info_outline_rounded, FileDetails(key: ValueKey(item.uri), item: item, engine: e)),
      ],
      deck: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 150,
                  child: ValueListenableBuilder(
                    valueListenable: e.position,
                    builder: (context, at, _) =>
                        Text(_timecode(at), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ),
                _Btn(icon: Icons.chevron_left_rounded, label: 'Previous frame', onTap: () => _step(false)),
                Flexible(
                  child: FittedBox(fit: BoxFit.scaleDown, child: transport),
                ),
                _Btn(icon: Icons.chevron_right_rounded, label: 'Next frame', onTap: () => _step(true)),
                const SizedBox(width: Tokens.pad),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(fit: BoxFit.scaleDown, child: tools),
                  ),
                ),
              ],
            ),
          ),
          _bar(bare: true),
          SizedBox(
            height: 52,
            child: StudioLanes(engine: e, marks: _marks, pad: _ArcPainter.pad),
          ),
        ],
      ),
    );
  }

  /// The controls around the picture. On wide screens the volume and brightness sliders run down the edges
  /// beside the panel, so neither squeezes the other; on narrow ones they sit above it.
  Widget _controls({required Widget topRow, required Widget bar, required Widget middle, required bool top, required bool beside}) {
    final sliders = store.get(S.sideSliders);
    final volume = _SideSlider(
      icon: _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: 'Volume',
      value: _volume / _maxVolume,
      max: _maxVolume,
      onChanged: (v) {
        _setVolume(v * _maxVolume);
        _poke();
      },
    );
    final brightness = _SideSlider(
      icon: Icons.light_mode_rounded,
      label: 'Brightness',
      value: _brightness,
      onChanged: (v) {
        _setBrightness(v);
        _poke();
      },
    );
    final resume = _resumedAt == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: Tokens.gap),
            child: _ResumePill(
              at: _resumedAt!,
              onStartOver: () {
                e.seek(Duration.zero);
                setState(() => _resumedAt = null);
              },
            ),
          );
    Widget row(Widget centre) => Row(
      children: [
        // Same sides as the swipes: brightness left, volume right (user's choice, 2026-12-12).
        if (sliders && _canBrightness) ...[brightness, const SizedBox(width: Tokens.pad)],
        Expanded(child: centre),
        if (sliders) ...[const SizedBox(width: Tokens.pad), volume],
      ],
    );
    final full = store.get(S.barLayout) == BarLayout.video; // its progress line runs edge to edge, under the side sliders
    if (beside) {
      return Column(
        children: [
          if (!top) ...[topRow, const SizedBox(height: Tokens.pad)],
          if (top && full) bar,
          Expanded(
            child: row(
              Column(
                children: [
                  if (top && !full) bar,
                  Expanded(child: middle),
                  ?resume,
                  if (!top && !full) bar,
                ],
              ),
            ),
          ),
          if (!top && full) bar,
          if (top) ...[const SizedBox(height: Tokens.pad), topRow],
        ],
      );
    }
    return Column(
      children: [
        top ? bar : topRow,
        // Too narrow for play controls between the sliders: they go centred below them.
        Expanded(
          child: full
              ? row(middle)
              : Column(
                  children: [
                    Expanded(flex: 3, child: row(const SizedBox())),
                    Expanded(flex: 2, child: middle),
                  ],
                ),
        ),
        ?resume,
        top ? topRow : bar,
      ],
    );
  }

  Widget _tracksButton() =>
      _Btn(icon: Icons.subtitles_outlined, label: 'Audio & subtitles', onTap: _tracks, dot: e.audioTracks.length > 1 || e.subtitleTracks.length > 1);
}

class _ResumePill extends StatelessWidget {
  const _ResumePill({required this.at, required this.onStartOver});
  final Duration at;
  final VoidCallback onStartOver;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Glass(
      circle: true,
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5, vertical: Tokens.gap / 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              'Continuing from ${formatTime(at)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurface),
            ),
          ),
          Text('  ·  ', style: TextStyle(color: cs.onSurfaceVariant)),
          TextButton(
            onPressed: onStartOver,
            style: TextButton.styleFrom(foregroundColor: cs.primary),
            child: const Text('Start over'),
          ),
        ],
      ),
    );
  }
}

class _HintPill extends StatelessWidget {
  const _HintPill({required this.hint});
  final (IconData, String, double?, double) hint;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, text, level, units) = hint;
    final color = levelColor(cs.primary, units);
    return Glass(
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5, vertical: Tokens.pad),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color),
              const SizedBox(width: Tokens.gap),
              Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
          if (level != null) ...[
            const SizedBox(height: Tokens.gap),
            SizedBox(
              width: 120,
              child: LevelBar(
                fill: level,
                color: color,
                vertical: false,
                thickness: 5,
                mark: units > 0 && level > 0 && units / level > 1.001,
                markAt: level > 0 ? level / units : .5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Vertical glass slider at the screen edge: brightness left, volume right, the same sides as the swipes.
class _SideSlider extends StatelessWidget {
  const _SideSlider({required this.icon, required this.label, required this.value, required this.onChanged, this.max = 1});
  final IconData icon;
  final String label;
  final double value; // 0–1 along the bar
  final double max; // what the top of the bar means, in units (2 = 200%)
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = levelColor(cs.primary, value * max);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: Glass(
          circle: true,
          padding: const EdgeInsets.symmetric(vertical: Tokens.pad, horizontal: Tokens.gap / 2),
          child: Column(
            children: [
              Expanded(
                child: Semantics(
                  label: tr(label),
                  value: '${(value * max * 100).round()}%',
                  child: LevelBar(fill: value, color: color, vertical: true, thickness: 10, mark: max > 1, markAt: 1 / max, onChanged: onChanged),
                ),
              ),
              const SizedBox(height: Tokens.gap),
              Icon(icon, size: 20, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

/// The colour of a volume or brightness level: the app's colour up to 100%, then warming to orange and deepening to dark red at 200%.
Color levelColor(Color base, double units) {
  if (units <= 1) return base;
  final t = (units - 1).clamp(0.0, 1.0);
  return t < .5 ? Color.lerp(base, const Color(0xFFFF9800), t * 2)! : Color.lerp(const Color(0xFFFF9800), const Color(0xFF9B1111), (t - .5) * 2)!;
}

/// A bar that is filled exactly as far as its level, with a tick at 100% when it can go past it. Drag or tap it to set the level.
class LevelBar extends StatelessWidget {
  const LevelBar({
    super.key,
    required this.fill,
    required this.color,
    required this.vertical,
    required this.thickness,
    this.mark = false,
    this.markAt = .5,
    this.onChanged,
  });
  final double? fill;
  final Color color;
  final bool vertical;
  final double thickness;
  final bool mark;
  final double markAt; // where 100% sits along the bar, 0–1
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final length = vertical ? c.maxHeight : c.maxWidth;
      final f = (fill ?? 0).clamp(0.0, 1.0);
      double at(Offset p) => ((vertical ? 1 - p.dy / length : p.dx / length)).clamp(0.0, 1.0);
      final bar = SizedBox(
        width: vertical ? thickness + 20 : length,
        height: vertical ? length : thickness,
        child: CustomPaint(painter: _LevelPainter(f, color, vertical, thickness, mark, markAt, Theme.of(context).colorScheme.onSurface)),
      );
      if (onChanged == null) return bar;
      return Center(
        // The bar follows the finger almost at once, not after the usual 18 px of travel.
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 2)),
          child: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => onChanged!(at(d.localPosition)),
              onVerticalDragUpdate: vertical ? (d) => onChanged!(at(d.localPosition)) : null,
              onHorizontalDragUpdate: vertical ? null : (d) => onChanged!(at(d.localPosition)),
              child: bar,
            ),
          ),
        ),
      );
    },
  );
}

class _LevelPainter extends CustomPainter {
  _LevelPainter(this.fill, this.color, this.vertical, this.thickness, this.mark, this.markAt, this.ink);
  final double fill, thickness, markAt;
  final Color color, ink;
  final bool vertical, mark;
  @override
  void paint(Canvas canvas, Size size) {
    final len = vertical ? size.height : size.width;
    final r = Radius.circular(thickness / 2);
    final track = vertical ? Rect.fromCenter(center: size.center(Offset.zero), width: thickness, height: len) : Rect.fromLTWH(0, 0, len, thickness);
    canvas.drawRRect(RRect.fromRectAndRadius(track, r), Paint()..color = ink.withValues(alpha: .22));
    if (fill > 0) {
      final part = vertical ? Rect.fromLTRB(track.left, track.bottom - len * fill, track.right, track.bottom) : Rect.fromLTWH(0, 0, len * fill, thickness);
      canvas.drawRRect(RRect.fromRectAndRadius(part, r), Paint()..color = color);
    }
    if (mark) {
      final p = Paint()
        ..color = ink.withValues(alpha: .85)
        ..strokeWidth = 2;
      if (vertical) {
        final y = track.bottom - len * markAt;
        canvas.drawLine(Offset(track.left - 3, y), Offset(track.right + 3, y), p);
      } else {
        final x = len * markAt;
        canvas.drawLine(Offset(x, -2), Offset(x, thickness + 2), p);
      }
    }
  }

  @override
  bool shouldRepaint(_LevelPainter o) => o.fill != fill || o.color != color || o.mark != mark || o.markAt != markAt;
}

/// The speed button: a gauge icon, with the speed in a small badge when it isn't normal.
class _SpeedButton extends StatelessWidget {
  const _SpeedButton({required this.rate, required this.onTap});
  final double rate;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final normal = (rate * 100).round() == 100;
    return Semantics(
      label: tr('Playback speed ${formatSpeed(rate)}'),
      button: true,
      child: Tooltip(
        message: tr('Playback speed'),
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(Icons.speed_rounded),
                if (!normal)
                  Positioned(
                    right: 2,
                    bottom: 6,
                    child: Text(
                      formatSpeed(rate).replaceAll('×', ''),
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Video name and the clock time it will end, left of the transport.
class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.title, required this.engine, this.lines = 1});
  final String title;
  final int lines;
  final PlaybackEngine engine;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lines == 1)
          Marquee(title, style: tt.titleSmall?.copyWith(color: cs.onSurface))
        else
          Text(
            title,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: tt.titleSmall?.copyWith(color: cs.onSurface),
          ),
        ValueListenableBuilder(
          valueListenable: engine.position,
          builder: (context, pos, _) {
            final left = engine.duration - pos;
            if (engine.duration <= Duration.zero || left <= Duration.zero) return const SizedBox();
            final chapter = chapterAt(engine.chapters, pos)?.title;
            final end = DateTime.now().add(left * (1 / (engine.rate <= 0 ? 1 : engine.rate)));
            final at = MaterialLocalizations.of(context)
                .formatTimeOfDay(TimeOfDay.fromDateTime(end), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
            return Text(
              chapter == null ? 'Ends at $at' : '$chapter  ·  Ends at $at',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            );
          },
        ),
      ],
    );
  }
}

/// Approved bottom panel: timeline (straight or curved) with times at its ends, transport centred.
/// Play, pause and skip (or the frame-by-frame controls), shared by every bar layout.
class _Transport extends StatelessWidget {
  const _Transport({
    required this.engine,
    required this.store,
    required this.onSkip,
    required this.onUse,
    required this.onPrev,
    required this.onNext,
    required this.showPrevNext,
    this.frames,
    this.large = false,
    this.onVideo = false,
    this.plain = false,
  });
  final PlaybackEngine engine;
  final AppStore store;
  final void Function(bool forward) onSkip;
  final VoidCallback onUse;
  final VoidCallback? onPrev, onNext;
  final bool showPrevNext;
  final Widget? frames;
  final bool large; // the Centre layout: bigger, in the middle of the picture
  final bool onVideo; // drawn straight on the picture (white) rather than on the panel
  final bool plain; // video-site look: just previous, play and next

  @override
  Widget build(BuildContext context) {
    if (frames != null) return frames!;
    final e = engine, st = ShowBoStyle.of(context), cs = Theme.of(context).colorScheme;
    final skip = store.get(S.skipSeconds);
    final curved = store.get(S.progressStyle) == ProgressStyle.curved;
    final scale = large ? Tokens.centreScale : 1.0;
    final (back, fwd) = switch (skip) {
      5 => (Icons.replay_5_rounded, Icons.forward_5_rounded),
      10 => (Icons.replay_10_rounded, Icons.forward_10_rounded),
      30 => (Icons.replay_30_rounded, Icons.forward_30_rounded),
      _ => (Icons.fast_rewind_rounded, Icons.fast_forward_rounded),
    };
    Widget btn(IconData icon, String label, VoidCallback? onTap) =>
        IconButton(tooltip: tr(label), iconSize: st.icon * scale, color: onVideo ? Colors.white : cs.onSurface, onPressed: onTap, icon: Icon(icon));
    if (plain && large) {
      Widget round(IconData icon, String label, VoidCallback? onTap, double size) => IconButton(
        tooltip: tr(label),
        iconSize: size * .55,
        color: Colors.white,
        disabledColor: Colors.white38,
        style: IconButton.styleFrom(backgroundColor: Colors.black45, disabledBackgroundColor: Colors.black26, fixedSize: Size.square(size)),
        onPressed: onTap,
        icon: Icon(icon),
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showPrevNext) round(Icons.skip_previous_rounded, 'Previous video', onPrev, st.playSize),
          const SizedBox(width: Tokens.pad * 3),
          round(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, e.playing ? 'Pause' : 'Play', () {
            e.playOrPause();
            onUse();
          }, st.playSize * 1.4),
          const SizedBox(width: Tokens.pad * 3),
          if (showPrevNext) round(Icons.skip_next_rounded, 'Next video', onNext, st.playSize),
        ],
      );
    }
    if (plain) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onPrev != null) btn(Icons.skip_previous_rounded, 'Previous video', onPrev),
          btn(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, e.playing ? 'Pause' : 'Play', () {
            e.playOrPause();
            onUse();
          }),
          if (onNext != null) btn(Icons.skip_next_rounded, 'Next video', onNext),
        ],
      );
    }
    final play = Padding(
      padding: EdgeInsets.symmetric(horizontal: Tokens.pad * scale),
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: cs.primary.withValues(alpha: curved ? 0.9 : 0.5),
            width: curved ? 2.5 : 1.5,
          ),
          boxShadow: st.animate
              ? [
                  BoxShadow(
                    color: cs.primary.withValues(alpha: curved ? 0.6 : 0.35),
                    blurRadius: curved ? 22 : 14,
                  ),
                ]
              : null,
        ),
        child: SizedBox.square(
          dimension: st.playSize * scale,
          child: IconButton(
            style: IconButton.styleFrom(backgroundColor: cs.primary.withValues(alpha: 0.22)),
            tooltip: tr(e.playing ? 'Pause' : 'Play'),
            iconSize: st.icon * 1.4 * scale,
            color: Colors.white,
            icon: Icon(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            onPressed: () {
              e.playOrPause();
              onUse();
            },
          ),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showPrevNext) btn(Icons.skip_previous_rounded, 'Previous video', onPrev),
        btn(back, 'Back $skip seconds', () => onSkip(false)),
        play,
        btn(fwd, 'Forward $skip seconds', () => onSkip(true)),
        if (showPrevNext) btn(Icons.skip_next_rounded, 'Next video', onNext),
      ],
    );
  }
}

/// The bottom (or top) control panel, in the layout the user picked in Settings.
class _StageBar extends StatelessWidget {
  const _StageBar({
    required this.engine,
    required this.store,
    required this.transport,
    required this.onUse,
    required this.title,
    required this.narrow,
    required this.tools,
    required this.lead,
    required this.corner,
    this.more,
    required this.atTop,
    this.previewUri,
    this.marks = const TimelineMarks(),
  });
  final TimelineMarks marks;
  final PlaybackEngine engine;
  final AppStore store;
  final Widget transport;
  final VoidCallback onUse;
  final String title;
  final bool narrow; // a phone held upright: the title gets its own line and the tools their own row
  final Widget tools;
  final Widget corner; // phones, video-site look: lock and rotate beside the clock
  final Widget? more; // ... and the way to the next video
  final Widget lead; // the video-site look keeps mute on the left, by the clock
  final bool atTop; // the panel is at the top of the screen
  final String? previewUri; // the video, for pictures above the progress bar while seeking

  @override
  Widget build(BuildContext context) {
    final e = engine;
    final curved = store.get(S.progressStyle) == ProgressStyle.curved;
    final timeline = PlayerTimeline(
      engine: e,
      store: store,
      onScrub: onUse,
      curved: curved,
      previewUri: previewUri,
      marks: marks,
      bare: store.get(S.barLayout) == BarLayout.video,
    );
    Widget panel(List<Widget> children) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Tokens.barMaxWidth),
      child: Glass(
        padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, Tokens.pad, Tokens.pad * 1.5, Tokens.gap),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
    // Wide: title on the left and tools on the right. Upright phone: the title on its own line above the
    // progress bar (up to two lines) and the tools on their own row below it.
    final head = narrow
        ? Padding(
            padding: const EdgeInsets.only(bottom: Tokens.gap / 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _TitleBlock(title: title, engine: e, lines: 2),
            ),
          )
        : null;
    final info = narrow
        ? FittedBox(fit: BoxFit.scaleDown, child: tools)
        : Row(
            children: [
              Expanded(
                child: _TitleBlock(title: title, engine: e),
              ),
              const SizedBox(width: Tokens.pad),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(child: tools),
                ),
              ),
            ],
          );
    return switch (store.get(S.barLayout)) {
      BarLayout.classic =>
        narrow
            ? panel([?head, timeline, transport, info])
            : panel([
                timeline,
                Row(
                  children: [
                    Expanded(
                      child: _TitleBlock(title: title, engine: e),
                    ),
                    transport,
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(child: tools),
                      ),
                    ),
                  ],
                ),
              ]),
      // The last three have their own frames (player_layouts.dart); this is what Studio falls back to on a small screen.
      BarLayout.stacked || BarLayout.rail || BarLayout.free || BarLayout.studio => panel([?head, transport, timeline, info]),
      BarLayout.floating => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!atTop) ...[transport, const SizedBox(height: Tokens.gap)],
          panel([?head, timeline, info]),
          if (atTop) ...[const SizedBox(height: Tokens.gap), transport],
        ],
      ),
      BarLayout.centre => panel([?head, timeline, info]), // the play controls sit in the middle of the picture
      // Like a video site. PC: the line across the width, one flat row under it. Phone: time, the line, then a pill of actions.
      BarLayout.video => _OnPicture(
        child: Builder(
          builder: (context) {
            final clock = ValueListenableBuilder<Duration>(
              valueListenable: e.position,
              builder: (context, pos, _) {
                final end = store.get(S.timeDisplay) == TimeDisplay.remaining ? '−${formatTime(e.duration - pos)}' : formatTime(e.duration);
                return Text(
                  '${formatTime(pos)} / $end',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white, fontFeatures: const [FontFeature.tabularFigures()]),
                );
              },
            );
            Widget pill(Widget child) => DecoratedBox(
              decoration: const ShapeDecoration(color: Colors.black45, shape: StadiumBorder()),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Tokens.gap),
                child: child,
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: Device.isDesktop
                  ? [
                      timeline,
                      Row(
                        children: [
                          transport,
                          lead,
                          clock,
                          const SizedBox(width: Tokens.pad),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(fit: BoxFit.scaleDown, child: tools),
                            ),
                          ),
                        ],
                      ),
                    ]
                  : [
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: Tokens.pad),
                            child: clock,
                          ),
                          const Spacer(),
                          corner,
                        ],
                      ),
                      timeline,
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: pill(Row(mainAxisSize: MainAxisSize.min, children: [lead, tools])),
                              ),
                            ),
                          ),
                          if (more != null) ...[const SizedBox(width: Tokens.gap), pill(more!)],
                        ],
                      ),
                    ],
            );
          },
        ),
      ),
    };
  }
}

/// White icons and text for controls drawn straight on the picture, whatever the theme.
class _OnPicture extends StatelessWidget {
  const _OnPicture({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Theme(
      data: t.copyWith(
        colorScheme: t.colorScheme.copyWith(onSurface: Colors.white, onSurfaceVariant: Colors.white70),
        sliderTheme: t.sliderTheme.copyWith(inactiveTrackColor: Colors.white30),
      ),
      child: child,
    );
  }
}

class PlayerTimeline extends StatefulWidget {
  const PlayerTimeline({
    super.key,
    required this.engine,
    required this.store,
    required this.onScrub,
    required this.curved,
    this.previewUri,
    this.bare = false,
    this.marks = const TimelineMarks(),
  });
  final TimelineMarks marks; // chapters, bookmarks and the A–B loop, drawn on the bar
  final bool bare; // no clock under the bar (the caller shows the time itself)
  final PlaybackEngine engine;
  final AppStore store;
  final VoidCallback onScrub;
  final bool curved;
  final String? previewUri; // a video: show its picture above the playhead while seeking
  @override
  State<PlayerTimeline> createState() => _PlayerTimelineState();
}

class _PlayerTimelineState extends State<PlayerTimeline> {
  double? _drag; // ms while the finger is down, so the thumb doesn't jump back to the playhead
  double? _landing; // ms just sought to: shown until the player reports it got there, so the thumb doesn't bounce back first
  DateTime _landingUntil = DateTime(0);

  // seek preview: one picture request at a time, the newest wanted second next
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _pictures = <int, Uint8List?>{};
  int? _want, _shown;
  double? _hover; // desktop: where the mouse rests over the bar (ms); shows the preview without seeking
  bool _loading = false, _slow = false; // slow: this file's pictures take long to read, so none are fetched

  void _scrubTo(double ms) {
    setState(() => _drag = ms);
    widget.engine.scrub(Duration(milliseconds: ms.round())); // the picture follows the finger
    widget.onScrub();
    _showPreview(ms);
  }

  void _showPreview(double ms) {
    if (widget.previewUri == null) return;
    if (!_portal.isShowing) _portal.show();
    if (_slow) return; // the time still shows; pictures are skipped for this file
    _want = ms ~/ 1000;
    _load();
  }

  void _hoverAt(double x, double width, double max) {
    if (_drag != null || max <= 0) return;
    final pad = _ArcPainter.pad;
    final ms = ((x - pad) / (width - pad * 2)).clamp(0.0, 1.0) * max;
    setState(() => _hover = ms);
    widget.onScrub(); // keeps the controls up while pointing at the bar
    _showPreview(ms);
  }

  void _hoverEnd() {
    setState(() => _hover = null);
    if (_drag == null) _portal.hide();
  }

  Future<void> _load() async {
    final uri = widget.previewUri, want = _want;
    if (_loading || uri == null || want == null) return;
    if (_pictures.containsKey(want)) {
      if (_pictures[want] != null) setState(() => _shown = want);
      return;
    }
    _loading = true;
    final took = Stopwatch()..start();
    final pic = await Device.frameAt(uri, Duration(seconds: want));
    _loading = false;
    // Reading pictures competes with playback for the disk; if this file is slow to read, stop asking.
    if (took.elapsedMilliseconds > 1500) _slow = true;
    if (!mounted || uri != widget.previewUri) return;
    if (_pictures.length > 120) _pictures.remove(_pictures.keys.first);
    _pictures[want] = pic;
    if (pic != null) setState(() => _shown = want);
    if (_want != want) _load();
  }

  @override
  void didUpdateWidget(PlayerTimeline old) {
    super.didUpdateWidget(old);
    if (old.previewUri != widget.previewUri) {
      _pictures.clear();
      _shown = null;
      _slow = false;
    }
  }

  void _seekFrom(double x, double width, double max) {
    final pad = _ArcPainter.pad;
    final f = ((x - pad) / (width - pad * 2)).clamp(0.0, 1.0);
    _scrubTo(f * max);
  }

  void _commit() {
    if (_drag != null) {
      widget.engine.seek(Duration(milliseconds: _drag!.round()));
      _landing = _drag;
      _landingUntil = DateTime.now().add(const Duration(seconds: 2)); // a seek that never lands must not freeze the thumb
    }
    setState(() => (_drag = null, _want = null));
    if (_hover == null) _portal.hide();
  }

  /// The picture and time that float above the playhead while seeking.
  Widget _preview(double frac, double width, Duration at) {
    final pic = _shown == null ? null : _pictures[_shown];
    final t = Theme.of(context);
    const w = Tokens.previewWidth, pad = _ArcPainter.pad;
    // Align: the overlay would otherwise stretch the preview to the whole screen, pushing it off the top.
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomCenter,
        offset: Offset((pad + frac * (width - pad * 2)).clamp(w / 2, math.max(w / 2, width - w / 2)), -Tokens.gap),
        child: IgnorePointer(
          child: SizedBox(
            width: w,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (pic != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(Tokens.radiusSm),
                    child: DecoratedBox(
                      decoration: const BoxDecoration(color: Colors.black),
                      child: Image.memory(pic, width: w, fit: BoxFit.contain, gaplessPlayback: true),
                    ),
                  ),
                const SizedBox(height: Tokens.gap / 2),
                DecoratedBox(
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(Tokens.radiusSm)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Tokens.gap, vertical: Tokens.gap / 2),
                    child: Text(
                      formatTime(at),
                      style: t.textTheme.labelLarge?.copyWith(color: Colors.white, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), st = ShowBoStyle.of(context);
    final style = t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]);
    final remaining = widget.store.get(S.timeDisplay) == TimeDisplay.remaining;
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.engine.position,
      builder: (context, pos, _) {
        final max = widget.engine.duration.inMilliseconds.toDouble();
        if (_landing != null && ((pos.inMilliseconds - _landing!).abs() < 1000 || DateTime.now().isAfter(_landingUntil))) _landing = null;
        final v = (_drag ?? _landing ?? pos.inMilliseconds.toDouble()).clamp(0.0, max > 0 ? max : 0.0);
        final frac = max > 0 ? v / max : 0.0;
        final now = Duration(milliseconds: v.round());
        final pointed = _drag ?? _hover; // the preview follows the drag, or the mouse
        final previewFrac = pointed != null && max > 0 ? (pointed / max).clamp(0.0, 1.0) : frac;
        final previewAt = pointed != null ? Duration(milliseconds: pointed.round()) : now;
        final right = remaining ? '−${formatTime(widget.engine.duration - now)}' : formatTime(widget.engine.duration);
        final track = widget.curved
            ? LayoutBuilder(
                builder: (context, c) => Semantics(
                  slider: true,
                  label: tr('Position'),
                  value: formatTime(now),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: max > 0 ? (d) => _seekFrom(d.localPosition.dx, c.maxWidth, max) : null,
                    onHorizontalDragUpdate: max > 0 ? (d) => _seekFrom(d.localPosition.dx, c.maxWidth, max) : null,
                    onHorizontalDragEnd: max > 0 ? (_) => _commit() : null,
                    onTapUp: max > 0
                        ? (d) {
                            _seekFrom(d.localPosition.dx, c.maxWidth, max);
                            _commit();
                          }
                        : null,
                    child: CustomPaint(
                      size: Size(c.maxWidth, 54),
                      painter: _ArcPainter(
                        progress: frac,
                        color: t.colorScheme.primary,
                        rest: t.colorScheme.onSurface.withValues(alpha: 0.22),
                        thickness: st.timeline,
                        glow: st.animate,
                      ),
                    ),
                  ),
                ),
              )
            : Slider(
                value: v,
                max: max > 0 ? max : 1,
                semanticFormatterCallback: (x) => formatTime(Duration(milliseconds: x.round())),
                onChanged: max > 0 ? _scrubTo : null,
                onChangeEnd: (x) {
                  _drag = x;
                  _commit();
                },
              );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, c) => OverlayPortal(
                controller: _portal,
                overlayChildBuilder: (_) => _preview(previewFrac, c.maxWidth, previewAt),
                child: CompositedTransformTarget(
                  link: _link,
                  child: MouseRegion(
                    onHover: (h) => _hoverAt(h.localPosition.dx, c.maxWidth, max),
                    onExit: (_) => _hoverEnd(),
                    child: widget.marks.isEmpty || max <= 0
                        ? track
                        : CustomPaint(
                            foregroundPainter: _MarksPainter(
                              widget.marks,
                              max,
                              curved: widget.curved,
                              color: t.colorScheme.onSurface,
                              accent: t.colorScheme.primary,
                            ),
                            child: track,
                          ),
                  ),
                ),
              ),
            ),
            if (!widget.bare)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Tokens.gap),
                child: Row(
                  children: [
                    Text(formatTime(now), style: style),
                    const Spacer(),
                    Text(right, style: style),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The optional curved progress bar: a glowing arc with the playhead riding along it.
class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.progress, required this.color, required this.rest, required this.thickness, required this.glow});
  static const pad = 14.0;
  final double progress, thickness;
  final Color color, rest;
  final bool glow;

  // Quadratic curve whose control point sits at mid-width, so x moves linearly with t and taps map straight to time.
  static Offset _at(Size s, double t) {
    final p0 = Offset(pad, s.height - pad), p1 = Offset(s.width / 2, -s.height * 0.35), p2 = Offset(s.width - pad, s.height - pad);
    final u = 1 - t;
    return p0 * (u * u) + p1 * (2 * u * t) + p2 * (t * t);
  }

  Path _path(Size s, double from, double to) {
    final p = Path()..moveTo(_at(s, from).dx, _at(s, from).dy);
    final steps = math.max(2, ((to - from) * 80).ceil());
    for (var i = 1; i <= steps; i++) {
      final o = _at(s, from + (to - from) * i / steps);
      p.lineTo(o.dx, o.dy);
    }
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = thickness;
    canvas.drawPath(_path(size, 0, 1), line..color = rest);
    if (progress > 0) {
      final done = _path(size, 0, progress);
      if (glow) {
        canvas.drawPath(
          done,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = thickness * 3
            ..color = color.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
      }
      canvas.drawPath(done, line..color = color);
    }
    final knob = _at(size, progress);
    if (glow) {
      canvas.drawCircle(
        knob,
        thickness + 9,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawCircle(knob, thickness + 4, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_ArcPainter o) => o.progress != progress || o.color != color || o.thickness != thickness || o.glow != glow;
}

/// Chapter starts as small gaps, bookmarks as dots and the A–B loop as a band, on the straight or the curved bar.
class _MarksPainter extends CustomPainter {
  _MarksPainter(this.marks, this.max, {required this.curved, required this.color, required this.accent});
  final TimelineMarks marks;
  final double max; // ms
  final bool curved;
  final Color color, accent;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(Duration d) {
      final t = (d.inMilliseconds / max).clamp(0.0, 1.0);
      return curved ? _ArcPainter._at(size, t) : Offset(_ArcPainter.pad + t * (size.width - _ArcPainter.pad * 2), size.height / 2);
    }

    final paint = Paint()
      ..color = accent
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    if (marks.loop case (final a, final b)) {
      for (final edge in [a, ?b]) {
        canvas.drawLine(at(edge) - const Offset(0, 9), at(edge) + const Offset(0, 9), paint);
      }
      if (b != null && !curved) canvas.drawLine(at(a) + const Offset(0, 9), at(b) + const Offset(0, 9), paint);
    }
    paint
      ..color = color
      ..strokeWidth = 2;
    for (final c in marks.chapters.where((c) => c.start > Duration.zero)) {
      canvas.drawLine(at(c.start) - const Offset(0, 5), at(c.start) + const Offset(0, 5), paint);
    }
    for (final b in marks.bookmarks) {
      canvas.drawCircle(at(b) - const Offset(0, 11), 3.5, paint..color = accent);
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) => true; // rebuilt with the clock anyway, four times a second at most
}

/// Feedback for skipping, in the style the user picked.
class _SkipFx extends StatefulWidget {
  const _SkipFx({required this.event, required this.style});
  final _SkipEvent event;
  final SkipAnimation style;
  @override
  State<_SkipFx> createState() => _SkipFxState();
}

class _SkipFxState extends State<_SkipFx> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 750))..forward();

  @override
  void didUpdateWidget(_SkipFx old) {
    super.didUpdateWidget(old);
    if (old.event.tick != widget.event.tick) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.style == SkipAnimation.off) return const SizedBox();
    final cs = Theme.of(context).colorScheme;
    final fwd = widget.event.forward;
    final label = '${fwd ? '+' : '−'}${widget.event.total} s';
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          final fade = t < 0.75 ? 1.0 : 1 - (t - 0.75) / 0.25;
          if (_c.isCompleted) return const SizedBox();
          switch (widget.style) {
            case SkipAnimation.simple:
              return Center(
                child: Opacity(
                  opacity: fade,
                  child: Glass(
                    circle: true,
                    padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5, vertical: Tokens.gap),
                    child: Text(label, style: Theme.of(context).textTheme.titleMedium),
                  ),
                ),
              );
            case SkipAnimation.pulse:
              final s = 0.7 + 0.5 * Curves.elasticOut.transform(math.min(1, t * 1.6));
              return Align(
                alignment: Alignment(fwd ? 0.6 : -0.6, 0),
                child: Opacity(
                  opacity: fade,
                  child: Transform.scale(
                    scale: s,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(Tokens.pad * 1.5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: cs.primary.withValues(alpha: 0.3),
                            border: Border.all(color: cs.primary, width: 2),
                          ),
                          child: Icon(fwd ? Icons.forward_rounded : Icons.replay_rounded, color: Colors.white, size: 40),
                        ),
                        const SizedBox(height: Tokens.gap),
                        Text(
                          label,
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)]),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            case SkipAnimation.arrows:
              final slide = Curves.easeOutCubic.transform(t);
              return Align(
                alignment: Alignment((fwd ? 1 : -1) * (0.15 + 0.5 * slide), 0),
                child: Opacity(
                  opacity: fade,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        fwd ? Icons.keyboard_double_arrow_right_rounded : Icons.keyboard_double_arrow_left_rounded,
                        size: 84,
                        color: cs.primary,
                        shadows: const [Shadow(blurRadius: 16)],
                      ),
                      Text(
                        label,
                        style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)]),
                      ),
                    ],
                  ),
                ),
              );
            case SkipAnimation.ripple:
            case SkipAnimation.off:
              return LayoutBuilder(
                builder: (context, c) {
                  final r = c.maxHeight * (0.55 + 0.5 * Curves.easeOutCubic.transform(t));
                  return Stack(
                    children: [
                      // Half-moon glow growing from the tapped edge.
                      Positioned(
                        left: fwd ? c.maxWidth - r * 0.62 : -r * 1.38,
                        top: c.maxHeight / 2 - r,
                        width: r * 2,
                        height: r * 2,
                        child: Opacity(
                          opacity: fade * 0.9,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [cs.primary.withValues(alpha: 0.38), cs.primary.withValues(alpha: 0.12), Colors.transparent],
                                stops: const [0, 0.7, 1],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment(fwd ? 0.72 : -0.72, 0),
                        child: Opacity(
                          opacity: fade,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Three chevrons light up one after another in the skip direction.
                                  for (var i = 0; i < 3; i++)
                                    Opacity(
                                      opacity: (math.sin((t * 3 - (fwd ? i : 2 - i) * 0.35) * math.pi).clamp(0.0, 1.0)) * 0.9 + 0.1,
                                      child: Icon(fwd ? Icons.chevron_right_rounded : Icons.chevron_left_rounded, size: 34, color: Colors.white),
                                    ),
                                ],
                              ),
                              Text(
                                label,
                                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)]),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
          }
        },
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({required this.icon, required this.label, required this.onTap, this.dot = false, this.lit = false});
  final bool lit; // a switch that is on
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tr(label),
      iconSize: ShowBoStyle.of(context).icon,
      color: lit ? cs.primary : cs.onSurface,
      isSelected: lit ? true : null,
      onPressed: onTap,
      icon: Badge(isLabelVisible: dot, smallSize: Tokens.dot, backgroundColor: cs.primary, child: Icon(icon)),
    );
  }
}

/// The single Audio & subtitles chooser: audio track, subtitle track, second subtitle, and sync.
class TracksSheet extends StatelessWidget {
  const TracksSheet({super.key, required this.engine, this.onAddFile, this.onAutoSync, this.status});
  final PlaybackEngine engine;
  final VoidCallback? onAddFile; // pick a subtitle file
  final VoidCallback? onAutoSync; // sync the added file with the speech again
  final ValueListenable<String?>? status; // what auto sync is doing or found

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final e = engine;
        final second = e.subtitleTracks.where((s) => s.id != e.subtitleId).toList();
        Widget sync(String label, Duration d, ValueChanged<Duration> set) => ListTile(
          title: Text(label),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(tooltip: tr('$label earlier'), icon: const Icon(Icons.remove_rounded), onPressed: () => set(d - const Duration(milliseconds: 100))),
              SizedBox(width: 64, child: Text('${(d.inMilliseconds / 1000).toStringAsFixed(1)} s', textAlign: TextAlign.center)),
              IconButton(tooltip: tr('$label later'), icon: const Icon(Icons.add_rounded), onPressed: () => set(d + const Duration(milliseconds: 100))),
            ],
          ),
        );
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: Tokens.pad),
              children: [
                const SectionHeader('Audio', icon: Icons.volume_up_rounded),
                if (e.audioTracks.length > 1)
                  for (final a in e.audioTracks) RadioRow(a.label, e.audioId == a.id, () => e.selectAudio(a.id), detail: a.detail)
                else
                  Note(e.audioTracks.isEmpty ? 'This file has no audio.' : 'This file has one audio track.'),
                sync('Audio sync', e.audioDelay, e.setAudioDelay),
                const SectionHeader('Subtitles', icon: Icons.closed_caption_outlined),
                if (e.subtitleTracks.isEmpty)
                  const Note('This file has no subtitles.')
                else ...[
                  RadioRow('Off', e.subtitleId == null, () => e.selectSubtitle(null)),
                  for (final s in e.subtitleTracks) RadioRow(s.label, e.subtitleId == s.id, () => e.selectSubtitle(s.id), detail: s.detail),
                  sync('Subtitle sync', e.subtitleDelay, e.setSubtitleDelay),
                ],
                if (onAddFile != null)
                  ListTile(
                    leading: const Icon(Icons.note_add_outlined),
                    title: const Text('Add a subtitle file'),
                    subtitle: const Text('SRT, VTT, ASS or SSA. Timed to the speech automatically.'),
                    onTap: onAddFile,
                  ),
                if (onAutoSync != null)
                  ListTile(leading: const Icon(Icons.auto_fix_high_rounded), title: const Text('Sync with the speech again'), onTap: onAutoSync),
                if (status != null) ValueListenableBuilder(valueListenable: status!, builder: (_, s, _) => s == null ? const SizedBox() : Note(s)),
                if (e.subtitleId != null && second.isNotEmpty) ...[
                  const SectionHeader('Second subtitle', icon: Icons.subtitles_outlined),
                  RadioRow('None', e.secondarySubtitleId == null, () => e.selectSecondarySubtitle(null)),
                  for (final s in second)
                    RadioRow(s.label, e.secondarySubtitleId == s.id, () => e.selectSecondarySubtitle(s.id), detail: 'Shown under the first'),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Picture adjustments, fit and sound (equalizer, levelling). Saved, and applied to every video.
class _TuningSheet extends StatelessWidget {
  const _TuningSheet({required this.engine, required this.store, required this.apply});
  final PlaybackEngine engine;
  final AppStore store;
  final Future<void> Function() apply;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      Widget pic(String label, IntSetting s) => SliderRow(
        label: label,
        value: store.get(s).toDouble(),
        min: -100,
        max: 100,
        divisions: 40,
        fallback: 0,
        format: (v) => v.round().toString(),
        onChanged: (v) {
          store.set(s, v.round());
          apply();
        },
      );
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: ListView(
            shrinkWrap: true,
            children: [
              const SectionHeader('Picture', icon: Icons.image_outlined),
              ChoiceRow<VideoFit>(
                label: 'Fit',
                value: store.get(S.fit),
                options: const [
                  (VideoFit.fit, 'Fit'),
                  (VideoFit.fill, 'Fill & crop'),
                  (VideoFit.stretch, 'Stretch'),
                  (VideoFit.wide, '16:9'),
                  (VideoFit.tv, '4:3'),
                  (VideoFit.cinema, '21:9'),
                ],
                onChanged: (v) => store.set(S.fit, v),
              ),
              SwitchListTile(title: const Text('Mirror'), value: store.get(S.mirror), onChanged: (v) => store.set(S.mirror, v)),
              SwitchListTile(title: const Text('Upside down'), value: store.get(S.upsideDown), onChanged: (v) => store.set(S.upsideDown, v)),
              pic('Brightness', S.brightness),
              pic('Contrast', S.contrast),
              pic('Saturation', S.saturation),
              pic('Gamma', S.gamma),
              pic('Hue', S.hue),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    store.reset(S.picture);
                    apply();
                  },
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: const Text('Reset picture'),
                ),
              ),
              const SectionHeader('Sound', icon: Icons.graphic_eq_rounded),
              ListTile(
                leading: const Icon(Icons.equalizer_rounded),
                title: const Text('Equalizer'),
                subtitle: Text(store.get(S.eqOn) ? '10 bands, presets, bass, balance, width' : 'Off'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => EqualizerSheet.show(context, store, apply),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.compress_rounded),
                title: const Text('Even out loudness'),
                subtitle: const Text('Quiet talking up, loud scenes down. Starts a little after a film opens, once its sound has been measured.'),
                value: store.get(S.evenVolume),
                onChanged: (v) => store.set(S.evenVolume, v),
              ),
              const SizedBox(height: Tokens.pad),
            ],
          ),
        ),
      );
    },
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onClose});
  final String message;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Align(
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.all(Tokens.pad),
          child: Glass(
            padding: const EdgeInsets.all(Tokens.pad),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: cs.error),
                const SizedBox(width: Tokens.gap),
                Flexible(
                  child: Text(message, style: TextStyle(color: cs.onSurface)),
                ),
                IconButton(tooltip: tr('Close'), icon: const Icon(Icons.close_rounded), onPressed: onClose),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
