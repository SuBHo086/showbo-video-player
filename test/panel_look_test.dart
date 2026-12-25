import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/choice_previews.dart';
import 'package:showbo/ui/settings_screen.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

void main() {
  test('Centre controls and Frosted panels are the defaults; older installs get them unless something else was picked', () {
    (BarLayout, PanelLook) look(AppStore s) => (s.get(S.barLayout), s.get(S.panelLook));
    AppStore saved(int version, String bar, String panel) => AppStore.memory({
      'version': version,
      'settings': {'barLayout': bar, 'panelLook': panel},
    });
    expect(look(AppStore.memory()), (BarLayout.centre, PanelLook.frosted));
    expect(look(saved(3, 'floating', 'glass')), (BarLayout.centre, PanelLook.frosted), reason: 'the old defaults');
    expect(look(saved(3, 'video', 'dark')), (BarLayout.video, PanelLook.dark), reason: 'their own choice');
    expect(look(saved(4, 'floating', 'glass')), (BarLayout.floating, PanelLook.glass), reason: 'picked after the change');
  });

  testWidgets('Panel opacity changes the preview at once for Frosted, and is only offered where it does something', (tester) async {
    tester.view.physicalSize = const Size(412, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = AppStore.memory();
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.light, store),
        home: Scaffold(body: SettingsList(store: store)),
      ),
    );
    await tester.tap(find.text('Player'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Panel opacity'));
    await tester.pumpAndSettle();

    double alpha() => ShowBoStyle.of(tester.element(find.descendant(of: find.byType(PanelPreview), matching: find.byType(Glass)))).glass.a;
    expect(alpha(), closeTo(.16, .01));
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    expect(store.get(S.frost), .9);
    expect(alpha(), closeTo(.9, .01));
    expect(store.get(S.glass), S.glass.fallback, reason: 'the Glass look keeps its own opacity');

    store.set(S.panelLook, PanelLook.solid);
    await tester.pumpAndSettle();
    expect(find.text('Panel opacity'), findsNothing);
    store.set(S.panelLook, PanelLook.dark);
    await tester.pumpAndSettle();
    expect(find.text('Panel opacity'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
