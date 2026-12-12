import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';

void main() {
  test('flat and neutral means no filters at all', () {
    expect(const SoundSettings().toFilterChain(), '');
    expect(const SoundSettings(on: false, eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0]).toFilterChain(), '');
  });

  test('converts to planar float first: the engine cannot convert inside the filter graph', () {
    expect(
      const SoundSettings(eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0], antiClip: false).toFilterChain(),
      'format=format=floatp,lavfi=[equalizer=f=31:t=o:w=1:g=6.0]',
    );
  });

  test('boosts are lowered by the biggest boost when distortion protection is on, with a flat equalizer', () {
    final s = const SoundSettings(eq: [6, 0, 0, 0, 0, 0, 0, 0, 0, -3], bass: 4).toFilterChain();
    expect(s, startsWith('format=format=floatp,lavfi=[equalizer=f=1000:t=q:w=0.001:g=-6.0,'));
    expect(s, contains('equalizer=f=31:t=o:w=1:g=6.0'));
    expect(s, contains('equalizer=f=16000:t=o:w=1:g=-3.0'));
    expect(s, contains('equalizer=f=80:t=o:w=2:g=4.0'));
  });

  test('balance turns the other side down; fully over is silent', () {
    expect(const SoundSettings(balance: -0.5).toFilterChain(), 'format=format=floatp:channels=stereo,lavfi=[equalizer=f=1000:t=q:w=0.001:g=-6.0:c=FR]');
    expect(const SoundSettings(balance: 1).toFilterChain(), contains('g=-60.0:c=FL'));
  });

  test('mono uses the player\'s own converter', () {
    expect(const SoundSettings(mono: true).toFilterChain(), 'format=channels=mono,format=format=floatp:channels=stereo');
  });

  test('uses only the equalizer, the one filter in the bundled engines', () {
    final s = const SoundSettings(eq: [1, 2, 3, 4, 5, -1, -2, -3, -4, -5], preamp: 3, bass: 6, treble: 6, balance: 0.3, width: 0.4, mono: true).toFilterChain();
    final inner = RegExp(r'lavfi=\[(.*)\]').firstMatch(s)!.group(1)!;
    expect(inner.split(',').map((f) => f.split('=').first).toSet(), {'equalizer'});
  });
}
