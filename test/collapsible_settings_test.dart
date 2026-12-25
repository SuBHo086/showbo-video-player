import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/lang.dart';
import 'package:showbo/ui/settings_screen.dart';
import 'package:showbo/ui/widgets.dart';

void main() {
  testWidgets('sections start folded, open to their normal rows, and fold again', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: CollapsibleSettings(children: [SectionHeader('Appearance'), Text('Row A'), SectionHeader('Playback'), Text('Row B')])),
      ),
    );
    expect(find.text('APPEARANCE'), findsOneWidget);
    expect(find.text('Row A'), findsNothing);
    await tester.tap(find.text('APPEARANCE'));
    await tester.pump();
    expect(find.text('Row A'), findsOneWidget);
    await tester.tap(find.text('PLAYBACK'));
    await tester.pump();
    expect(find.text('Row B'), findsOneWidget); // several can be open at once
    await tester.tap(find.text('APPEARANCE'));
    await tester.pump();
    expect(find.text('Row A'), findsNothing);
  });

  testWidgets('the settings home lists groups, opens one on tap, and searches rows by title', (tester) async {
    Widget page(String t, List<String> s) => Scaffold(appBar: AppBar(title: Text('Page $t')));
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, AppStore.memory()),
        home: Scaffold(
          body: CategorySettings(
            pageBuilder: page,
            children: [
              const SectionHeader('Appearance'),
              SwitchListTile(title: const Text('Dark mode'), value: true, onChanged: (_) {}),
              const SectionHeader('Privacy'),
              SwitchListTile(title: const Text('Remember what I watch'), value: true, onChanged: (_) {}),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Look'), findsOneWidget);
    expect(find.text('Privacy'), findsOneWidget);
    expect(find.text('Player'), findsNothing, reason: 'a group with no sections is left out');
    await tester.tap(find.text('Look'));
    await tester.pumpAndSettle();
    expect(find.text('Page Look'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'remember');
    await tester.pump();
    expect(find.text('Remember what I watch'), findsOneWidget);
    expect(find.text('Dark mode'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('Nothing matches that.'), findsOneWidget);
  });
}
