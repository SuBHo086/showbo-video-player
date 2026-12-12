import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_engine.dart';

/// libmpv through media_kit.
/// shortcut: media_kit for the Phase 2 spike; Phase 0 plans an in-house libmpv FFI adapter behind this same interface if media_kit's maintenance becomes a problem.
class MediaKitEngine extends PlaybackEngine {
  MediaKitEngine() {
    final s = _player.stream;
    _subs = [
      s.playing.listen((v) => _set(() => _playing = v)),
      s.buffering.listen((v) => _set(() => _buffering = v)),
      s.duration.listen((v) => _set(() => _duration = v)),
      s.position.listen((v) => _position.value = v),
      s.error.listen((v) {
        _set(() => _error = v);
        // mpv also reports problems it recovers from (e.g. the hardware decoder declining, then software taking over).
        // If the file is playing a few seconds later, the message was not fatal: let it go.
        _errorTimer?.cancel();
        _errorTimer = Timer(const Duration(seconds: 4), () {
          if (_error == v && _duration > Duration.zero) _set(() => _error = null);
        });
      }),
      s.rate.listen((v) => _set(() => _rate = v)),
      s.completed.listen((v) => _set(() => _completed = v)),
      s.videoParams.listen((p) {
        final w = p.dw ?? 0, h = p.dh ?? 0;
        if (w <= 0 || h <= 0) return;
        final turned = ((p.rotate ?? 0) ~/ 90).isOdd; // phone clips are often stored sideways with a rotate flag
        final land = turned ? h >= w : w >= h;
        if (land != _landscape) _set(() => _landscape = land);
      }),
      s.tracks.listen(
        (t) => _set(() {
          _audio = [
            for (final (i, a) in t.audio.where((a) => _real(a.id)).indexed)
              EngineTrack(a.id, a.title ?? _lang(a.language) ?? 'Audio ${i + 1}', _detail([_lang(a.language), a.codec, a.channels])),
          ];
          _subtitles = [
            for (final (i, x) in t.subtitle.where((x) => _real(x.id)).indexed)
              EngineTrack(x.id, x.title ?? _lang(x.language) ?? 'Subtitle ${i + 1}', _detail([_lang(x.language), x.codec])),
          ];
          // Picture subtitles (Blu-ray, DVD) have no text for the app to draw: mpv draws those itself.
          _pictureSubs = {
            for (final x in t.subtitle)
              if (const ['hdmv_pgs_subtitle', 'dvd_subtitle', 'dvb_subtitle', 'xsub'].contains(x.codec)) x.id,
          };
          _syncTracks();
        }),
      ),
      s.track.listen((_) => _syncTracks()),
    ];
  }

  final _player = Player();
  late final _controller = VideoController(_player);
  final _position = ValueNotifier(Duration.zero);
  Timer? _errorTimer;
  late final List<StreamSubscription<Object?>> _subs;

  bool _playing = false, _buffering = false, _hasMedia = false, _completed = false, _muted = false;
  bool? _landscape;
  double _rate = 1;
  Duration _duration = Duration.zero, _audioDelay = Duration.zero, _subtitleDelay = Duration.zero;
  NativePlayer get _np => _player.platform as NativePlayer;
  String? _title, _error, _audioId, _subtitleId, _secondaryId;
  List<EngineTrack> _audio = const [], _subtitles = const [];
  Set<String> _pictureSubs = const {};

  static bool _real(String id) => id != 'auto' && id != 'no';
  static String? _lang(String? code) => code?.toUpperCase();
  static String? _detail(List<String?> parts) {
    final p = parts.whereType<String>().where((x) => x.isNotEmpty).toList();
    return p.isEmpty ? null : p.join(' · ');
  }

  void _set(VoidCallback f) {
    f();
    notifyListeners();
  }

  @override
  ValueListenable<Duration> get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  @override
  bool get hasMedia => _hasMedia;
  @override
  String? get title => _title;
  @override
  String? get error => _error;
  @override
  double get rate => _rate;
  @override
  bool get completed => _completed;
  @override
  bool? get isLandscape => _landscape;
  @override
  List<EngineTrack> get audioTracks => _audio;
  @override
  List<EngineTrack> get subtitleTracks => _subtitles;
  @override
  String? get audioId => _audioId;
  @override
  String? get subtitleId => _subtitleId;
  @override
  String? get secondarySubtitleId => _secondaryId;

  @override
  Future<void> open(Uri uri, {String? title, Duration? start}) async {
    _set(() {
      _hasMedia = true;
      _title = title;
      _error = null;
      _secondaryId = null;
      _completed = false;
      _landscape = null;
      _duration = Duration.zero;
      _audioDelay = _subtitleDelay = Duration.zero;
    });
    _position.value = start ?? Duration.zero;
    await _player.open(Media(uri.toString(), start: start));
    await _np.setProperty('audio-delay', '0');
    await _np.setProperty('sub-delay', '0');
    await setZoom(1, Offset.zero);
  }

  @override
  bool get muted => _muted;

