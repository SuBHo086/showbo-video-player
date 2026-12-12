import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart' hide Thumb;
import 'package:flutter/services.dart';

import '../engine/playback_engine.dart';
import '../library/library.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'equalizer_sheet.dart';
import 'library_screen.dart' show deleteVideos, Thumb;
import 'tokens.dart';
import 'widgets.dart';

const _speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

enum _Drag { seek, brightness, volume }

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
  bool _ui = true, _sheet = false, _locked = false, _wasPlaying = false, _endHandled = false;
  bool? _rotate; // the rotate button's choice for this video: true landscape, false portrait
  bool? _appliedLand = false; // sentinel: false≠null so the first apply always runs
  Timer? _hide, _hintTimer, _resumeTimer;
  (IconData, String, double?)? _hint; // icon, text, level 0–1
  Duration? _resumedAt;
  DateTime _lastSave = DateTime.now();
  double _volume = 0.5, _brightness = 0.5;
  String? _lastSub; // the subtitle the one-tap button brings back
  bool _canBrightness = true, _fullscreen = false;
  final _keys = FocusNode(debugLabel: 'player keys');

  // gesture state
  _Drag? _drag;
  double _dragStartX = 0;
  Duration _seekTo = Duration.zero, _seekBase = Duration.zero;
  double? _tapX;
  _SkipEvent? _skip;
  DateTime _lastSkip = DateTime(0);

  @override
  void initState() {
    super.initState();
    e.addListener(_onEngine);
    e.position.addListener(_onPosition);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    Device.volume().then((v) => _volume = v);
    Device.brightness().then((v) => _brightness = v ?? 0.5);
    Device.brightnessSupported().then((ok) {
      if (mounted && !ok) setState(() => _canBrightness = false);
    });
    _play(_i);
  }

  @override
  void dispose() {
    _save();
    e.removeListener(_onEngine);
    e.position.removeListener(_onPosition);
    _hide?.cancel();
    _hintTimer?.cancel();
    _resumeTimer?.cancel();
    e.close();
    SystemChrome.setPreferredOrientations([]); // back to following the phone
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    Device.setBrightness(null);
    if (_fullscreen) Device.setFullscreen(false);
    _keys.dispose();
    super.dispose();
  }

  Future<void> _play(int i) async {
    if (e.hasMedia) _save();
    setState(() {
      _i = i;
      _rotate = null;
      _endHandled = false;
      _resumedAt = null;
    });
    final start = store.get(S.resume) ? store.positionOf(item.uri) : null;
    await e.open(Uri.parse(item.uri), title: item.name, start: start);
    await _applyTuning();
    await e.setRate(store.get(S.defaultSpeed));
    if (!mounted) return;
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

  void _save() {
    if (e.duration > Duration.zero) store.savePosition(item.uri, e.position.value, e.duration);
    _lastSave = DateTime.now();
  }

  void _onPosition() {
    if (DateTime.now().difference(_lastSave) > const Duration(seconds: 5)) _save();
  }

  void _onEngine() {
    if (!mounted) return;
    setState(() {});
    _applyOrientation();
    if (_wasPlaying && !e.playing) _save(); // paused
    _wasPlaying = e.playing;
    if (_ui && e.playing && !(_hide?.isActive ?? false)) _armHide();
    if (e.completed && !_endHandled) {
      _endHandled = true;
      store.savePosition(item.uri, e.duration, e.duration); // marks it watched
      _onFinished();
    }
  }

  Future<void> _onFinished() async {
    if (store.get(S.askDeleteWhenDone) && item.id >= 0) {
      _sheet = true;
      final deleted = await deleteVideos(context, widget.library, [item]);
      _sheet = false;
      if (!mounted) return;
      if (deleted && widget.items.length == 1) return Navigator.of(context).pop();
    }
    if (store.get(S.autoplayNext) && _i < widget.items.length - 1) {
      _play(_i + 1);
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
    if (land == _appliedLand) return;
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

  void _armHide() {
    _hide?.cancel();
    final s = store.get(S.autoHide);
    if (s == 0) return; // "never"
    _hide = Timer(Duration(seconds: s), () {
      if (mounted && e.playing && !_sheet && _drag == null) setState(() => _ui = false);
    });
  }

  void _poke() {
    setState(() => _ui = true);
    _armHide();
  }

  void _showHint(IconData icon, String text, [double? level]) {
    _hintTimer?.cancel();
    setState(() => _hint = (icon, text, level));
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

  void _toggleFullscreen() {
    _fullscreen = !_fullscreen;
    Device.setFullscreen(_fullscreen);
    setState(() {});
  }

  /// Keyboard on a computer: the usual video player keys.
  KeyEventResult _onKey(FocusNode _, KeyEvent k) {
    if (k is! KeyDownEvent && k is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = k.logicalKey;
    if (k is KeyDownEvent && (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK)) {
      e.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      _skipBy(key == LogicalKeyboardKey.arrowRight);
    } else if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume + (key == LogicalKeyboardKey.arrowUp ? .05 : -.05));
      _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume);
    } else if (k is KeyDownEvent && (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11)) {
      _toggleFullscreen();
    } else if (k is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      _fullscreen ? _toggleFullscreen() : Navigator.of(context).maybePop();
    } else if (k is KeyDownEvent && key == LogicalKeyboardKey.keyC && e.subtitleTracks.isNotEmpty) {
      _toggleSubtitles();
    } else {
      return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  void _cycleFit() {
    final next = VideoFit.values[(store.get(S.fit).index + 1) % VideoFit.values.length];
    store.set(S.fit, next);
    setState(() {});
    _showHint(Icons.aspect_ratio_rounded, switch (next) {
      VideoFit.fit => 'Fit to screen',
      VideoFit.fill => 'Fill screen',
      VideoFit.stretch => 'Stretch',
    });
  }

  void _skipBy(bool forward) {
    final step = store.get(S.skipSeconds);
    e.seek(e.position.value + Duration(seconds: forward ? step : -step));
    final now = DateTime.now();
    final chain = _skip != null && _skip!.forward == forward && now.difference(_lastSkip) < const Duration(milliseconds: 900);
    _lastSkip = now;
    setState(() => _skip = _SkipEvent(forward, chain ? _skip!.total + step : step, (_skip?.tick ?? 0) + 1));
  }

  Future<void> _openSheet(WidgetBuilder builder) async {
    _sheet = true;
    _hide?.cancel();
    await showPanel<void>(context, builder); // a side panel on large screens, so the picture stays in view
    _sheet = false;
    if (mounted) _poke();
  }

  void _tracks() => _openSheet((_) => TracksSheet(engine: e));

  /// The rest of the folder or group this video was opened from.
  void _upNext() => _openSheet(
    (ctx) => ListView(
      shrinkWrap: true,
      children: [
        const SectionHeader('Up next', icon: Icons.playlist_play_rounded),
        for (final (i, v) in widget.items.indexed)
          ListTile(
            selected: i == _i,
            leading: Thumb(item: v, store: store, width: 96),
            title: Text(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: v.duration > Duration.zero ? Text(formatTime(v.duration)) : null,
            trailing: i == _i ? const Icon(Icons.graphic_eq_rounded) : null,
            onTap: () {
              Navigator.pop(ctx);
              if (i != _i) _play(i);
            },
          ),
      ],
    ),
  );
  void _tuning() => _openSheet((_) => _TuningSheet(engine: e, store: store, apply: _applyTuning));

  void _speed() => _openSheet(
    (_) => ListenableBuilder(
      listenable: e,
      builder: (ctx, _) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const SectionHeader('Playback speed', icon: Icons.speed_rounded),
            for (final s in _speeds) RadioRow(s == 1 ? 'Normal' : '$s×', e.rate == s, () => e.setRate(s)),
          ],
        ),
      ),
    ),
  );

  void _setVolume(double v) {
    _volume = v.clamp(0.0, 1.0);
    Device.setVolume(_volume);
    setState(() {});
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
    if (p.dy < top || p.dy > size.height - bottom || p.dx < side || p.dx > w - side) {
      _drag = null;
      return;
    }
    if (axis == Axis.horizontal) {
      _drag = _Drag.seek;
      _dragStartX = d.localPosition.dx;
      _seekBase = _seekTo = e.position.value;
    } else {
      _drag = d.localPosition.dx < w / 2 && _canBrightness ? _Drag.brightness : _Drag.volume;
    }
  }

  void _dragUpdate(DragUpdateDetails d) {
    final size = context.size!;
    switch (_drag) {
      case _Drag.seek:
        // A full swipe across the screen moves two minutes, or the whole video if shorter.
        final span = e.duration < const Duration(minutes: 2) ? e.duration : const Duration(minutes: 2);
        _seekTo = _seekBase + span * ((d.localPosition.dx - _dragStartX) / size.width);
        if (_seekTo < Duration.zero) _seekTo = Duration.zero;
        if (_seekTo > e.duration) _seekTo = e.duration;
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
        _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume);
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
    final look = SubtitleLook(
      scale: store.get(S.subtitleScale),
      color: Color(store.get(S.subtitleColor)),
      background: store.get(S.subtitleBg),
      bold: store.get(S.subtitleBold),
      lift: store.get(S.subtitleLift),
    );
    final fit = switch (store.get(S.fit)) {
      VideoFit.fit => BoxFit.contain,
      VideoFit.fill => BoxFit.cover,
      VideoFit.stretch => BoxFit.fill,
    };

    final topRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Glass(
          circle: true,
          child: _Btn(icon: Icons.arrow_back_rounded, label: 'Back to library', onTap: () => Navigator.of(context).maybePop()),
        ),
        const SizedBox(width: Tokens.pad),
        Expanded(
          child: roomy
              ? const SizedBox()
              : Padding(
                  padding: const EdgeInsets.only(top: Tokens.pad),
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 8)]),
                  ),
                ),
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

    final subsOn = e.subtitleId != null;
    final tools = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (e.subtitleTracks.isNotEmpty)
          _Btn(
            icon: subsOn ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined,
            label: subsOn ? 'Turn subtitles off' : 'Turn subtitles on',
            onTap: () {
              _toggleSubtitles();
              _poke();
            },
          ),
        _SpeedChip(rate: e.rate, onTap: _speed),
        _Btn(
          icon: Icons.aspect_ratio_rounded,
          label: 'Screen fit',
          onTap: () {
            _cycleFit();
            _poke();
          },
        ),
        _Btn(
          icon: Icons.lock_open_rounded,
          label: 'Lock controls',
          onTap: () {
            setState(() => _locked = true);
            _poke();
          },
        ),
      ],
    );

    final bar = _StageBar(
      engine: e,
      store: store,
      onSkip: (f) {
        _skipBy(f);
        _poke();
      },
      onUse: _poke,
      onPrev: widget.items.length > 1 && _i > 0 ? () => _play(_i - 1) : null,
      onNext: widget.items.length > 1 && _i < widget.items.length - 1 ? () => _play(_i + 1) : null,
      showPrevNext: widget.items.length > 1,
      title: roomy ? item.name : null,
      tools: tools,
    );

    // Computer: keys, mouse movement shows the controls (the pointer hides with them), wheel changes volume.
    return Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: _ui ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _ui ? _armHide() : _poke(),
        child: Listener(
          onPointerSignal: (s) {
            if (s is PointerScrollEvent) {
              _setVolume(_volume - s.scrollDelta.dy / 1000);
              _showHint(_volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, '${(_volume * 100).round()}%', _volume);
            }
          },
          child: Scaffold(
            backgroundColor: Tokens.stage,
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _ui ? setState(() => _ui = false) : _poke(),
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
                fit: StackFit.expand,
                children: [
                  e.buildView(look: look, fit: fit),
                  if (e.buffering) const Center(child: CircularProgressIndicator()),
                  if (_skip != null) _SkipFx(event: _skip!, style: store.get(S.skipAnimation)),
                  if (_hint != null) Center(child: _HintPill(hint: _hint!)),
                  if (e.error != null) _ErrorBanner(message: e.error!, onClose: e.dismissError),
                  AnimatedOpacity(
                    opacity: _ui ? 1 : 0,
                    duration: st.fade,
                    child: IgnorePointer(
                      ignoring: !_ui,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Soft shade so white controls stay readable on bright scenes.
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.black54, Colors.transparent, Colors.transparent, Colors.black54],
                                stops: [0, 0.22, 0.7, 1],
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
                                  : Column(
                                      children: [
                                        top ? bar : topRow,
                                        Expanded(
                                          child: store.get(S.sideSliders)
                                              ? Row(
                                                  children: [
                                                    _SideSlider(
                                                      icon: _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                                      label: 'Volume',
                                                      value: _volume,
                                                      onChanged: (v) {
                                                        _setVolume(v);
                                                        _poke();
                                                      },
                                                    ),
                                                    const Spacer(),
                                                    if (_canBrightness)
                                                      _SideSlider(
                                                        icon: Icons.light_mode_rounded,
                                                        label: 'Brightness',
                                                        value: _brightness,
                                                        onChanged: (v) {
                                                          _setBrightness(v);
                                                          _poke();
                                                        },
                                                      ),
                                                  ],
                                                )
                                              : const SizedBox(),
                                        ),
                                        if (_resumedAt != null)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: Tokens.gap),
                                            child: _ResumePill(
                                              at: _resumedAt!,
                                              onStartOver: () {
                                                e.seek(Duration.zero);
                                                setState(() => _resumedAt = null);
                                              },
                                            ),
                                          ),
                                        top ? topRow : bar,
                                      ],
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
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
  final (IconData, String, double?) hint;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, text, level) = hint;
    return Glass(
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5, vertical: Tokens.pad),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: cs.primary),
              const SizedBox(width: Tokens.gap),
              Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
          if (level != null) ...[
            const SizedBox(height: Tokens.gap),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(value: level, minHeight: 4, borderRadius: BorderRadius.circular(2)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Vertical glass slider at the screen edge (volume left, brightness right), as in the reference design.
class _SideSlider extends StatelessWidget {
  const _SideSlider({required this.icon, required this.label, required this.value, required this.onChanged});
  final IconData icon;
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: Glass(
          circle: true,
          padding: const EdgeInsets.symmetric(vertical: Tokens.pad, horizontal: Tokens.gap / 2),
          child: Column(
            children: [
              Expanded(
                child: RotatedBox(
                  quarterTurns: 3,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(trackHeight: 6, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8)),
                    child: Slider(value: value, onChanged: onChanged, semanticFormatterCallback: (v) => '$label ${(v * 100).round()}%'),
                  ),
                ),
              ),
              Icon(icon, size: 20, color: cs.onSurface),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpeedChip extends StatelessWidget {
  const _SpeedChip({required this.rate, required this.onTap});
  final double rate;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface, minimumSize: const Size(48, 48)),
      child: Semantics(label: 'Playback speed', child: Text('${rate == rate.roundToDouble() ? rate.toInt() : rate}×')),
    ),
  );
}

/// Video name and the clock time it will end, left of the transport.
class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.title, required this.engine});
  final String title;
  final PlaybackEngine engine;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tt.titleSmall?.copyWith(color: cs.onSurface),
        ),
        ValueListenableBuilder(
          valueListenable: engine.position,
          builder: (context, pos, _) {
            final left = engine.duration - pos;
            if (engine.duration <= Duration.zero || left <= Duration.zero) return const SizedBox();
            final end = DateTime.now().add(left * (1 / (engine.rate <= 0 ? 1 : engine.rate)));
            final at = MaterialLocalizations.of(context)
                .formatTimeOfDay(TimeOfDay.fromDateTime(end), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
            return Text('Ends at $at', maxLines: 1, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant));
          },
        ),
      ],
    );
  }
}

