import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

void main() {
  testWidgets('hue works from white subtitles and the slider stays where dragged', (tester) async {
    var colour = Colors.white;
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, AppStore.memory()),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => ColorChooser(value: colour, presets: const [0xFFFFFFFF], onChanged: (c) => set(() => colour = c)),
          ),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Custom colour'));
    await tester.pumpAndSettle();

    final hue = find.byType(Slider).first;
    final r = tester.getRect(hue);
    await tester.tapAt(Offset(r.left + r.width / 3, r.center.dy)); // about 120°: green
    await tester.pumpAndSettle();

    final got = HSVColor.fromColor(colour);
    expect(colour, isNot(Colors.white), reason: 'moving hue on white changes the colour');
    expect(got.hue, inInclusiveRange(90, 150));
    expect(tester.widget<Slider>(hue).value, inInclusiveRange(90, 150), reason: 'the slider does not snap back to 0');
  });
}