  @override
  Future<void> setMuted(bool on) async {
    await _np.setProperty('mute', on ? 'yes' : 'no');
    _set(() => _muted = on);
  }

  @override
  Future<void> setZoom(double zoom, Offset pan) async {
    await _np.setProperty('video-zoom', '${math.log(zoom) / math.ln2}'); // mpv takes powers of two
    await _np.setProperty('video-pan-x', '${pan.dx}');
    await _np.setProperty('video-pan-y', '${pan.dy}');
  }

  @override
  Future<void> frameStep({required bool forward}) => _np.command([forward ? 'frame-step' : 'frame-back-step']);

  @override
  Future<Uint8List?> snapshot() => _player.screenshot(format: 'image/png');

  @override
  Future<void> addSubtitle(String text, {required String title}) async {
    await _player.setSubtitleTrack(SubtitleTrack.data(text, title: title));
    await _syncTracks();
  }

  /// What mpv is actually playing. media_kit reports the track last asked for, which is "auto" until
  /// someone picks one, so the menus would show subtitles as Off while mpv shows one.
  Future<void> _syncTracks() async {
    try {
      final aid = await _np.getProperty('aid'), sid = await _np.getProperty('sid');
      bool on(String v) => v.isNotEmpty && v != 'no' && v != 'auto';
      _set(() {
        _audioId = on(aid) ? aid : null;
        _subtitleId = on(sid) ? sid : null;
      });
      await _np.setProperty('sub-visibility', _pictureSubs.contains(sid) ? 'yes' : 'no');
    } catch (_) {} // not loaded yet: the next track event tries again
  }

  @override
  void dismissError() => _set(() => _error = null);

  @override
  Future<Map<String, String>> tags() async {
    final out = <String, String>{};
    try {
      final n = int.tryParse(await _np.getProperty('metadata/list/count')) ?? 0;
      for (var i = 0; i < n; i++) {
        out[(await _np.getProperty('metadata/list/$i/key')).toLowerCase()] = await _np.getProperty('metadata/list/$i/value');
      }
    } catch (_) {} // no tags: nothing to show
    return out;
  }

  @override
  Future<void> close() async {
    await _player.stop();
    _set(() {
      _hasMedia = false;
      _title = null;
    });
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> seek(Duration to) {
    final max = _duration > Duration.zero ? _duration : to;
    return _player.seek(to < Duration.zero ? Duration.zero : (to > max ? max : to));
  }

  @override
  Future<void> selectAudio(String id) async {
    final t = _player.state.tracks.audio.where((a) => a.id == id).firstOrNull;
    if (t != null) await _player.setAudioTrack(t);
  }

  @override
  Future<void> selectSubtitle(String? id) async {
    final t = id == null ? SubtitleTrack.no() : _player.state.tracks.subtitle.where((x) => x.id == id).firstOrNull;
    if (t == null) return;
    if (id == null || id == _secondaryId) await selectSecondarySubtitle(null); // a line can't be its own second line
    await _player.setSubtitleTrack(t);
    await _syncTracks();
  }

  @override
  Future<void> selectSecondarySubtitle(String? id) async {
    await _np.setProperty('secondary-sid', id ?? 'no');
    _set(() => _secondaryId = id);
  }

  @override
  Future<void> setPicture({required int brightness, required int contrast, required int saturation, required int gamma, required int hue}) async {
    for (final (k, v) in [('brightness', brightness), ('contrast', contrast), ('saturation', saturation), ('gamma', gamma), ('hue', hue)]) {
      await _np.setProperty(k, '$v');
    }
  }

  @override
  Future<void> setSound(SoundSettings sound) async {
    try {
      await _np.setProperty('af', sound.toFilterChain());
    } catch (e) {
      _set(() => _error = 'Sound effects are not available: $e'); // playback continues without them
    }
  }

  @override
  Duration get audioDelay => _audioDelay;
  @override
  Duration get subtitleDelay => _subtitleDelay;

  @override
  Future<void> setAudioDelay(Duration d) async {
    await _np.setProperty('audio-delay', '${d.inMilliseconds / 1000}');
    _set(() => _audioDelay = d);
  }

  @override
  Future<void> setSubtitleDelay(Duration d) async {
    await _np.setProperty('sub-delay', '${d.inMilliseconds / 1000}');
    _set(() => _subtitleDelay = d);
  }

  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => LayoutBuilder(
    builder: (context, c) => Video(
      controller: _controller,
      controls: NoVideoControls,
      fit: fit,
      subtitleViewConfiguration: SubtitleViewConfiguration(
        // Hidden whenever no subtitle is on: media_kit can keep the last line after the track is switched off.
        visible: _subtitleId != null || _secondaryId != null,
        style: TextStyle(
          height: 1.4,
          fontSize: 32.0 * look.scale,
          color: look.color,
          fontWeight: look.bold ? FontWeight.w700 : FontWeight.normal,
          backgroundColor: Color.fromRGBO(0, 0, 0, look.background),
        ),
        padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + c.maxHeight * look.lift / 100),
      ),
    ),
  );

  @override
  void dispose() {
    _errorTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    _position.dispose();
    super.dispose();
  }
}
