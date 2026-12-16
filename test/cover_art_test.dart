import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/music_screen.dart';

const _song = SongItem(id: 1, uri: 'file:///a.mp3', title: 'a', artist: 'b', album: 'c', albumId: 0, duration: Duration(minutes: 3), size: 0);

Widget _app(CoverShape shape, {bool spinning = false}) => MaterialApp(
  home: Center(
    child: CoverArt(song: _song, size: 200, shape: shape, spinning: spinning),
  ),
);

void main() {
  testWidgets('every cover shape draws at its size without errors', (tester) async {
    for (final shape in CoverShape.values) {
      await tester.pumpWidget(_app(shape));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$shape');
      expect(find.byType(CoverArt), findsOneWidget);
    }
  });

  testWidgets('the CD turns while playing and hold still when paused', (tester) async {
    for (final shape in [CoverShape.cd]) {
      await tester.pumpWidget(_app(shape, spinning: true));
      final turns = () => tester.widget<RotationTransition>(find.byType(RotationTransition)).turns.value;
      final before = turns();
      await tester.pump(const Duration(seconds: 1));
      expect(turns(), isNot(before), reason: '$shape spins');
      await tester.pumpWidget(_app(shape, spinning: false));
      final held = turns();
      await tester.pump(const Duration(seconds: 1));
      expect(turns(), held, reason: '$shape holds');
    }
  });
}
