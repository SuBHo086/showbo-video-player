import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'engine/media_kit_engine.dart';
import 'engine/playback_engine.dart';
import 'library/library.dart';
import 'music/music_controller.dart';
import 'platform/device.dart';
import 'store/app_store.dart';
import 'ui/lang.dart';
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
    if (!store.isSet(S.frost)) store.set(S.frost, 0.5); // without blur, clear panels are hard to read
    if (!store.isSet(S.lightEffects)) store.set(S.lightEffects, true);
  }
  final engine = MediaKitEngine(verboseLog: store.get(S.devMode) && store.get(S.devVerboseLog));
  runApp(ShowBoApp(engine: engine, store: store, library: Library(store), music: MusicController(engine, store)));
}

class ShowBoApp extends StatefulWidget {
  const ShowBoApp({super.key, required this.engine, required this.store, required this.library, required this.music});
  final PlaybackEngine engine;
  final MusicController music;
  final AppStore store;
  final Library library;
  @override
  State<ShowBoApp> createState() => _ShowBoAppState();
}

class _ShowBoAppState extends State<ShowBoApp> {
  AppStore get store => widget.store;
  Widget? _app;
  int? _drawn;

  /// A playing video saves its place every few seconds. That changes nothing here, and a new theme would draw every screen again.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      if (_drawn == store.revision) return _app!;
      _drawn = store.revision;
      return _app = _build();
    },
  );

  Widget _build() => MaterialApp(
    title: 'ShowBo',
    locale: Locale((appLanguage = store.get(S.language)).code),
    supportedLocales: [for (final l in Language.values) Locale(l.code)],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
    home: LibraryScreen(engine: widget.engine, store: store, library: widget.library, music: widget.music),
  );
}
