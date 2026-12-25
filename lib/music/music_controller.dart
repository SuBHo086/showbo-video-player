import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/playback_engine.dart';
import '../engine/sleep_timer.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import '../ui/equalizer_sheet.dart' show soundFrom;
import 'lyrics.dart';

/// The music queue. Outlives the music screen, so songs keep playing in the background,
/// with the notification, lock screen and headset buttons kept in step.
class MusicController extends ChangeNotifier {
  MusicController(this.engine, this.store) {
    Device.onMediaAction(_onAction);
  }
  final PlaybackEngine engine;
  final AppStore store;

  List<SongItem> _songs = const [];
  List<int> _order = const [];
  int _pos = 0;
  bool _active = false, _endHandled = false, _lyricsTried = false, _lastPlaying = false;
  Timer? _tick, _skipBroken;
  int _broken = 0; // songs in a row that couldn't be played
  int _watchers = 0;

  SpectrumData? spectrum;
  bool analysing = false;
  Lyrics? lyrics;

  /// Why the current song isn't playing; null while it is fine.
  String? problem;

  bool get active => _active;
  SongItem? get song => _active ? _songs[_order[_pos]] : null;
  List<SongItem> get upNext => [for (var k = _pos; k < _order.length; k++) _songs[_order[k]]];

  Future<void> play(List<SongItem> songs, int index) async {
    _songs = songs;
    _order = _makeOrder(index);
    _broken = 0;
    if (!_active) {
      _active = true;
      engine.addListener(_onEngine);
      _tick = Timer.periodic(const Duration(seconds: 5), (_) {
        if (engine.playing) _notify(); // keeps the lock-screen position right after seeks
      });
    }
    await _load();
  }

  /// A visualizer came on screen or left it. Reading a whole song costs battery, so it is only done while one is there to see.
  void watch(bool on) {
    _watchers += on ? 1 : -1;
    if (on) _analyse();
  }

  Future<void> _analyse() async {
    final s = song;
    if (s == null || _watchers == 0 || analysing || spectrum != null || store.get(S.visualizer) == VisualizerStyle.off) return;
    analysing = true;
    notifyListeners();
    final data = await Device.spectrum(s.uri).catchError((_) => null);
    if (song?.uri != s.uri) return;
    spectrum = data;
    analysing = false;
    notifyListeners();
  }

  void setVisualizer(VisualizerStyle v) {
    store.set(S.visualizer, v);
    _analyse();
  }

  /// [closeEngine] false when a video is about to take over the player.
  void stop({bool closeEngine = true}) {
    if (!_active) return;
    _active = false;
    engine.removeListener(_onEngine);
    _tick?.cancel();
    _skipBroken?.cancel();
    if (closeEngine) engine.close();
    Device.mediaStop();
    notifyListeners();
  }

  List<int> _makeOrder(int first) {
    final all = [for (var i = 0; i < _songs.length; i++) i];
    if (!store.get(S.shuffle)) {
      _pos = first;
      return all;
    }
    all
      ..remove(first)
      ..shuffle();
    _pos = 0;
    return [first, ...all];
  }

  /// Right after the song that is on; starts it if nothing is.
  void playNext(SongItem s) => _add(s, _pos + 1);
  void addToQueue(SongItem s) => _add(s, _order.length);

  void _add(SongItem s, int at) {
    if (!_active) return unawaited(play([s], 0));
    _songs = [..._songs, s];
    _order = [..._order]..insert(at, _songs.length - 1);
    notifyListeners();
  }

  /// Moves or drops a song further down the queue; positions count from the one playing (0).
  void moveUpNext(int from, int to) {
    if (from < 1 || to < 1) return; // the song that is on stays on
    _order = [..._order];
    _order.insert(_pos + to, _order.removeAt(_pos + from));
    notifyListeners();
  }

  void removeUpNext(int k) {
    if (k < 1) return;
    _order = [..._order]..removeAt(_pos + k);
    notifyListeners();
  }

  void pause() {
    if (_active && engine.playing) engine.playOrPause();
  }