/// Approved bottom panel: timeline (straight or curved) with times at its ends, transport centred.
class _StageBar extends StatelessWidget {
  const _StageBar({
    required this.engine,
    required this.store,
    required this.onSkip,
    required this.onUse,
    required this.onPrev,
    required this.onNext,
    required this.showPrevNext,
    required this.title,
    required this.tools,
  });
  final PlaybackEngine engine;
  final AppStore store;
  final void Function(bool forward) onSkip;
  final VoidCallback onUse;
  final VoidCallback? onPrev, onNext;
  final bool showPrevNext;
  final String? title; // null: the title is in the top row and the tools get their own row
  final Widget tools;

  @override
  Widget build(BuildContext context) {
    final e = engine, st = ShowBoStyle.of(context), cs = Theme.of(context).colorScheme;
    final skip = store.get(S.skipSeconds);
    final curved = store.get(S.progressStyle) == ProgressStyle.curved;
    final (back, fwd) = switch (skip) {
      5 => (Icons.replay_5_rounded, Icons.forward_5_rounded),
      10 => (Icons.replay_10_rounded, Icons.forward_10_rounded),
      30 => (Icons.replay_30_rounded, Icons.forward_30_rounded),
      _ => (Icons.fast_rewind_rounded, Icons.fast_forward_rounded),
    };
    final play = Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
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
          dimension: st.playSize,
          child: IconButton(
            style: IconButton.styleFrom(backgroundColor: cs.primary.withValues(alpha: 0.22)),
            tooltip: e.playing ? 'Pause' : 'Play',
            iconSize: st.icon * 1.4,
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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Tokens.barMaxWidth),
      child: Glass(
        padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, Tokens.pad, Tokens.pad * 1.5, Tokens.gap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerTimeline(engine: e, store: store, onScrub: onUse, curved: curved),
            Row(
              children: [
                Expanded(
                  child: title == null ? const SizedBox() : _TitleBlock(title: title!, engine: e),
                ),
                if (showPrevNext) _Btn(icon: Icons.skip_previous_rounded, label: 'Previous video', onTap: onPrev),
                _Btn(icon: back, label: 'Back $skip seconds', onTap: () => onSkip(false)),
                play,
                _Btn(icon: fwd, label: 'Forward $skip seconds', onTap: () => onSkip(true)),
                if (showPrevNext) _Btn(icon: Icons.skip_next_rounded, label: 'Next video', onTap: onNext),
                Expanded(
                  child: title == null
                      ? const SizedBox()
                      : Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(child: tools),
                        ),
                ),
              ],
            ),
            if (title == null) tools,
          ],
        ),
      ),
    );
  }
}

