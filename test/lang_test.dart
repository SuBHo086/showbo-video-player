import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/lang.dart' as l;
import 'package:showbo/ui/player_actions.dart';
import 'package:showbo/ui/settings_screen.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/translations.dart';

void main() {
  tearDown(() => l.appLanguage = Language.english);

  test('every translation is filled in and keeps its names and numbers', () {
    final gap = RegExp(r'\{(\d?)\}');
    translations.forEach((en, t) {
      final gaps = '{}'.allMatches(en).length;
      for (final s in [t.$1, t.$2]) {
        expect(s.trim(), isNotEmpty, reason: en);
        expect(gap.allMatches(s).length, lessThanOrEqualTo(gaps), reason: en);
        for (final g in gap.allMatches(s)) {
          if (g[1]!.isNotEmpty) expect(int.parse(g[1]!), inInclusiveRange(1, gaps), reason: en);
        }
      }
    });
  });

  test('texts with a gap, texts inside them, and texts without a translation', () {
    expect(l.tr('Delete 3 videos?'), 'Delete 3 videos?');
    l.appLanguage = Language.bengali;
    expect(l.tr('Settings'), 'সেটিংস');
    expect(l.tr('12 videos'), '12টি ভিডিও');
    expect(l.tr('Synced: subtitles moved 1.2 s later.'), 'মেলানো হয়েছে: সাবটাইটেল 1.2 সেকেন্ড পরে হয়েছে।');
    expect(l.tr('Made 3 groups.'), '3টি গ্রুপ বানানো হয়েছে।');
    expect(l.tr('Ends at 10:57 AM'), 'শেষ হবে 10:57 AM');
    expect(l.tr('MediaCodec'), 'MediaCodec');
    l.appLanguage = Language.hindi;
    expect(l.tr('12 videos'), '12 वीडियो');
  });

  test('every player action has a translated name', () {
    for (final a in PlayerAction.values) {
      expect(translations.containsKey(a.label), isTrue, reason: a.label);
    }
  });

  for (final desktop in [false, true]) {
    testWidgets('settings in Hindi: nothing left in English but names (${desktop ? 'desktop' : 'phone'})', (tester) async {
      l.appLanguage = Language.hindi;
      Device.pretendDesktop = desktop;
      addTearDown(() => Device.pretendDesktop = null);
      tester.view.physicalSize = const Size(700, 14000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (_) async => null);
      final store = AppStore.memory();
      await tester.pumpWidget(
        MaterialApp(
          theme: Tokens.theme(Brightness.dark, store),
          home: Scaffold(body: SettingsList(store: store)),
        ),
      );
      final left = <String>{};
      void look() {
        for (final t in tester.widgetList<Text>(find.byType(Text))) {
          final s = t.data ?? '';
          if (RegExp('[A-Za-z]{3}').hasMatch(s) && !RegExp('[ऀ-ॿ]').hasMatch(s)) left.add(s);
        }
      }

      look();
      for (final group in ['Look', 'Player', 'Sound and music', 'Subtitles', 'Privacy', 'About']) {
        final row = find.text(l.tr(group));
        if (row.evaluate().isEmpty) continue;
        await tester.tap(row.first);
        await tester.pumpAndSettle();
        for (final more in find.text(l.tr('More options')).evaluate().toList()) {
          await tester.tap(find.byWidget(more.widget));
          await tester.pumpAndSettle();
        }
        for (var i = 0; i < find.byType(ExpansionTile).evaluate().length; i++) {
          await tester.tap(find.byType(ExpansionTile).at(i));
          await tester.pumpAndSettle();
        }
        look();
        if (find.byType(BackButton).evaluate().isNotEmpty) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
      }
      // Names: languages, fonts, effects and the maker.
      const names = {
        'Sunset', 'Ember', 'Pulse wave', 'Nebula', 'Fluid', 'Aurora', 'Flare', 'Drift', 'Echo', 'Serif', //
        'English', 'SuBHo', 'ShowBo', 'Instagram · @subho.dev_86',
      };
      expect(left.difference(names), <String>{});
    });
  }
}
