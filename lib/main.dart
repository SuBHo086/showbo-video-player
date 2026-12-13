import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'engine/media_kit_engine.dart';
import 'library/library.dart';
import 'music/music_controller.dart';
import 'platform/device.dart';
import 'store/app_store.dart';
import 'ui/library_screen.dart';
import 'ui/tokens.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Device.launchArgs = args;
  MediaKit.ensureInitialized();
  final store = await AppStore.load();
  // Low-memory phones start with the heavy effects off; the user can turn them back on in Settings.
  if (await Device.isLowEnd()) {
    if (!store.isSet(S.blur)) store.set(S.blur, false);
    if (!store.isSet(S.lightEffects)) store.set(S.lightEffects, true);
  }
  final engine = MediaKitEngine(verboseLog: store.get(S.devMode) && store.get(S.devVerboseLog));
  runApp(ShowBoApp(engine: engine, store: store, library: Library(store), music: MusicController(engine, store)));
}

class ShowBoApp extends StatelessWidget {
  const ShowBoApp({super.key, required this.engine, required this.store, required this.library, required this.music});
  final MediaKitEngine engine;
  final MusicController music;
  final AppStore store;
  final Library library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      title: 'ShowBo',
      debugShowCheckedModeBanner: false,
      theme: Tokens.theme(Brightness.light, store),
      darkTheme: Tokens.theme(Brightness.dark, store),
      themeMode: store.get(S.themeMode),
      themeAnimationDuration: store.get(S.motion) == Motion.smooth ? const Duration(milliseconds: 250) : Duration.zero,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(mq.textScaler.scale(1) * store.get(S.uiScale))),
          child: child!,
        );
      },
      home: LibraryScreen(engine: engine, store: store, library: library, music: music),
    ),
  );
}
