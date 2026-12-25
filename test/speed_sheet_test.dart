import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/ui/speed_sheet.dart';

import 'fake_engine_bits.dart';

class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  double _rate = 1;
  @override
  double get rate => _rate;
  @override
  Future<void> setRate(double rate) async {
    _rate = rate;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<_Engine> _open(WidgetTester tester, {bool options = true, Size size = const Size(400, 800)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final e = _Engine();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SpeedSheet(engine: e, showOptions: options, onPicture: () {}, onTracks: () {}, onClose: () {}),
      ),
    ),
  );
  return e;
}

void main() {
  test('speeds are shown with at most two decimals and no trailing zeros', () {
    expect(formatSpeed(1), '1×');
    expect(formatSpeed(1.5), '1.5×');
    expect(formatSpeed(1.15), '1.15×');
    expect(formatSpeed(1.1500000001), '1.15×');
    expect(roundSpeed(9), 4.0);
    expect(roundSpeed(0.1), 0.25);
  });

  testWidgets('typing a speed and pressing Enter sets it', (tester) async {
    final e = await _open(tester);
    await tester.enterText(find.byType(TextField), '1.15');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(e.rate, 1.15);
  });

  testWidgets('a speed outside 0.25 to 4 is refused with a message and the speed is unchanged', (tester) async {
    final e = await _open(tester);
    await tester.enterText(find.byType(TextField), '9');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(e.rate, 1.0);
    expect(find.text('Use a speed from 0.25 to 4'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'abc'); // letters are not even accepted
    await tester.pump();
    expect(find.text('Use a speed from 0.25 to 4'), findsNothing);
  });

  testWidgets('a preset, plus, minus and reset change the speed', (tester) async {
    final e = await _open(tester);
    await tester.tap(find.text('1.5×'));
    await tester.pump();
    expect(e.rate, 1.5);
    await tester.tap(find.byTooltip('Faster'));
    await tester.pump();
    expect(e.rate, 1.55);
    await tester.tap(find.byTooltip('Slower'));
    await tester.pump();
    await tester.tap(find.byTooltip('Slower'));
    await tester.pump();
    expect(e.rate, 1.45);
    await tester.tap(find.text('Reset to 1×'));
    await tester.pump();
    expect(e.rate, 1.0);
  });

  testWidgets('the slider changes the speed in 0.05 steps', (tester) async {
    final e = await _open(tester);
    await tester.drag(find.byType(Slider), const Offset(60, 0));
    await tester.pump();
    expect(e.rate, greaterThan(1));
    expect(((e.rate * 100).round() % 5), 0);
  });

  testWidgets('the Picture and Audio rows can be left out for a short screen', (tester) async {
    await _open(tester, options: true);
    expect(find.text('Picture & sound'), findsOneWidget);
    expect(find.text('Audio & subtitles'), findsOneWidget);
    await _open(tester, options: false);
    expect(find.text('Picture & sound'), findsNothing);
  });

  testWidgets('it fits a short landscape screen without overflowing', (tester) async {
    await _open(tester, options: false, size: const Size(640, 300));
    expect(tester.takeException(), isNull);
  });
}
