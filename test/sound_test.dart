import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';

void main() {
  test('flat and neutral means no filters at all', () {
    expect(const SoundSettings().toFilterChain(), '');
    expect(const SoundSettings(on: false, eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0]).toFilterChain(), '');
  });

  test('boosts are lowered by the biggest boost when distortion protection is on', () {
    final s = const SoundSettings(eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, -3], bass: 4).toFilterChain();
    expect(s, startsWith('lavfi=[volume=-6.0dB,'));
    expect(s, contains('equalizer=f=31:t=o:w=1:g=6.0'));
    expect(s, contains('equalizer=f=16000:t=o:w=1:g=-3.0'));
    expect(s, contains('equalizer=f=80:t=o:w=2:g=4.0'));
    expect(const SoundSettings(eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0], antiClip: false).toFilterChain(), isNot(contains('volume')));
  });

  test('balance, width and mono use pan after converting to stereo', () {
    final left = const SoundSettings(balance: -0.5).toFilterChain();
    expect(left, 'format=channels=stereo,lavfi=[pan=stereo|c0=1.000*c0-0.000*c1|c1=0.500*c1-0.000*c0]');
    expect(const SoundSettings(mono: true).toFilterChain(), contains('c0=0.500*c0+0.500*c1'));
    expect(const SoundSettings(width: 0.5).toFilterChain(), contains('c0=1.500*c0-0.500*c1'));
  });

  test('uses only filters present in the bundled engine', () {
    final s = const SoundSettings(
      eq: [1, 2, 3, 4, 5, -1, -2, -3, -4, -5],
      preamp: 3,
      bass: 6,
      treble: 6,
      balance: 0.3,
      width: 0.4,
      mono: false,
    ).toFilterChain();
    final inner = RegExp(r'lavfi=\[(.*)\]').firstMatch(s)!.group(1)!;
    final names = inner.split(',').map((f) => f.split('=').first).toSet();
    expect(names.difference({'volume', 'equalizer', 'pan'}), isEmpty);
  });
}