  void toggleShuffle() {
    final current = _order[_pos];
    store.set(S.shuffle, !store.get(S.shuffle));
    _order = _makeOrder(current);
    notifyListeners();
  }

  void cycleRepeat() => store.set(S.repeat, LoopMode.values[(store.get(S.repeat).index + 1) % LoopMode.values.length]);

  Future<void> _load() async {
    final s = song!;
    _endHandled = false;
    _lyricsTried = false;
    spectrum = null;
    lyrics = null;
    problem = null;
    analysing = false;
    _skipBroken?.cancel();
    _skipBroken = null;
    notifyListeners();
    await engine.open(Uri.parse(s.uri), title: s.title);
    if (song != s) return;
    await engine.setSound(soundFrom(store));
    _notify();
    await _analyse();
  }

  /// One missing or damaged song must not end the music: after a moment to read the message, the next one plays.
  /// Stops when every song in the queue has failed in a row.
  void _passBroken() {
    _skipBroken ??= Timer(const Duration(seconds: 4), () {
      if (!_active || problem == null || engine.position.value > Duration.zero || store.get(S.repeat) == LoopMode.one) return;
      if (++_broken < _order.length) next();
    });
  }

  void _notify() {
    final s = song;
    if (s != null) Device.mediaUpdate(song: s, playing: engine.playing, position: engine.position.value);
  }

  void _onEngine() {
    if (engine.error != null) {
      problem = engine.error;
      _passBroken();
    } else if (engine.position.value > Duration.zero) {
      problem = null; // the engine recovered and the song is moving
      _broken = 0;
    }
    if (!engine.completed) _endHandled = false; // ready for the next ending (repeat one)
    if (engine.playing != _lastPlaying) {
      _lastPlaying = engine.playing;
      _notify();
    }
    if (!_lyricsTried && engine.duration > Duration.zero) {
      _lyricsTried = true;
      _loadLyrics();
    }
    if (engine.completed && !_endHandled) {
      _endHandled = true;
      if (sleepTimer.takeEnd()) return notifyListeners();
      switch (store.get(S.repeat)) {
        case LoopMode.one:
          engine.replay();
        case LoopMode.all:
          go(1, wrap: true);
        case LoopMode.off:
          if (_pos < _order.length - 1) go(1);
      }
    }
    notifyListeners();
  }

  /// Saved lyrics the user loaded first, then lyrics embedded in the file's tags.
  Future<void> _loadLyrics() async {
    final s = song!;
    var text = store.lyrics[s.uri];
    if (text == null) {
      final tags = await engine.tags();
      text = tags.entries.where((e) => e.key.startsWith('lyrics') || e.key == 'unsyncedlyrics').map((e) => e.value).firstOrNull;
    }
    if (song?.uri != s.uri) return;
    lyrics = text == null ? null : Lyrics.parse(text);
    notifyListeners();
  }

  /// Saves [text] as this song's lyrics; null removes them (embedded lyrics show again).
  void setLyrics(String? text) {
    final s = song;
    if (s == null) return;
    store.setLyrics(s.uri, text);
    _loadLyrics();
  }

  void go(int step, {bool wrap = false}) {
    final n = _pos + step;
    if (n < 0 || n >= _order.length) {
      if (!wrap) return;
      _pos = (n % _order.length + _order.length) % _order.length;
    } else {
      _pos = n;
    }
    _load();
  }

  void previous() => engine.position.value > const Duration(seconds: 3) ? seek(Duration.zero) : go(-1, wrap: store.get(S.repeat) == LoopMode.all);
  void next() => go(1, wrap: store.get(S.repeat) == LoopMode.all);

  Future<void> seek(Duration d) async {
    await engine.seek(d);
    _notify();
  }

  void _onAction(String action, Duration position) {
    if (!_active) return;
    switch (action) {
      case 'play' when !engine.playing:
      case 'pause' when engine.playing:
        engine.playOrPause();
      case 'next':
        next();
      case 'prev':
        previous();
      case 'stop':
        stop();
      case 'seek':
        seek(position);
    }
  }
}
