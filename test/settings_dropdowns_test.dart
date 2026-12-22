import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/settings_screen.dart';
import 'package:showbo/ui/tokens.dart';

void main() {
  testWidgets('every "More options" and drop-down on every settings page opens without errors', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = AppStore.memory();
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, store),
        home: Scaffold(body: SettingsList(store: store)),
      ),
    );
    var opened = 0;
    for (final group in ['Look', 'Player', 'Sound and music', 'Subtitles']) {
      await tester.tap(find.text(group));
      await tester.pumpAndSettle();
      final page = find.byType(Scrollable).last;
      final done = <Key>{};
      // Walk down the page, opening whatever hasn't been opened yet.
      for (var step = 0; step < 80; step++) {
        final more = find.text('More options').hitTestable();
        final shut = find.byType(ExpansionTile).evaluate().map((e) => e.widget.key!).where((k) => !done.contains(k)).toList();
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more.first);
        } else if (shut.isNotEmpty) {
          final tile = find.byKey(shut.first);
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(find.descendant(of: tile, matching: find.byType(ListTile)).first);
          done.add(shut.first);
          opened++;
        } else {
          await tester.drag(page, const Offset(0, -500), warnIfMissed: false);
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: group);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(opened, greaterThan(15));
  });
}
