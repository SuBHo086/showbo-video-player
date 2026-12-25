import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

void main() {
  Future<void> show(WidgetTester tester, AppStore store) => tester.pumpWidget(
    ListenableBuilder(
      listenable: store,
      builder: (_, _) => MaterialApp(
        theme: Tokens.theme(Brightness.dark, store),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: ChoiceRow<SkipAnimation>(
            label: 'Skip animation',
            value: store.get(S.skipAnimation),
            options: [for (final a in SkipAnimation.values) (a, a.name)],
            onChanged: (v) => store.set(S.skipAnimation, v),
          ),
        ),
      ),
    ),
  );

  testWidgets('the highlight glides to the tapped option without rebuilding the rows', (tester) async {
    final store = AppStore.memory();
    await show(tester, store);
    final list = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_OptionList');
    await tester.tap(find.text('off'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(((tester.state(list) as dynamic).highlight as Animation<double>).value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(store.get(S.skipAnimation), SkipAnimation.off);
  });

  testWidgets('with reduced motion it is there at once', (tester) async {
    final store = AppStore.memory()..set(S.motion, Motion.reduced);
    await show(tester, store);
    await tester.tap(find.text('off'));
    await tester.pump();
    final list = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_OptionList');
    expect(((tester.state(list) as dynamic).highlight as Animation<double>).value, 1);
  });
}
