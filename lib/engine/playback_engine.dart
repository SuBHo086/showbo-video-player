import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// One audio or subtitle stream inside the open file.
@immutable
class EngineTrack {
  const EngineTrack(this.id, this.label, [this.detail]);
  final String id;
  final String label;
  final String? detail;
}

/// A named part of the open file, from the file itself.
@immutable
class Chapter {
  const Chapter(this.title, this.start);
  final String title;
  final Duration start;
}

/// How subtitles look; drawn by the app so every platform matches.
@immutable
class SubtitleLook {
  const SubtitleLook({this.scale = 1, this.color = const Color(0xFFFFFFFF), this.background = 0.55, this.bold = false, this.lift = 4, this.font});
  final double scale;
  final Color color;
  final double background; // 0–1 opacity of the box behind the text
  final bool bold;
  final double lift; // % of the picture height above the bottom edge
  final String? font; // a font the device already has; null is the default
}

/// Sound shaping for video and music. Built only from filters the bundled libmpv contains
/// (equalizer, volume, pan, plus mpv's own channel conversion), checked against the binary on 2026-12-12.
@immutable
class SoundSettings {
  const SoundSettings({
    this.on = true,
    this.eq = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.preamp = 0,
    this.bass = 0,
    this.treble = 0,
    this.balance = 0,
    this.width = 0,
    this.mono = false,
    this.antiClip = true,
  });

  static const bandsHz = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

  final bool on;
  final List<double> eq; // dB per band, -12…12
  final double preamp; // dB
  final double bass, treble; // dB boost, 0…12
  final double balance; // -1 left … 1 right
  final double width; // kept for saved settings; not applied: the bundled engines cannot mix channels
  final bool mono;
  final bool antiClip; // lower the overall level by the largest boost so loud parts don't distort

  /// The libmpv audio-filter chain, or '' for none.
  ///
  /// The bundled engines (Windows and Android) ship FFmpeg with only the `equalizer` filter: no volume, pan or
  /// resampler. So gain and balance are an equalizer so wide it is flat (±0.02 dB, 20 Hz–20 kHz), mono is mpv's own
  /// channel converter, and mpv converts to planar float first because FFmpeg cannot convert inside the graph.
  /// Stereo width needs channel mixing, which these engines cannot do, so it is not offered.
  String toFilterChain() {
    if (!on) return '';
    String n(double v) => v.toStringAsFixed(1);
    String flat(double db, [String? channel]) => 'equalizer=f=1000:t=q:w=0.001:g=${n(db)}${channel == null ? '' : ':c=$channel'}';
    final parts = <String>[];
    var gain = preamp;
    if (antiClip) gain -= [...eq, bass, treble].fold<double>(0, math.max);
    if (gain.abs() >= 0.05) parts.add(flat(gain));
    for (var i = 0; i < eq.length && i < bandsHz.length; i++) {
      if (eq[i].abs() >= 0.05) parts.add('equalizer=f=${bandsHz[i]}:t=o:w=1:g=${n(eq[i])}');
    }
    if (bass >= 0.05) parts.add('equalizer=f=80:t=o:w=2:g=${n(bass)}');
    if (treble >= 0.05) parts.add('equalizer=f=10000:t=o:w=2:g=${n(treble)}');
    if (balance.abs() >= 0.01) {
      final quieter = math.max(-60.0, 20 * math.log(1 - balance.abs()) / math.ln10); // fully to one side: -60 dB, silent
      parts.add(flat(quieter, balance > 0 ? 'FL' : 'FR'));
    }
    final stereo = mono || balance.abs() >= 0.01; // balance needs plain left/right; 5.1 etc. is downmixed properly first
    final pre = [if (mono) 'format=channels=mono', if (parts.isNotEmpty || mono) 'format=format=floatp${stereo ? ':channels=stereo' : ''}'];
    if (pre.isEmpty) return '';
    return [...pre, if (parts.isNotEmpty) 'lavfi=[${parts.join(',')}]'].join(',');
  }
}

/// How video is decoded. Auto picks per file; the other two are for finding out why a file misbehaves.
enum DecodeMode { auto, hardware, software }

/// The only way the UI talks to playback. Implementations wrap a media
/// engine (libmpv today); screens never import the engine package directly.
abstract class PlaybackEngine extends ChangeNotifier {
  /// Updates many times a second, so it is separate from [notifyListeners].
  ValueListenable<Duration> get position;
  Duration get duration;
  bool get playing;
  bool get buffering;
  bool get hasMedia;
  String? get title;
  String? get error;

