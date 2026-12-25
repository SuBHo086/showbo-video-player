import 'package:showbo/engine/playback_engine.dart';

/// The engine members most tests don't care about, so each stand-in needn't repeat them.
mixin EngineBits implements PlaybackEngine {
  (Duration?, Duration?) loop = (null, null);
  double level = 0;
  @override
  List<Chapter> chapters = const [];
  @override
  Future<void> setLoop(Duration? a, Duration? b) async => loop = (a, b);
  @override
  Future<void> setLevel(double db) async => level = db;
  @override
  Future<void> replay() async {
    await seek(Duration.zero);
    if (!playing) await playOrPause();
  }

  @override
  Duration get audioDelay => Duration.zero;
  @override
  Duration get subtitleDelay => Duration.zero;
  @override
  Future<Map<String, String>> stats() async => const {};
  @override
  set backgroundPlay(bool on) {}
  @override
  Future<void> setStyledSubtitles(bool on, {double scale = 1}) async {}
}
