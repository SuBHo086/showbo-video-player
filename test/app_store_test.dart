import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/store/app_store.dart';

void main() {
  test('round-trips settings, positions, watched marks and groups', () {
    final a = AppStore.memory();
    a.set(S.themeMode, ThemeMode.dark);
    a.set(S.accent, 0xFF22AAFF);
    a.set(S.progressStyle, ProgressStyle.curved);
    a.set(S.eq, [3, 0, -2, 0, 6, 0, 0, 0, 0, 1]);
    a.savePosition('v1', const Duration(minutes: 3), const Duration(minutes: 40));
    a.savePosition('v2', const Duration(minutes: 39, seconds: 55), const Duration(minutes: 40));
    final g = a.createGroup('  Movies ');
    a.toggleInGroup(g, 'v1');

    final b = AppStore.memory(a.toJson());
    expect(b.get(S.themeMode), ThemeMode.dark);
    expect(b.get(S.accent), 0xFF22AAFF);
    expect(b.get(S.progressStyle), ProgressStyle.curved);
    expect(b.get(S.eq), [3, 0, -2, 0, 6, 0, 0, 0, 0, 1]);
    expect(b.positionOf('v1'), const Duration(minutes: 3));
    expect(b.isWatched('v2'), isTrue);
    expect(b.positionOf('v2'), isNull);
    expect(b.groups.single.name, 'Movies');
    expect(b.groups.single.uris, ['v1']);
  });

  test('rewatching a watched video shows progress again, finishing re-marks it', () {
    final a = AppStore.memory();
    expect(a.savePosition('v', const Duration(minutes: 40), const Duration(minutes: 40)), isTrue);
    a.savePosition('v', const Duration(minutes: 5), const Duration(minutes: 40));
    expect(a.positionOf('v'), const Duration(minutes: 5));
    a.savePosition('v', const Duration(minutes: 40), const Duration(minutes: 40));
    expect(a.positionOf('v'), isNull);
    expect(a.isWatched('v'), isTrue);
  });

  test('private mode (history off) saves nothing', () {
    final a = AppStore.memory()..set(S.history, false);
    a.savePosition('v', const Duration(minutes: 5), const Duration(minutes: 40));
    expect(a.positionOf('v'), isNull);
  });

  test('damaged or out-of-range data falls back to defaults', () {
    final a = AppStore.memory({
      'settings': {
        'skipSeconds': 'ten',
        'themeMode': 'purple',
        'subtitleScale': 99,
        'eq': [1, 2],
        'glass': 0.1,
      },
      'positions': {'a': 'x'},
      'groups': [
        {'id': 1},
      ],
      'watched': [1, 'ok'],
    });
    expect(a.get(S.skipSeconds), 10);
    expect(a.get(S.themeMode), ThemeMode.system);
    expect(a.get(S.subtitleScale), 1.0);
    expect(a.get(S.eq), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(a.get(S.glass), 0.78);
    expect(a.positionOf('a'), isNull);
    expect(a.groups, isEmpty);
    expect(a.isWatched('ok'), isTrue);
    expect(AppStore.memory('not a map').get(S.resume), isTrue);
  });

  test('set ignores out-of-range values and stores equalizer gains as decimals', () {
    final a = AppStore.memory();
    a.set(S.glass, 5.0);
    expect(a.get(S.glass), 0.78);
    a.set(S.eq, [3, 0, -2, 0, 6, 0, 0, 0, 0, 0]);
    expect(a.get(S.eq), isA<List<double>>());
    expect(AppStore.memory(a.toJson()).get(S.eq), [3.0, 0.0, -2.0, 0.0, 6.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    a.saveEqPreset(' Mine ', [1, 1, 1, 1, 1, 1, 1, 1, 1, 1]);
    expect(AppStore.memory(a.toJson()).eqPresets['Mine'], hasLength(10));
  });

  test('forget removes a deleted file everywhere', () {
    final a = AppStore.memory();
    final g = a.createGroup('Kids');
    a.toggleInGroup(g, 'u');
    a.savePosition('u', const Duration(minutes: 5), const Duration(minutes: 40));
    a.forget(['u']);
    expect(g.uris, isEmpty);
    expect(a.positionOf('u'), isNull);
    expect(a.continueWatching, isEmpty);
  });
}