  /// Hides the current error message.
  void dismissError();
  double get rate;

  /// True once the open file has played to its end.
  bool get completed;

  /// Picture shape after rotation metadata; null until the first frame is known.
  bool? get isLandscape;

  /// The file's own chapters, in order; empty if it has none.
  List<Chapter> get chapters;

  /// Plays the part from [a] to [b] over and over; either null turns it off. Cleared for each new file.
  Future<void> setLoop(Duration? a, Duration? b);

  /// Extra loudness in dB on top of [setGain], used to even out quiet and loud scenes. 0 is unchanged; cleared for each new file.
  Future<void> setLevel(double db);

  /// Whether sound goes on when the app is no longer on screen (phones).
  set backgroundPlay(bool on);

  /// ASS subtitles in the file's own colours, fonts and places, drawn on the picture; off shows them as plain lines.
  Future<void> setStyledSubtitles(bool on, {double scale = 1});

  List<EngineTrack> get audioTracks;
  List<EngineTrack> get subtitleTracks;
  String? get audioId;
  String? get subtitleId;
  String? get secondarySubtitleId;

  /// [uri] may be a file:// or an Android content:// address; files are read in place, never copied.
  Future<void> open(Uri uri, {String? title, Duration? start});

  /// Stops playback and releases the file.
  Future<void> close();
  Future<void> playOrPause();

  /// Plays from the start again, also after the end was reached.
  Future<void> replay();
  Future<void> setRate(double rate);
  Future<void> seek(Duration to);

  /// While the user drags the progress bar: shows the picture near [to] quickly (the nearest key frame), keeping up with
  /// the finger. The exact place comes from [seek] when the drag ends.
  Future<void> scrub(Duration to);
  Future<void> selectAudio(String id);

  /// null turns subtitles off.
  Future<void> selectSubtitle(String? id);

  /// A second language shown under the first; null turns it off.
  Future<void> selectSecondarySubtitle(String? id);

  /// Picture adjustments, -100…100 each, 0 = unchanged.
  Future<void> setPicture({required int brightness, required int contrast, required int saturation, required int gamma, required int hue});

  Future<void> setSound(SoundSettings sound);

  /// The open file's tags (title, artist, lyrics…), keys in lower case. Empty if none or not loaded yet.
  Future<Map<String, String>> tags();

  /// Developer settings. They take effect from the next file opened.
  /// [spareFrames] 0 keeps the engine's own number; [readAheadMb] is how much of the file is read ahead.
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0});

  /// What the engine reports about the open file and itself, by the engine's own property names. Missing ones are left out.
  Future<Map<String, String>> stats();

  /// The engine's recent messages, oldest first (kept in memory only).
  List<String> get logLines;

  /// Moves sound or subtitles earlier (negative) or later; resets to zero for each new file.
  Duration get audioDelay;
  Duration get subtitleDelay;
  Future<void> setAudioDelay(Duration d);
  Future<void> setSubtitleDelay(Duration d);

  bool get muted;

  /// Loudness on top of the phone's or computer's own volume: 1 is normal, up to 2 (200%). Cleared back to 1 for each video.
  Future<void> setGain(double gain);
  Future<void> setMuted(bool on);

  /// Enlarges the picture by [zoom] (1 = normal) around its centre moved by [pan] (fractions of the picture, -0.5…0.5).
  /// Resets to normal for each new file.
  Future<void> setZoom(double zoom, Offset pan);

  /// Pauses and shows the next (or previous) single frame. Completes when that frame is shown (or after a short wait).
  Future<void> frameStep({required bool forward});

  /// Frame-by-frame mode: no sound while stepping (the mute setting the user sees is left alone).
  Future<void> setFrameMode(bool on);

  /// The current frame as a PNG (or a smaller JPEG), without subtitles; null if there is no picture.
  Future<Uint8List?> snapshot({bool jpeg = false});

  /// Adds a subtitle file's [text] (SRT, VTT, ASS…) as a track and turns it on.
  Future<void> addSubtitle(String text, {required String title});

  /// The video surface. Subtitles are not drawn on it: the player places them with [buildSubtitles], so it knows where they are.
  Widget buildView({required SubtitleLook look, required BoxFit fit});

  /// The current subtitle lines as one block, sized for a picture of [area]. Empty when there is no line to show.
  Widget buildSubtitles({required SubtitleLook look, required Size area});
}
