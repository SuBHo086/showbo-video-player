import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Auto sync for a subtitle file: finds how far its lines are shifted from the speech in the video's sound.
/// Works on the device: the app measures the soundtrack (the same analysis as the music visualizer) and
/// lines up "someone is talking" with "a subtitle is on screen". Nothing is uploaded anywhere.

/// Subtitle file bytes as text: UTF-8 if valid, else Latin-1 (older Western subtitle files).
String decodeSubtitle(Uint8List bytes) {
  var s = utf8.decode(bytes, allowMalformed: true);
  if (s.contains('�')) s = latin1.decode(bytes);
  return s.startsWith('﻿') ? s.substring(1) : s;
}

/// Start and end of every line in an SRT, WebVTT or ASS/SSA file.
List<(Duration, Duration)> parseCues(String text) {
  final out = <(Duration, Duration)>[];
  // SRT 00:01:02,500 --> 00:01:04,000 · VTT 01:02.500 --> 01:04.000
  final arrow = RegExp(r'((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})');
  for (final m in arrow.allMatches(text)) {
    final a = _time(m[1]!), b = _time(m[2]!);
    if (a != null && b != null && b > a) out.add((a, b));
  }
  if (out.isNotEmpty) return out;
  // ASS: Dialogue: 0,0:01:02.50,0:01:04.00,Style,...
  final dialogue = RegExp(r'^Dialogue:\s*[^,]*,([^,]+),([^,]+),', multiLine: true);
  for (final m in dialogue.allMatches(text)) {
    final a = _time(m[1]!.trim()), b = _time(m[2]!.trim());
    if (a != null && b != null && b > a) out.add((a, b));
  }
  return out;
}

Duration? _time(String s) {
  final parts = s.replaceAll(',', '.').split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  final sec = double.tryParse(parts.last);
  final min = int.tryParse(parts[parts.length - 2]);
  final hours = parts.length == 3 ? int.tryParse(parts[0]) : 0;
  if (sec == null || min == null || hours == null) return null;
  return Duration(microseconds: ((hours * 3600 + min * 60 + sec) * 1e6).round());
}

/// The shift that best lines the [cues] up with speech in a soundtrack analysis ([bands] levels 0–255 per frame,
/// [fps] frames a second, bands log-spaced 40 Hz–16 kHz). Positive: show the subtitles later.
/// Null when no shift stands out clearly (music-only video, or subtitles for another cut of the film).
/// Pass a record so it can run in a background isolate.
Duration? bestOffset(({List<(Duration, Duration)> cues, Uint8List data, int fps, int bands, int maxShiftSeconds}) a) {
  const rate = 10; // work at 10 steps a second: 0.1 s precision
  final frames = a.data.length ~/ a.bands;
  final step = a.fps / rate;
  final n = (frames / step).floor();
  if (n < rate * 30 || a.cues.isEmpty) return null;

  // Speech sits around 300–3400 Hz: those bands' level, minus the level of the rest (music and noise are broader).
  final lo = (math.log(300 / 40) / math.log(16000 / 40) * a.bands).round();
  final hi = (math.log(3400 / 40) / math.log(16000 / 40) * a.bands).round().clamp(lo + 1, a.bands);
  final voice = Float64List(n);
  for (var i = 0; i < n; i++) {
    final f = (i * step).floor();
    var v = 0.0, rest = 0.0;
    for (var b = 0; b < a.bands; b++) {
      final x = a.data[f * a.bands + b].toDouble();
      if (b >= lo && b < hi) {
        v += x;
      } else {
        rest += x;
      }
    }
    voice[i] = v / (hi - lo) - 0.5 * rest / math.max(1, a.bands - (hi - lo));
  }
  // Remove slow loudness changes (loud scenes vs quiet ones): compare each moment with the 20 s around it.
  final local = Float64List(n), sum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    sum[i + 1] = sum[i] + voice[i];
  }
  const half = rate * 10;
  for (var i = 0; i < n; i++) {
    final s = math.max(0, i - half), e = math.min(n, i + half);
    local[i] = voice[i] - (sum[e] - sum[s]) / (e - s);
  }

  final on = <int>[];
  for (final (s, e) in a.cues) {
    for (var i = (s.inMilliseconds * rate / 1000).floor(); i < (e.inMilliseconds * rate / 1000).ceil(); i++) {
      on.add(i);
    }
  }
  final max = a.maxShiftSeconds * rate;
  final scores = Float64List(max * 2 + 1);
  for (var k = -max; k <= max; k++) {
    var score = 0.0;
    var count = 0;
    for (final i in on) {
      final j = i + k;
      if (j < 0 || j >= n) continue;
      score += local[j];
      count++;
    }
    scores[k + max] = count == 0 ? 0 : score / count;
  }
  var best = 0;
  for (var i = 1; i < scores.length; i++) {
    if (scores[i] > scores[best]) best = i;
  }
  // The winner has to stand well clear of the other shifts.
  final mean = scores.reduce((x, y) => x + y) / scores.length;
  final sd = math.sqrt(scores.map((x) => (x - mean) * (x - mean)).reduce((x, y) => x + y) / scores.length);
  if (sd == 0 || (scores[best] - mean) / sd < 4) return null;
  return Duration(milliseconds: (best - max) * 1000 ~/ rate);
}