class PlayerTimeline extends StatefulWidget {
  const PlayerTimeline({super.key, required this.engine, required this.store, required this.onScrub, required this.curved});
  final PlaybackEngine engine;
  final AppStore store;
  final VoidCallback onScrub;
  final bool curved;
  @override
  State<PlayerTimeline> createState() => _PlayerTimelineState();
}

class _PlayerTimelineState extends State<PlayerTimeline> {
  double? _drag; // ms while the finger is down, so the thumb doesn't jump back to the playhead

  void _seekFrom(double x, double width, double max) {
    final pad = _ArcPainter.pad;
    final f = ((x - pad) / (width - pad * 2)).clamp(0.0, 1.0);
    setState(() => _drag = f * max);
    widget.onScrub();
  }

  void _commit() {
    if (_drag != null) widget.engine.seek(Duration(milliseconds: _drag!.round()));
    setState(() => _drag = null);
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
        final v = (_drag ?? pos.inMilliseconds.toDouble()).clamp(0.0, max > 0 ? max : 0.0);
        final frac = max > 0 ? v / max : 0.0;
        final now = Duration(milliseconds: v.round());
        final right = remaining ? '−${formatTime(widget.engine.duration - now)}' : formatTime(widget.engine.duration);
        final track = widget.curved
            ? LayoutBuilder(
                builder: (context, c) => Semantics(
                  slider: true,
                  label: 'Position',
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
                onChanged: max > 0
                    ? (x) {
                        setState(() => _drag = x);
                        widget.onScrub();
                      }
                    : null,
                onChangeEnd: (x) {
                  widget.engine.seek(Duration(milliseconds: x.round()));
                  setState(() => _drag = null);
                },
              );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            track,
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
  Offset _at(Size s, double t) {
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
  const _Btn({required this.icon, required this.label, required this.onTap, this.dot = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: label,
      iconSize: ShowBoStyle.of(context).icon,
      color: cs.onSurface,
      onPressed: onTap,
      icon: Badge(isLabelVisible: dot, smallSize: Tokens.dot, backgroundColor: cs.primary, child: Icon(icon)),
    );
  }
}

/// The single Audio & subtitles chooser: audio track, subtitle track, second subtitle, and sync.
class TracksSheet extends StatelessWidget {
  const TracksSheet({super.key, required this.engine});
  final PlaybackEngine engine;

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
              IconButton(tooltip: '$label earlier', icon: const Icon(Icons.remove_rounded), onPressed: () => set(d - const Duration(milliseconds: 100))),
              SizedBox(width: 64, child: Text('${(d.inMilliseconds / 1000).toStringAsFixed(1)} s', textAlign: TextAlign.center)),
              IconButton(tooltip: '$label later', icon: const Icon(Icons.add_rounded), onPressed: () => set(d + const Duration(milliseconds: 100))),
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
                options: const [(VideoFit.fit, 'Fit'), (VideoFit.fill, 'Fill & crop'), (VideoFit.stretch, 'Stretch')],
                onChanged: (v) => store.set(S.fit, v),
              ),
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
                IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: onClose),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
