import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

const _long = 'A very long video name that cannot possibly fit in a narrow box 1080p';

Future<void> _show(WidgetTester tester, Widget child, {bool still = false}) => tester.pumpWidget(
  MaterialApp(
    theme: Tokens.theme(Brightness.dark, AppStore.memory()),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Scaffold(
        body: Center(child: SizedBox(width: 120, child: child)),
      ),
    ),
  ),
);

double _shift(WidgetTester tester) {
  final t = find.descendant(of: find.byType(Marquee), matching: find.byType(Transform));
  if (t.evaluate().isEmpty) return 0;
  return tester.widget<Transform>(t.first).transform.getTranslation().x;
}

void main() {
  testWidgets('a long name scrolls after a pause, a short one stays put', (tester) async {
    await _show(tester, const Marquee(_long));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(_shift(tester), 0, reason: 'pauses at the start');
    await tester.pump(const Duration(seconds: 3));
    expect(_shift(tester), lessThan(-10), reason: 'then moves left');

    await _show(tester, const Marquee('Short'));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Short'), findsOneWidget);
    expect(_shift(tester), 0);
  });

  testWidgets('in lists it waits for the mouse', (tester) async {
    await _show(tester, const Marquee(_long, hoverOnly: true));
    await tester.pump(const Duration(seconds: 3));
    expect(_shift(tester), 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(Marquee)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100)); // the animation's clock starts on this frame
    await tester.pump(const Duration(seconds: 3));
    expect(_shift(tester), lessThan(-10));
  });

  testWidgets('stays still with "…" when animations are off', (tester) async {
    await _show(tester, const Marquee(_long), still: true);
    await tester.pump(const Duration(seconds: 3));
    expect(_shift(tester), 0);
    expect(tester.widget<Text>(find.text(_long)).overflow, TextOverflow.ellipsis);
  });

  testWidgets('a scrolling name inside a Column keeps the text height (player panel, cards)', (tester) async {
    await _show(tester, const Column(mainAxisSize: MainAxisSize.min, children: [Marquee(_long), Text('below')]));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Marquee)).height, lessThan(40));
    await _show(tester, const SizedBox());
  });
}
