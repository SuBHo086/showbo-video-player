import 'dart:math' as math;
import 'dart:typed_data';

/// The change in dB for each second that brings quiet and loud scenes closer together, from the soundtrack's band levels
/// (0–255 over 60 dB). The engines have no levelling filter, so the player turns the volume along this list.
/// [boost]/[cut] limit the change; near-silence keeps the last value, so hiss is not pulled up.
List<double> levelGains(Uint8List data, {required int fps, required int bands, double boost = 9, double cut = 9}) {
  final frames = data.length ~/ bands, seconds = (frames / fps).ceil();
  const quiet = -52.0;
  final loud = List<double>.filled(seconds, quiet);
  for (var s = 0; s < seconds; s++) {
    var sum = 0.0, n = 0;
    for (var f = s * fps; f < math.min(frames, (s + 1) * fps); f++) {
      for (var b = 0; b < bands; b++) {
        final v = data[f * bands + b];
        if (v > 0) sum += math.pow(10, (v / 255 * 60 - 60) / 10);
      }
      n++;
    }
    if (n > 0 && sum > 0) loud[s] = math.max(quiet, 10 * math.log(sum / n) / math.ln10);
  }
  final heard = loud.where((l) => l > quiet + 6).toList()..sort();
  if (heard.isEmpty) return List.filled(seconds, 0);
  final target = heard[heard.length * 6 ~/ 10]; // a little above the film's own middle, so most of it stays as it is
  final out = List<double>.filled(seconds, 0);
  var last = 0.0;
  for (var s = 0; s < seconds; s++) {
    // Loud moments count from one second ahead: the volume is already down when they start.
    final around = [for (var k = math.max(0, s - 2); k <= math.min(seconds - 1, s + 2); k++) loud[k]];
    final l = math.max(around.reduce((a, b) => a + b) / around.length, s + 1 < seconds ? loud[s + 1] - 3 : loud[s]);
    if (l > quiet + 6) last = ((target - l) * 0.7).clamp(-cut, boost);
    out[s] = last;
  }
  return out;
}
