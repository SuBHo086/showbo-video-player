import 'dart:async';
import 'dart:collection';
import 'dart:io' show Directory, Link;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
// ignore: implementation_imports, media_kit has no public way to close the Android files it opens
import 'package:media_kit/src/player/native/utils/android_content_uri_provider.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../platform/device.dart';
import 'playback_engine.dart';
import 'playlist_guard.dart';

/// libmpv through media_kit.
/// shortcut: media_kit for the Phase 2 spike; Phase 0 plans an in-house libmpv FFI adapter behind this same interface if media_kit's maintenance becomes a problem.
class MediaKitEngine extends PlaybackEngine {
  /// [verboseLog] also keeps the engine's informational messages (decoder choices and so on); off, only warnings and errors.
  MediaKitEngine({bool verboseLog = false})
    : _player = Player(
        configuration: PlayerConfiguration(
          logLevel: verboseLog ? MPVLogLevel.info : MPVLogLevel.warn,
          // No network addresses, whatever a file names inside. playlist_guard.dart covers the playlists mpv reads itself.
          protocolWhitelist: const ['file', 'data', 'crypto'],
        ),
      ) {
    final s = _player.stream;
    _subs = [
      s.log.listen((l) {
        _log.add('${l.level} ${l.prefix}: ${l.text.trimRight()}');
        if (l.text.contains('Could not open codec')) _failedKind = l.prefix == 'ad' ? 'audio' : (l.prefix == 'vd' ? 'video' : null);
        if (_log.length > 500) _log.removeFirst();
      }),
      s.playing.listen((v) => _set(() => _playing = v)),
      s.buffering.listen(_onBuffering),
      s.duration.listen((v) {
        _set(() => _duration = v);
        if (v > Duration.zero) _readChapters();
      }),
      s.position.listen((v) => _position.value = v),
      s.error.listen((v) {
        if (_retrySoftware(v)) return;
        v = _explain(v);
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
        _video = Size(w.toDouble(), h.toDouble());
        _fitOutput();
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
          _styledSubs = {
            for (final x in t.subtitle)
              if (const ['ass', 'ssa'].contains(x.codec)) x.id,
          };
          _syncTracks();
        }),
      ),
      s.track.listen((_) => _syncTracks()),
      s.audioParams.listen((_) => _syncTracks()), // the tracks can be listed before mpv has picked one
    ];
  }

  final Player _player;
  final _log = Queue<String>();
  late final _controller = VideoController(_player);
  final _position = ValueNotifier(Duration.zero);
  Timer? _errorTimer;
  Uri? _openUri;
  Duration? _openStart;
  bool _retriedSoft = false;
  String? _failedKind; // 'video' or 'audio', from mpv's own "Could not open codec" line

  /// A phone's hardware decoder can accept a stream and then fail to start it (10-bit AV1 is a known case). Once per file, try again
  /// with software decoding before showing anything. Audio failures are not helped by this, so they go straight to the message.
  bool _retrySoftware(String v) {
    final uri = _openUri;
    if (_retriedSoft || uri == null || _decodeMode != DecodeMode.auto || _failedKind == 'audio' || !v.toLowerCase().contains('codec')) return false;
    _retriedSoft = true;
    final turn = _turn;
    _np.setProperty('hwdec', 'no').then((_) => turn == _turn ? _player.open(Media(uri.toString(), start: _openStart)) : null);
    return true;
  }

  /// "Could not open codec." says nothing useful: name the track and its format when mpv told us which one failed.
  String _explain(String v) {
    if (v.trim().isEmpty) return "This file can't be opened. It may have been moved or deleted."; // what a deleted file gives on Android
    if (!v.toLowerCase().contains('could not open codec')) return v;
    final t = _player.state.track;
    final codec = _failedKind == 'audio' ? t.audio.codec : t.video.codec;
    final named = codec == null || codec.isEmpty ? '' : ' ($codec)';
    return switch (_failedKind) {
      'audio' => 'The sound track$named could not be decoded on this device.',
      'video' => 'The video$named could not be decoded on this device.',
      _ => 'A track could not be decoded on this device.',
    };
  }

  final _picture = <String, int>{};
  String? _af;

  // The picture is handed over at the size it is shown, never above the file's own size: a 4K film in a small window
  // is drawn a few times smaller, every frame (measured: most of the interface's drawing time on 4K).
  Size? _video, _shown;
  BoxFit _fit = BoxFit.contain;
  Timer? _sizeTimer;
  DecodeMode _decodeMode = DecodeMode.auto;
  int _readAheadMb = 32, _spareFrames = 0;
  String? _spareDefault; // the engine's own number of spare frames, read before the first change

  @override
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0}) {
    _decodeMode = decoding;
    _readAheadMb = readAheadMb;
    _spareFrames = spareFrames;
  }

  @override
  List<String> get logLines => List.unmodifiable(_log);

  static const _statNames = [
    'video-codec',
    'video-params/pixelformat',
    'video-params/w',
    'video-params/h',
    'estimated-vf-fps',
    'container-fps',
    'video-bitrate',
    'audio-bitrate',
    'audio-codec-name',
    'audio-params/samplerate',
    'audio-params/hr-channels',
    'hwdec-current',
    'hwdec',
    'decoder-frame-drop-count',
    'frame-drop-count',
    'vo-delayed-frame-count',
    'demuxer-cache-duration',
    'avsync',
    'current-vo',
    'current-ao',
    'file-format',
    'video-params/colormatrix',
    'video-params/primaries',
    'video-params/gamma',
    'mpv-version',
    'ffmpeg-version',
  ];

  @override
  Future<Map<String, String>> stats() async {
    final out = <String, String>{};
    for (final n in _statNames) {
      try {
        final v = await _np.getProperty(n);
        if (v.isNotEmpty) out[n] = v;
      } catch (_) {} // a property this build does not have
    }
    return out;
  }

  void _fitOutput() {
    if (defaultTargetPlatform != TargetPlatform.windows) return; // Android draws straight to its own surface (and has no setSize)
    _sizeTimer?.cancel();
    _sizeTimer = Timer(const Duration(milliseconds: 250), () {
      final v = _video, box = _shown;
      if (v == null || box == null || box.isEmpty) return;
      final sx = box.width / v.width, sy = box.height / v.height;
      final scale = math.min(1.0, _fit == BoxFit.contain || _fit == BoxFit.scaleDown ? math.min(sx, sy) : math.max(sx, sy));
      int even(double x) => math.max(2, (x / 2).round() * 2);
      if (scale >= 0.98) {
        _controller.setSize(); // shown at (nearly) full size: the file's own size
      } else {
        _controller.setSize(width: even(v.width * scale), height: even(v.height * scale));
      }
    });
  }

  late final List<StreamSubscription<Object?>> _subs;

  bool _playing = false, _buffering = false, _hasMedia = false, _completed = false, _muted = false;
  bool? _landscape;
  double _rate = 1;
  Duration _duration = Duration.zero, _audioDelay = Duration.zero, _subtitleDelay = Duration.zero;
  NativePlayer get _np => _player.platform as NativePlayer;
  String? _title, _error, _audioId, _subtitleId, _secondaryId;
  List<EngineTrack> _audio = const [], _subtitles = const [];
  Set<String> _pictureSubs = const {}, _styledSubs = const {};
  List<Chapter> _chapters = const [];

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

  /// The spinner waits 400 ms: after a skip mpv reports buffering for a split second, which showed as a flash.
  void _onBuffering(bool v) {
    _bufferTimer?.cancel();
    if (!v) return _set(() => _buffering = false);
    _bufferTimer = Timer(const Duration(milliseconds: 400), () => _set(() => _buffering = true));
  }

  Timer? _bufferTimer;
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
  List<Chapter> get chapters => _chapters;

  Future<void> _readChapters() async {
    final uri = _openUri, out = <Chapter>[];
    try {
      final n = int.tryParse(await _np.getProperty('chapter-list/count')) ?? 0;
      for (var i = 0; i < n && i < 500; i++) {
        final title = await _np.getProperty('chapter-list/$i/title');
        final at = double.tryParse(await _np.getProperty('chapter-list/$i/time')) ?? 0;
        out.add(Chapter(title.isEmpty ? 'Chapter ${i + 1}' : title, Duration(milliseconds: (at * 1000).round())));
      }
    } catch (_) {} // none
    if (uri == _openUri && (out.isNotEmpty || _chapters.isNotEmpty)) _set(() => _chapters = out);
  }

  @override
  Future<void> setLoop(Duration? a, Duration? b) async {
    final on = a != null && b != null;
    await _np.setProperty('ab-loop-a', on ? '${a.inMilliseconds / 1000}' : 'no');
    await _np.setProperty('ab-loop-b', on ? '${b.inMilliseconds / 1000}' : 'no');
  }

  @override
  bool backgroundPlay = false;

  bool _styled = false, _drawsStyled = false;
  String? _fontsDir;
  @override
  Future<void> setStyledSubtitles(bool on, {double scale = 1}) async {
    _styled = on;
    if (on && defaultTargetPlatform == TargetPlatform.android) await _phoneFonts();
    await _np.setProperty('sub-scale', '$scale');
    await _syncTracks();
  }

  /// The engine cannot see Android's fonts, so styled lines would not be drawn: it gets a folder with links to a few of them.
  Future<void> _phoneFonts() async {
    if (_fontsDir != null) return;
    final dir = Directory('${await Device.filesDir()}/fonts');
    _fontsDir = dir.path;
    try {
      await dir.create();
      for (final f in Directory('/system/fonts').listSync()) {
        final name = f.path.split('/').last;
        if (!RegExp(r'^(Roboto-(Regular|Bold)|NotoSans(Bengali|Devanagari|Arabic|Tamil)[^/]*(Regular|VF))\.ttf$').hasMatch(name)) continue;
        final link = Link('${dir.path}/$name');
        if (!await link.exists()) await link.create(f.path);
      }
      await _np.setProperty('sub-fonts-dir', dir.path);
      await _np.setProperty('sub-font', 'Roboto');
    } catch (_) {} // the file's own fonts still work
  }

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
    final turn = ++_turn;
    _set(() {
      _hasMedia = true;
      _title = title;
      _error = null;
      _openUri = uri;
      _openStart = start;
      _retriedSoft = false;
      _failedKind = null;
      _secondaryId = null;
      _completed = false;
      _landscape = null;
      _duration = Duration.zero;
      _audio = _subtitles = const []; // the last file's tracks
      _chapters = const [];
      _audioId = _subtitleId = null;
      _audioDelay = _subtitleDelay = Duration.zero;
    });
    await _letGo();
    if (await isNotMedia(uri)) {
      if (turn != _turn) return; // another file was opened meanwhile
      _openUri = null; // nothing to retry
      await _player.stop();
      _set(() => _error = "This isn't a video or song. It's another kind of file, such as a playlist, so ShowBo didn't open it.");
      return;
    }
    // mpv keeps the second subtitle line from the previous file; the menu said "None" while it still showed one.
    await _np.setProperty('secondary-sid', 'no');
    _position.value = start ?? Duration.zero;
    await _np.setProperty('hwdec', _decodeMode == DecodeMode.software ? 'no' : 'auto');
    // Newer engines show see-through videos on a chequerboard; Android's older one is black already and has no such setting.
    if (defaultTargetPlatform == TargetPlatform.windows) await _np.setProperty('background', 'color');
    await _np.setProperty('demuxer-max-bytes', '${_readAheadMb * 1024 * 1024}');
    _spareDefault ??= await _np.getProperty('hwdec-extra-frames');
    final spare = _spareFrames == 0 ? _spareDefault : '$_spareFrames';
    if (spare != null && spare.isNotEmpty) await _np.setProperty('hwdec-extra-frames', spare);
    // Set before the file starts: changing them once it plays makes the first seconds stutter.
    await _np.setProperty('audio-delay', '0');
    await _np.setProperty('sub-delay', '0');
    await setZoom(1, Offset.zero);
    await setLoop(null, null);
    await setLevel(0);
    if (turn != _turn) return; // skipped ahead or closed while this was being set up
    if (uri.isScheme('content')) _held = uri.toString();
    await _player.open(Media(uri.toString(), start: start));
  }

  int _turn = 0; // which open or close is the latest
  String? _held; // the Android file media_kit has open
  Future<void>? _letting;

  /// media_kit never closes an Android file it opened, so a deleted video kept its space and still played until ShowBo was closed.
  /// Stops the player, waits until mpv has finished with the file, then closes it. [open] waits for this, so a file is never closed in use.
  Future<void> _letGo() {
    final uri = _held;
    if (uri == null) return _letting ?? Future.value();
    _held = null;
    return _letting = () async {
      await _player.stop();
      for (var i = 0; i < 50 && await _np.getProperty('idle-active') != 'yes'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await AndroidContentUriProvider.closeFileDescriptor(uri);
    }().whenComplete(() => _letting = null);
  }

  @override
  bool get muted => _muted;

  @override
  Future<void> setMuted(bool on) async {
    await _np.setProperty('mute', on || _frameMode ? 'yes' : 'no');
    _set(() => _muted = on);
  }

  @override
  Future<void> setGain(double gain) async {
    final g = gain.clamp(1.0, 2.0);
    if (g == _gain) return; // a drag sends many; only a real change reaches mpv
    _gain = g;
    await _loudness();
  }

  double _gain = 1, _levelDb = 0;
  bool _roomAbove = false;

  @override
  Future<void> setLevel(double db) async {
    if ((db - _levelDb).abs() < 0.1) return;
    _levelDb = db;
    await _loudness();
  }

  Future<void> _loudness() async {
    if (!_roomAbove) {
      _roomAbove = true;
      await _np.setProperty('volume-max', '200');
    }
    // mpv's volume is cubic: 60 dB per tenfold.
    await _np.setProperty('volume', (_gain * 100 * math.pow(10, _levelDb / 60)).clamp(0, 200).toStringAsFixed(1));
  }

  bool _frameMode = false;
  @override
  Future<void> setFrameMode(bool on) async {
    _frameMode = on;
    await _np.setProperty('mute', on || _muted ? 'yes' : 'no'); // a step plays a sliver of sound otherwise
  }

  @override
  Future<void> setZoom(double zoom, Offset pan) async {
    await _np.setProperty('video-zoom', '${math.log(zoom) / math.ln2}'); // mpv takes powers of two
    await _np.setProperty('video-pan-x', '${pan.dx}');
    await _np.setProperty('video-pan-y', '${pan.dy}');
  }

  @override
  Future<void> frameStep({required bool forward}) async {
    final before = _position.value, shown = Completer<void>();
    void moved() {
      if (_position.value != before && !shown.isCompleted) shown.complete();
    }

    _position.addListener(moved);
    try {
      await _np.command([forward ? 'frame-step' : 'frame-back-step']);
      await shown.future.timeout(const Duration(milliseconds: 800), onTimeout: () {}); // e.g. already at the first frame
    } finally {
      _position.removeListener(moved);
    }
  }

  @override
  Future<Uint8List?> snapshot({bool jpeg = false}) => _player.screenshot(format: jpeg ? 'image/jpeg' : 'image/png');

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
      _drawsStyled = _styled && _styledSubs.contains(sid);
      await _np.setProperty('sub-ass', _drawsStyled ? 'yes' : 'no');
      await _np.setProperty('secondary-sub-visibility', 'no'); // the app draws the second line itself
      await _np.setProperty('sub-visibility', _pictureSubs.contains(sid) || _drawsStyled ? 'yes' : 'no');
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
    final turn = ++_turn;
    await (_held == null ? _player.stop() : _letGo());
    if (turn != _turn) return; // the next file is already opening
    _set(() {
      _hasMedia = false;
      _title = null;
    });
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  // At the end mpv pauses and a seek lets it go on, so a toggle after the seek would pause it again.
  @override
  Future<void> replay() async {
    await _player.seek(Duration.zero);
    await _player.play();
  }

  @override
  Future<void> setRate(double rate) async {
    if (rate != _player.state.rate) await _player.setRate(rate);
  }

  Duration? _scrubNext; // the latest place asked for while a scrub was still running
  bool _scrubbing = false;

  @override
  Future<void> scrub(Duration to) async {
    _scrubNext = to;
    if (_scrubbing) return; // one at a time; only the newest place counts
    _scrubbing = true;
    try {
      while (_scrubNext != null) {
        final t = _scrubNext!;
        _scrubNext = null;
        await _np.command(['seek', (t.inMilliseconds / 1000).toStringAsFixed(3), 'absolute+keyframes']);
        // mpv does seeks one at a time and queues the rest: wait for this one to finish, then go to the newest place only.
        final until = DateTime.now().add(const Duration(milliseconds: 700));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        while (DateTime.now().isBefore(until) && await _np.getProperty('seeking') == 'yes') {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      }
    } catch (_) {
      // not loaded yet: the exact seek at the end of the drag still lands
    } finally {
      _scrubbing = false;
    }
  }

  DateTime _lastSeek = DateTime(0);
  Timer? _settle;

  /// An exact seek decodes from the key frame before the place (measured 0.3–0.8 s each on a Vega 8 at 1080p), and mpv does
  /// them one after another. Skipping five times in a second queued seconds of work and the picture stuttered and went
  /// black between the seeks. So a seek that follows another within 0.4 s waits, and only the last place is sought, once,
  /// when the skipping pauses (the picture stays on its last frame meanwhile).
  @override
  Future<void> seek(Duration to) {
    _scrubNext = null; // a scrub still queued must not land after the exact place
    final max = _duration > Duration.zero ? _duration : to;
    final at = to < Duration.zero ? Duration.zero : (to > max ? max : to);
    final now = DateTime.now();
    final burst = now.difference(_lastSeek) < const Duration(milliseconds: 400);
    _lastSeek = now;
    _settle?.cancel();
    if (!burst) return _player.seek(at);
    _settle = Timer(const Duration(milliseconds: 250), () => _player.seek(at));
    return Future.value();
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
      if (_picture[k] == v) continue; // unchanged: leave the player alone
      await _np.setProperty(k, '$v');
      _picture[k] = v;
    }
  }

  @override
  Future<void> setSound(SoundSettings sound) async {
    final chain = sound.toFilterChain();
    if (chain == _af) return; // rebuilding the sound chain while playing makes a crackle
    try {
      await _np.setProperty('af', chain);
      _af = chain;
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
    builder: (context, c) {
      final shown = c.biggest * MediaQuery.devicePixelRatioOf(context);
      if (shown != _shown || fit != _fit) {
        _shown = shown;
        _fit = fit;
        _fitOutput();
      }
      return Video(
        controller: _controller,
        controls: NoVideoControls,
        fit: fit,
        pauseUponEnteringBackgroundMode: !backgroundPlay,
        subtitleViewConfiguration: SubtitleViewConfiguration(
          // media_kit's own view never moves its lines after the first frame (its padding is read once), so the player draws them.
          visible: false,
        ),
      );
    },
  );

  @override
  Widget buildSubtitles({required SubtitleLook look, required Size area}) {
    // The same size rule as media_kit's view: text scales with the square root of the picture's area against 1920×1080.
    final k = math.sqrt((area.width * area.height / (1920 * 1080)).clamp(0.0, 1.0));
    return StreamBuilder<List<String>>(
      stream: _player.stream.subtitle,
      initialData: _player.state.subtitle,
      builder: (_, snap) {
        final text = [
          for (final (i, l) in (snap.data ?? const <String>[]).indexed)
            if (l.trim().isNotEmpty && !(i == 0 && _drawsStyled)) l.trim(), // a styled first line is already on the picture
        ].join('\n');
        if (text.isEmpty) return const SizedBox.shrink();
        return Text(
          text,
          textAlign: TextAlign.center,
          textScaler: TextScaler.linear(k),
          style: TextStyle(
            height: 1.4,
            fontSize: 32.0 * look.scale,
            fontFamily: look.font,
            color: look.color,
            decoration: TextDecoration.none,
            fontWeight: look.bold ? FontWeight.w700 : FontWeight.normal,
            backgroundColor: Color.fromRGBO(0, 0, 0, look.background),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _errorTimer?.cancel();
    _sizeTimer?.cancel();
    _settle?.cancel();
    _bufferTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    _position.dispose();
    super.dispose();
  }
}
