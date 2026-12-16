import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(find.text('PLAYBACK'), findsOneWidget);
    expect(find.text('Row A'), findsNothing);
    expect(find.text('Row B'), findsNothing);

    await tester.tap(find.text('APPEARANCE'));
    await tester.pump();
    expect(find.text('Row A'), findsOneWidget);
    expect(find.text('Row B'), findsNothing);

    await tester.tap(find.text('PLAYBACK'));
    await tester.pump();
    expect(find.text('Row A'), findsOneWidget); // several can be open at once
    expect(find.text('Row B'), findsOneWidget);

    await tester.tap(find.text('APPEARANCE'));
    await tester.pump();
    expect(find.text('Row A'), findsNothing);
  });
}
