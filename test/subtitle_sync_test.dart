import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/subtitle_sync.dart';

void main() {
  test('reads SRT, VTT and ASS times', () {
    expect(parseCues('1\n00:01:02,500 --> 00:01:04,000\nHi\n'), [(const Duration(seconds: 62, milliseconds: 500), const Duration(seconds: 64))]);
    expect(parseCues('WEBVTT\n\n01:02.500 --> 01:04.000\nHi\n').single.$1, const Duration(seconds: 62, milliseconds: 500));
    expect(parseCues('[Events]\nDialogue: 0,0:01:02.50,0:01:04.00,Default,,0,0,0,,Hi\n').single.$2, const Duration(seconds: 64));
  });

  // A made-up soundtrack: noise everywhere, plus speech-band sound while people talk.
  Uint8List soundtrack(List<(Duration, Duration)> speech, {required int seconds, int seed = 1}) {
    const fps = 30, bands = 32;
    final r = math.Random(seed), out = Uint8List(seconds * fps * bands);
    for (var f = 0; f < seconds * fps; f++) {
      final t = Duration(microseconds: f * 1000000 ~/ fps);
      final talking = speech.any((c) => t >= c.$1 && t < c.$2);
      for (var b = 0; b < bands; b++) {
        out[f * bands + b] = (90 + r.nextInt(40) + (talking && b >= 11 && b < 24 ? 50 : 0)).clamp(0, 255);
      }
    }
    return out;
  }

  final r = math.Random(7);
  final cues = <(Duration, Duration)>[];
  for (var t = 5000; t < 590000; t += 3000 + r.nextInt(6000)) {
    cues.add((Duration(milliseconds: t), Duration(milliseconds: t + 1000 + r.nextInt(2500))));
  }

  for (final shift in [2500, -4300, 0]) {
    test('finds a ${shift / 1000} s shift', () {
      final speech = [for (final (s, e) in cues) (s + Duration(milliseconds: shift), e + Duration(milliseconds: shift))];
      final found = bestOffset((cues: cues, data: soundtrack(speech, seconds: 600), fps: 30, bands: 32, maxShiftSeconds: 60));
      expect(found, isNotNull);
      expect((found!.inMilliseconds - shift).abs(), lessThanOrEqualTo(100));
    });
  }

  test('gives up when nobody talks', () {
    expect(bestOffset((cues: cues, data: soundtrack(const [], seconds: 600), fps: 30, bands: 32, maxShiftSeconds: 60)), isNull);
  });
}
