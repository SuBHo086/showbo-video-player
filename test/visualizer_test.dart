import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/visualizer.dart';

import 'fake_engine_bits.dart';

class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(const Duration(seconds: 1));
  @override
  bool get playing => true;
  @override
  double get rate => 1;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('every visualizer style has a wide and a tall picture', () {
    for (final style in VisualizerStyle.values.where((s) => s != VisualizerStyle.off)) {
      for (final wide in [true, false]) {
        expect(File(visualizerScene(style, wide: wide)!).existsSync(), isTrue, reason: '$style wide: $wide');
      }
    }
  });

  testWidgets('every visualizer style keeps animating while music plays', (tester) async {
    final data = SpectrumData(30, 32, Uint8List.fromList(List.generate(30 * 32 * 5, (i) => (i * 37) % 256)));
    for (final light in [false, true]) {
      for (final style in VisualizerStyle.values.where((s) => s != VisualizerStyle.off)) {
        await tester.pumpWidget(
          MaterialApp(
            home: Visualizer(
              key: ValueKey('$style $light'),
              light: light,
              engine: _Engine(),
              data: data,
              style: style,
              intensity: 1,
              colors: visualizerColors(style, const Color(0xFFF16447), useAccent: false),
              background: const SizedBox(),
              cover: (d) => SizedBox.square(dimension: d),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.binding.hasScheduledFrame, isTrue, reason: '$style (light: $light) stopped drawing');
      }
    }
    await tester.pumpWidget(const SizedBox()); // disposes the ticker
  });
}
