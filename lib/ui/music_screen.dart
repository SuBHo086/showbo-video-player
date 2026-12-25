import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;

import '../library/library.dart';
import '../music/lyrics.dart';
import '../music/music_controller.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'equalizer_sheet.dart';
import 'format.dart';
import '../engine/sleep_timer.dart';
import 'player_more.dart';
import 'player_screen.dart' show PlayerTimeline;
import 'song_actions.dart';
import 'tokens.dart';
import 'visualizer.dart';
import 'widgets.dart';
import 'lang.dart';

/// Cover art, or a branded placeholder when the file has none.
class Art extends StatelessWidget {
  const Art({super.key, required this.song, required this.size, this.circle = false, this.iconAlignment = Alignment.center, this.iconScale = .42});
  final SongItem song;
  final double size;
  final bool circle;
  final Alignment iconAlignment; // where the song icon sits when the song has no cover
  final double iconScale;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = circle ? BorderRadius.circular(size) : BorderRadius.circular(math.min(Tokens.radiusSm * size / 48, 24));
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox.square(
        dimension: size,
        child: FutureBuilder<Uint8List?>(
          future: Device.art(song.id, song.uri),
          builder: (_, s) => s.data != null
              ? Image.memory(
                  s.data!,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 512),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [cs.primary.withValues(alpha: 0.55), cs.surfaceContainerHighest],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Align(
                    alignment: iconAlignment,
                    child: Icon(Icons.music_note_rounded, color: cs.onSurface, size: size * iconScale),
                  ),
                ),
        ),
      ),
    );
  }
}

void openNowPlaying(BuildContext context, MusicController music) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MusicPlayerScreen(music: music)));

enum _MusicView { songs, albums, artists, playlists }

/// The Music tab: every song on the device by title, album or artist.
class MusicTab extends StatefulWidget {
  const MusicTab({super.key, required this.library, required this.music, required this.query});
  final Library library;
  final MusicController music;
  final String query;
  @override
  State<MusicTab> createState() => _MusicTabState();
}

class _MusicTabState extends State<MusicTab> {
  _MusicView _view = _MusicView.songs;
  Library get lib => widget.library;

  void _play(List<SongItem> list, int i) {
    widget.music.play(list, i);
    openNowPlaying(context, widget.music);
  }

  void _push(String title, List<SongItem> list) => isWide(context)
      ? showPanel<void>(
          context,
          (_) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(title, icon: Icons.library_music_outlined),
              Expanded(child: _songList(list)),
            ],
          ),
        )
      : Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PageScaffold(
              appBar: AppBar(title: Text(title)),
              body: _songList(list),
              bottomNavigationBar: MiniPlayer(music: widget.music),
            ),
          ),
        );

  void _openPlaylist(VideoGroup p) {
    final view = PlaylistView(playlist: p, library: lib, music: widget.music, onPlay: _play);
    isWide(context)
        ? showPanel<void>(
            context,
            (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(p.name, icon: Icons.queue_music_rounded),
                Expanded(child: view),
              ],
            ),
          )
        : Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PageScaffold(
                appBar: AppBar(title: Name(p.name)),
                body: view,
                bottomNavigationBar: MiniPlayer(music: widget.music),
              ),
            ),
          );
  }

  Object? _keptFor, _keptValue;

  /// This page is drawn again on every play and pause; the songs are only sorted into albums or artists again when they change.
  T _kept<T>(String what, T Function() make) {
    final now = (what, lib.songs);
    if (_keptFor != now) {
      _keptFor = now;
      _keptValue = make();
    }
    return _keptValue as T;
  }

  Widget _songList(List<SongItem> list, {EdgeInsets padding = EdgeInsets.zero}) => list.isEmpty
      ? ListView(children: const [Note('No songs here.')])
      : isWide(context)
      ? SongTable(songs: list, music: widget.music, onPlay: _play)
      : ListView.builder(
          padding: padding,
          itemCount: list.length,
          itemBuilder: (context, i) {
            final s = list[i];
            return ListTile(
              leading: Art(song: s, size: 48),
              title: Marquee(s.title, hoverOnly: true),
              subtitle: Text('${s.artist} · ${formatTime(s.duration)}', maxLines: 1, overflow: TextOverflow.ellipsis),
              selected: widget.music.song?.uri == s.uri,
              onTap: () => _play(list, i),
              trailing: SongMenu(song: s, music: widget.music),
            );
          },
        );

  @override
  Widget build(BuildContext context) {
    if (lib.musicAccess != true) {
      return ListView(
        padding: const EdgeInsets.all(Tokens.pad * 2),
        children: [
          const Note(
            'ShowBo can list the music on this device so you can play it with the visualizer and equalizer. '
            'It only reads your files.',
          ),
          const SizedBox(height: Tokens.pad),
          Center(
            child: FilledButton.icon(
              onPressed: () => lib.requestAccess('audio'),
              icon: const Icon(Icons.library_music_rounded),
              label: const Text('Allow access to music'),
            ),
          ),
        ],
      );
    }
    const bottom = EdgeInsets.only(bottom: Tokens.navHeight * 2 + Tokens.pad * 3); // room for the mini player and the nav
    final q = widget.query;
    if (q.isNotEmpty) {
      return _songList(_kept('q$q', () => lib.songs.where((s) => '${s.title} ${s.artist} ${s.album}'.toLowerCase().contains(q)).toList()), padding: bottom);
    }
    final cs = Theme.of(context).colorScheme;
    Widget body;
    switch (_view) {
      case _MusicView.songs:
        body = _songList(lib.songs, padding: bottom);
      case _MusicView.albums:
        final (albums, keys) = _kept('albums', () {
          final albums = <Object, List<SongItem>>{};
          for (final s in lib.songs) {
            (albums[s.albumId == 0 ? s.album : s.albumId] ??= []).add(s); // Windows has no album numbers: by name
          }
          return (albums, albums.keys.toList()..sort((a, b) => albums[a]!.first.album.toLowerCase().compareTo(albums[b]!.first.album.toLowerCase())));
        });
        body = GridView.builder(
          padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.navHeight * 2 + Tokens.pad * 3),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            mainAxisSpacing: Tokens.pad,
            crossAxisSpacing: Tokens.pad,
            childAspectRatio: 0.78,
          ),
          itemCount: keys.length,
          itemBuilder: (context, i) {
            final list = albums[keys[i]]!, first = list.first;
            return InkWell(
              borderRadius: BorderRadius.circular(ShowBoStyle.of(context).radius),
              onTap: () => _push(first.album, list),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (_, c) => Art(song: first, size: c.maxWidth),
                  ),
                  const SizedBox(height: Tokens.gap),
                  Text(first.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                  Text(
                    first.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                ],
              ),
            );
          },
        );
      case _MusicView.artists:
        final (artists, names) = _kept('artists', () {
          final artists = <String, List<SongItem>>{};
          for (final s in lib.songs) {
            (artists[s.artist] ??= []).add(s);
          }
          return (artists, artists.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
        });
        body = ListView.builder(
          padding: bottom,
          itemCount: names.length,
          itemBuilder: (context, i) => ListTile(
            leading: Art(song: artists[names[i]]!.first, size: 48, circle: true),
            title: Text(names[i]),
            subtitle: Text('${artists[names[i]]!.length} ${artists[names[i]]!.length == 1 ? 'song' : 'songs'}'),
            onTap: () => _push(names[i], artists[names[i]]!),
          ),
        );
      case _MusicView.playlists:
        body = Playlists(library: lib, store: widget.music.store, padding: bottom, onOpen: _openPlaylist);
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.pad),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    for (final (v, name) in const [
                      (_MusicView.songs, 'Songs'),
                      (_MusicView.albums, 'Albums'),
                      (_MusicView.artists, 'Artists'),
                      (_MusicView.playlists, 'Playlists'),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: Tokens.gap),
                          child: ChoiceChip(
                            showCheckmark: false,
                            label: SizedBox(
                              width: double.infinity,
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(name)),
                            ),
                            selected: _view == v,
                            onSelected: (_) => setState(() => _view = v),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (lib.songs.isNotEmpty) ...[
                const SizedBox(width: Tokens.gap),
                IconButton.filled(
                  tooltip: tr('Shuffle all'),
                  icon: const Icon(Icons.shuffle_rounded),
                  onPressed: () {
                    widget.music.store.set(S.shuffle, true);
                    _play(lib.songs, math.Random().nextInt(lib.songs.length));
                  },
                ),
              ],
            ],
          ),
        ),
        Expanded(child: lib.songs.isEmpty && !lib.loading ? ListView(children: const [Note('No music found on this device.')]) : body),
      ],
    );
  }
}

/// The song playing in the background, above the nav bar: tap to open, play/pause, next.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.music, this.bottomGap = 0});
  final MusicController music;
  final double bottomGap;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: music,
    builder: (context, _) {
      final s = music.song;
      if (s == null) return const SizedBox.shrink();
      final e = music.engine, cs = Theme.of(context).colorScheme;
      return SafeArea(
        top: false,
        minimum: EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.gap + bottomGap),
        child: Glass(
          padding: const EdgeInsets.all(Tokens.gap),
          child: InkWell(
            onTap: () => openNowPlaying(context, music),
            child: Row(
              children: [
                Art(song: s, size: 44),
                const SizedBox(width: Tokens.pad),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Marquee(s.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        music.problem == null ? s.artist : "This song can't be played",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: music.problem == null ? cs.onSurfaceVariant : cs.error, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr(e.playing ? 'Pause' : 'Play'),
                  icon: Icon(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  onPressed: e.playOrPause,
                ),
                IconButton(tooltip: tr('Next'), icon: const Icon(Icons.skip_next_rounded), onPressed: music.next),
                IconButton(tooltip: tr('Stop music'), icon: const Icon(Icons.close_rounded), onPressed: music.stop),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Now playing: cover, real-time visualizer or lyrics, transport with shuffle and repeat, equalizer.
/// Leaving this screen keeps the music going.
class MusicPlayerScreen extends StatefulWidget {
  const MusicPlayerScreen({super.key, required this.music});
  final MusicController music;
  @override
  State<MusicPlayerScreen> createState() => _MusicPlayerScreenState();
}

class _MusicPlayerScreenState extends State<MusicPlayerScreen> {
  MusicController get m => widget.music;
  bool _lyrics = false, _watching = false;
  late final _life = AppLifecycleListener(onShow: () => _watch(true), onHide: () => _watch(false)); // nobody sees it with the screen off

  void _watch(bool on) {
    if (_watching == on) return;
    m.watch(_watching = on);
  }

  @override
  void initState() {
    super.initState();
    _life;
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _watch(true) : null);
  }

  @override
  void dispose() {
    _life.dispose();
    _watch(false);
    super.dispose();
  }

  void _queue() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: ListenableBuilder(
          listenable: m,
          builder: (ctx, _) {
            final next = m.upNext;
            return ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              header: const SectionHeader('Up next', icon: Icons.queue_music_rounded),
              itemCount: next.length,
              onReorderItem: m.moveUpNext,
              itemBuilder: (ctx, k) {
                final s = next[k];
                return ListTile(
                  key: ValueKey((s.uri, k)),
                  leading: Art(song: s, size: 40),
                  title: Marquee(s.title, hoverOnly: true),
                  subtitle: Text(s.artist, maxLines: 1),
                  selected: k == 0,
                  trailing: k == 0
                      ? const Icon(Icons.graphic_eq_rounded)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(tooltip: tr('Remove'), icon: const Icon(Icons.close_rounded), onPressed: () => m.removeUpNext(k)),
                            ReorderableDragStartListener(index: k, child: const Icon(Icons.drag_indicator_rounded)),
                          ],
                        ),
                  onTap: () {
                    Navigator.pop(ctx);
                    m.go(k);
                  },
                );
              },
            );
          },
        ),
      ),
    ),
  );

  Future<void> _loadLyricsFile() async {
    final files = await FilePicker.pickFiles(dialogTitle: tr('Choose a lyrics file (.lrc or .txt)'));
    if (files.isEmpty || !mounted) return;
    final f = files.first;
    final ext = f.extension?.toLowerCase();
    String? problem;
    if (ext != 'lrc' && ext != 'txt') {
      problem = 'Choose a .lrc or .txt file.';
    } else if (await f.xFile.length() > 200 * 1024) {
      problem = 'That file is too large for lyrics.';
    } else {
      final text = await f.xFile.readAsString();
      if (Lyrics.parse(text) == null) {
        problem = 'That file has no lyrics in it.';
      } else {
        m.setLyrics(text);
      }
    }
    if (problem != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([m, m.store]),
    builder: (context, _) {
      final song = m.song;
      if (song == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Note('Music stopped.')),
        );
      }
      final e = m.engine, store = m.store;
      final cs = Theme.of(context).colorScheme, st = ShowBoStyle.of(context);
      final style = store.get(S.visualizer);
      final repeat = store.get(S.repeat);
      final colors = visualizerColors(style, cs.primary, useAccent: store.get(S.visualizerAccent) || store.get(S.musicBackdrop) == MusicBackdrop.black);
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const Text('Now playing'),
          actions: [
            IconButton(
              tooltip: tr(_lyrics ? 'Hide lyrics' : 'Lyrics'),
              isSelected: _lyrics,
              color: _lyrics ? cs.primary : null,
              icon: const Icon(Icons.lyrics_rounded),
              onPressed: () => setState(() => _lyrics = !_lyrics),
            ),
            PopupMenuButton<VisualizerStyle>(
              tooltip: tr('Visualizer style'),
              icon: const Icon(Icons.blur_circular_rounded),
              initialValue: style,
              onSelected: m.setVisualizer,
              itemBuilder: (_) => [for (final e in visualizerNames.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
            ),
            IconButton(
              tooltip: tr('Equalizer'),
              icon: const Icon(Icons.equalizer_rounded),
              onPressed: () => EqualizerSheet.show(context, store, () => e.setSound(soundFrom(store))),
            ),
            ListenableBuilder(
              listenable: sleepTimer,
              builder: (context, _) => IconButton(
                tooltip: tr('Sleep timer'),
                isSelected: sleepTimer.on,
                color: sleepTimer.on ? cs.primary : null,
                icon: const Icon(Icons.bedtime_outlined),
                onPressed: () => showPanel<void>(context, (_) => SleepSheet(pause: m.pause, what: 'song')),
              ),
            ),
            IconButton(tooltip: tr('Up next'), icon: const Icon(Icons.queue_music_rounded), onPressed: _queue),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // The whole stage moves with the music: blurred cover behind, round cover in front.
            AnimatedOpacity(
              duration: st.fade,
              opacity: _lyrics ? 0.35 : 1,
              child: Visualizer(
                engine: e,
                data: m.spectrum,
                style: style,
                intensity: store.get(S.visualizerIntensity),
                colors: colors,
                background: MusicBackdropView(
                  song: song,
                  colors: colors,
                  mode: store.get(S.musicBackdrop),
                  style: style,
                  picture: store.get(S.musicBackdropPicture),
                  light: store.get(S.lightEffects),
                  plain: cs.surface,
                  theme: st.glow
                      ? BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Tokens.backdropColours(st.backdrop).$1, Tokens.backdropColours(st.backdrop).$2],
                          ),
                        )
                      : BoxDecoration(color: st.page),
                ),
                cover: (d) => CoverArt(song: song, size: d, shape: store.get(S.coverShape), spinning: e.playing && st.animate),
                dim: switch (store.get(S.musicBackdrop)) {
                  MusicBackdrop.cover || MusicBackdrop.blurred || MusicBackdrop.picture => .4,
                  MusicBackdrop.animated => .25,
                  _ => 0,
                },
                roundCover: const [CoverShape.circle, CoverShape.cd].contains(store.get(S.coverShape)),
                centerY: 0.36,
                showCover: !_lyrics,
                light: store.get(S.lightEffects),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: FractionallySizedBox(
                heightFactor: 0.45,
                widthFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, (st.glow ? Tokens.backdropColours(st.backdrop).$2 : st.page).withValues(alpha: 0.92)],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: _lyrics ? LyricsView(music: m, onLoadFile: _loadLyricsFile) : const SizedBox(),
                  ),
                  if (m.problem != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          "This song can't be played. ${m.problem}",
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.error),
                        ),
                      ),
                    )
                  else if (style != VisualizerStyle.off && !_lyrics && (m.analysing || m.spectrum == null))
                    Text(
                      m.analysing ? 'Reading the music for the visualizer…' : "The visualizer can't read this song's format.",
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, Tokens.pad, Tokens.pad * 2, 0),
                    child: Column(
                      children: [
                        Marquee(song.title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 2),
                        Text(
                          '${song.artist} · ${song.album}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: Tokens.pad),
                        PlayerTimeline(engine: e, store: store, onScrub: () {}, curved: store.get(S.progressStyle) == ProgressStyle.curved),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              tooltip: tr(store.get(S.shuffle) ? 'Shuffle on' : 'Shuffle off'),
                              isSelected: store.get(S.shuffle),
                              color: store.get(S.shuffle) ? cs.primary : cs.onSurfaceVariant,
                              icon: const Icon(Icons.shuffle_rounded),
                              onPressed: m.toggleShuffle,
                            ),
                            IconButton(tooltip: tr('Previous'), iconSize: 36, icon: const Icon(Icons.skip_previous_rounded), onPressed: m.previous),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: st.animate ? [BoxShadow(color: cs.primary.withValues(alpha: 0.5), blurRadius: 24)] : null,
                              ),
                              child: IconButton.filled(
                                tooltip: tr(e.playing ? 'Pause' : 'Play'),
                                iconSize: 44,
                                padding: const EdgeInsets.all(Tokens.pad * 1.2),
                                icon: Icon(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                onPressed: e.playOrPause,
                              ),
                            ),
                            IconButton(tooltip: tr('Next'), iconSize: 36, icon: const Icon(Icons.skip_next_rounded), onPressed: m.next),
                            IconButton(
                              tooltip: tr(switch (repeat) {
                                LoopMode.off => 'Repeat off',
                                LoopMode.all => 'Repeat all',
                                LoopMode.one => 'Repeat this song',
                              }),
                              color: repeat == LoopMode.off ? cs.onSurfaceVariant : cs.primary,
                              icon: Icon(repeat == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded),
                              onPressed: m.cycleRepeat,
                            ),
                          ],
                        ),
                        const SizedBox(height: Tokens.pad),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// The now-playing cover in the shape the user chose. The CD turns while the music plays.
class CoverArt extends StatelessWidget {
  const CoverArt({super.key, required this.song, required this.size, required this.shape, this.spinning = false});
  final SongItem song;
  final double size;
  final CoverShape shape;
  final bool spinning;
  @override
  Widget build(BuildContext context) => switch (shape) {
    CoverShape.circle => Art(song: song, size: size, circle: true),
    CoverShape.rounded => ClipRRect(
      borderRadius: BorderRadius.circular(size * .22),
      child: Art(song: song, size: size),
    ),
    CoverShape.cd => _Spinner(
      spinning: spinning,
      child: SizedBox.square(
        dimension: size,
        child: ClipPath(
          clipper: const _CdClipper(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Without a cover the song icon sits on the printed face, above the hub.
              Art(song: song, size: size, iconAlignment: const Alignment(0, -.55), iconScale: .26),
              const CustomPaint(painter: _CdPainter()),
            ],
          ),
        ),
      ),
    ),
  };
}

/// Turns its child once every few seconds while [spinning]; paused, it stays where it stopped.
class _Spinner extends StatefulWidget {
  const _Spinner({required this.child, required this.spinning});
  final Widget child;
  final bool spinning;
  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  @override
  void initState() {
    super.initState();
    if (widget.spinning) _c.repeat();
  }

  @override
  void didUpdateWidget(_Spinner old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_c.isAnimating) _c.repeat();
    if (!widget.spinning && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _c,
    child: RepaintBoundary(child: widget.child),
  );
}

/// A disc with the spindle hole cut out of the middle.
class _CdClipper extends CustomClipper<Path> {
  const _CdClipper();
  @override
  Path getClip(Size s) => Path.combine(
    PathOperation.difference,
    Path()..addOval(Offset.zero & s),
    Path()..addOval(Rect.fromCircle(center: s.center(Offset.zero), radius: s.width * .045)),
  );
  @override
  bool shouldReclip(_CdClipper old) => false;
}

/// The shine of a compact disc over its printed cover: a rainbow sweep, a clear hub ring and a bright rim.
class _CdPainter extends CustomPainter {
  const _CdPainter();
  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero), r = s.width / 2, rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const SweepGradient(
          colors: [Color(0x33FF4D6D), Color(0x33FFD93D), Color(0x336BFF7A), Color(0x334DD8FF), Color(0x339B6BFF), Color(0x33FF4D6D)],
        ).createShader(rect),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const SweepGradient(
          colors: [Color(0x00FFFFFF), Color(0x55FFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF), Color(0x55FFFFFF), Color(0x00FFFFFF)],
          stops: [0, .1, .2, .5, .6, .7],
        ).createShader(rect),
    );
    canvas.drawCircle(c, r * .3, Paint()..color = const Color(0x66E8E8F0));
    canvas.drawCircle(
      c,
      r * .3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * .02
        ..color = const Color(0x99FFFFFF),
    );
    canvas.drawCircle(
      c,
      r * .985,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * .03
        ..color = const Color(0x66FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_CdPainter old) => false;
}

/// What sits behind the visualizer: the cover photo (clean, at the screen's width, fading into a blurred copy), the cover
/// heavily blurred, slowly drifting colour, the visualizer's colours, the app's dark background, nothing, or a picture the user chose.
class MusicBackdropView extends StatelessWidget {
  const MusicBackdropView({
    super.key,
    required this.song,
    required this.colors,
    required this.mode,
    required this.picture,
    required this.light,
    required this.theme,
    required this.plain,
    this.style = VisualizerStyle.off,
  });
  final VisualizerStyle style; // picks the picture for "Style scene"
  final SongItem song;
  final List<Color> colors;
  final MusicBackdrop mode;
  final String picture;
  final bool light; // slower phones: no blur filter, a still background
  final Decoration theme;
  final Color plain;

  Widget get _colours => DecoratedBox(
    decoration: BoxDecoration(gradient: RadialGradient(colors: [colors[1], colors[2]], radius: 1.1)),
  );

  Widget _data(Widget Function(Uint8List data) build) =>
      FutureBuilder<Uint8List?>(future: Device.art(song.id, song.uri), builder: (_, s) => s.data == null ? _colours : build(s.data!));

  Widget _image(Uint8List data, {int? cacheWidth}) =>
      Image.memory(data, cacheWidth: cacheWidth, fit: BoxFit.cover, filterQuality: FilterQuality.high, gaplessPlayback: true);

  Widget _blurred(double sigma) => _data(
    (data) => light
        ? _image(data, cacheWidth: 64)
        : ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror),
            child: _image(data, cacheWidth: 160),
          ),
  );

  /// The cover shown whole at the screen's width (never zoomed to fill a tall screen, which made it look soft), its edges
  /// fading into a blurred copy that fills the rest.
  Widget get _photo => _data(
    (data) => LayoutBuilder(
      builder: (_, c) {
        final side = math.min(c.maxWidth, c.maxHeight);
        return Stack(
          fit: StackFit.expand,
          children: [
            _blurred(28),
            Align(
              alignment: const Alignment(0, -.3),
              child: SizedBox.square(
                dimension: side,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const RadialGradient(colors: [Colors.white, Colors.white, Colors.transparent], stops: [0, .7, 1]).createShader(r),
                  child: _image(data),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => ClipRect(
    child: switch (mode) {
      MusicBackdrop.glow =>
        style == VisualizerStyle.off
            ? DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(center: const Alignment(0, -.28), radius: .8, colors: [colors[2], const Color(0xFF08090F)]),
                ),
              )
            : LayoutBuilder(
                builder: (_, c) => Image.asset(visualizerScene(style, wide: c.maxWidth > c.maxHeight)!, fit: BoxFit.cover, gaplessPlayback: true),
              ),
      MusicBackdrop.black => const ColoredBox(color: Colors.black),
      MusicBackdrop.cover => _photo,
      MusicBackdrop.blurred => _blurred(28),
      MusicBackdrop.animated => _Drift(colors: colors, still: light),
      MusicBackdrop.colours => _colours,
      MusicBackdrop.theme => DecoratedBox(decoration: theme),
      MusicBackdrop.none => ColoredBox(color: plain),
      MusicBackdrop.picture =>
        picture.isEmpty || !File(picture).existsSync()
            ? _photo
            : Image.file(File(picture), cacheWidth: 1080, fit: BoxFit.cover, errorBuilder: (_, _, _) => _photo),
    },
  );
}

/// Soft coloured lights and a few slow bubbles drifting on loops a minute long.
class _Drift extends StatefulWidget {
  const _Drift({required this.colors, required this.still});
  final List<Color> colors;
  final bool still;
  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 60));
  @override
  void initState() {
    super.initState();
    if (!widget.still) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _DriftPainter(widget.colors, _c), size: Size.infinite),
  );
}

class _DriftPainter extends CustomPainter {
  _DriftPainter(this.colors, this.t) : super(repaint: t);
  final List<Color> colors;
  final Animation<double> t;
  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = colors[2]);
    final short = math.min(s.width, s.height), tau = 2 * math.pi, v = t.value;
    final lights = [colors[0], colors[1], colors[3]];
    for (var i = 0; i < 6; i++) {
      final x = .5 + .38 * math.sin(tau * (v * (1 + i % 2) + i / 6));
      final y = .5 + .38 * math.cos(tau * (v * (1 + (i + 1) % 2) + i / 5));
      final r = short * (.4 + .1 * (i % 3));
      final c = Offset(x * s.width, y * s.height);
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = RadialGradient(
            colors: [lights[i % 3].withValues(alpha: .8), lights[i % 3].withValues(alpha: .35), lights[i % 3].withValues(alpha: 0)],
            stops: const [0, .45, 1],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
    final bubble = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var i = 0; i < 12; i++) {
      final f = (v * (1 + i % 3) + i / 12) % 1;
      final x = (.08 + (i * 0.37) % .84 + .03 * math.sin(tau * (f * 2 + i))) * s.width;
      final y = (1.05 - f * 1.1) * s.height;
      bubble.color = Colors.white.withValues(alpha: .4 * math.sin(math.pi * f));
      canvas.drawCircle(Offset(x, y), short * (.012 + .01 * (i % 4)), bubble);
    }
  }

  @override
  bool shouldRepaint(_DriftPainter old) => old.colors[0] != colors[0];
}

/// Synced lyrics follow the song line by line (tap a line to jump there); plain lyrics scroll.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.music, required this.onLoadFile});
  final MusicController music;
  final VoidCallback onLoadFile;
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  final _keys = <GlobalKey>[];
  int _current = -2;

  void _follow(int i) {
    if (i == _current || i < 0 || i >= _keys.length) return;
    _current = i;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[i].currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.4, duration: ShowBoStyle.of(context).slow, curve: Curves.easeOutCubic);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.music, l = m.lyrics, t = Theme.of(context), cs = t.colorScheme;
    final hasSaved = m.store.lyrics.containsKey(m.song?.uri);
    final actions = Wrap(
      alignment: WrapAlignment.center,
      spacing: Tokens.gap,
      children: [
        TextButton.icon(
          onPressed: widget.onLoadFile,
          icon: const Icon(Icons.file_open_outlined),
          label: Text(l == null ? 'Load a lyrics file' : 'Load another file'),
        ),
        if (hasSaved)
          TextButton.icon(onPressed: () => m.setLyrics(null), icon: const Icon(Icons.delete_outline_rounded), label: const Text('Remove loaded lyrics')),
      ],
    );
    if (l == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Tokens.pad * 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lyrics_outlined, size: 48, color: cs.onSurfaceVariant),
              const SizedBox(height: Tokens.pad),
              const Text("This song has no lyrics inside it.\nLoad a .lrc file for lyrics that follow the song, or a .txt file.", textAlign: TextAlign.center),
              const SizedBox(height: Tokens.pad),
              actions,
            ],
          ),
        ),
      );
    }
    if (_keys.length != l.lines.length) {
      _keys
        ..clear()
        ..addAll([for (final _ in l.lines) GlobalKey()]);
      _current = -2;
    }
    final base = t.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w600, height: 1.35);
    return ValueListenableBuilder<Duration>(
      valueListenable: m.engine.position,
      builder: (context, pos, _) {
        final now = l.synced ? l.indexAt(pos) : -1;
        if (l.synced) _follow(now);
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2, vertical: Tokens.pad * 3),
          children: [
            for (final (i, line) in l.lines.indexed)
              Padding(
                key: _keys[i],
                padding: const EdgeInsets.symmetric(vertical: Tokens.gap),
                child: GestureDetector(
                  onTap: line.time == null ? null : () => m.seek(line.time!),
                  child: AnimatedDefaultTextStyle(
                    duration: ShowBoStyle.of(context).fade,
                    style: !l.synced
                        ? base.copyWith(color: cs.onSurface, fontSize: 18, fontWeight: FontWeight.w500)
                        : i == now
                        ? base.copyWith(color: cs.primary, fontSize: 26)
                        : base.copyWith(color: cs.onSurface.withValues(alpha: i < now ? 0.35 : 0.6)),
                    textAlign: TextAlign.center,
                    child: Text(line.text.isEmpty ? '♪' : line.text, textAlign: TextAlign.center),
                  ),
                ),
              ),
            const SizedBox(height: Tokens.pad * 2),
            actions,
          ],
        );
      },
    );
  }
}

enum _SongSort { title, artist, album, length }

/// Large screens: songs as a table. Click a column heading to sort by it; click again to reverse.
class SongTable extends StatefulWidget {
  const SongTable({super.key, required this.songs, required this.music, required this.onPlay});
  final List<SongItem> songs;
  final MusicController music;
  final void Function(List<SongItem> list, int index) onPlay;
  @override
  State<SongTable> createState() => _SongTableState();
}

class _SongTableState extends State<SongTable> {
  _SongSort? _by;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme;
    String key(SongItem s) => switch (_by) {
      _SongSort.artist => s.artist,
      _SongSort.album => s.album,
      _ => s.title,
    }.toLowerCase();
    final list = [...widget.songs];
    if (_by == _SongSort.length) {
      list.sort((a, b) => a.duration.compareTo(b.duration));
    } else if (_by != null) {
      list.sort((a, b) => key(a).compareTo(key(b)));
    }
    final rows = _down ? list.reversed.toList() : list;
    final quiet = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);

    Widget heading(String label, _SongSort by, {int flex = 0, TextAlign align = TextAlign.start}) {
      final on = _by == by;
      final cell = InkWell(
        onTap: () => setState(() => on ? _down = !_down : (_by = by, _down = false)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Tokens.gap),
          child: Row(
            mainAxisAlignment: align == TextAlign.end ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Text(
                label,
                style: quiet?.copyWith(fontWeight: on ? FontWeight.w600 : null, color: on ? cs.primary : null),
              ),
              if (on) Icon(_down ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, size: 14, color: cs.primary),
            ],
          ),
        ),
      );
      return flex == 0 ? SizedBox(width: 72, child: cell) : Expanded(flex: flex, child: cell);
    }

    return ListenableBuilder(
      listenable: widget.music,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2),
            child: Row(
              children: [
                const SizedBox(width: 40),
                heading('Title', _SongSort.title, flex: 4),
                heading('Artist', _SongSort.artist, flex: 3),
                heading('Album', _SongSort.album, flex: 3),
                heading('Length', _SongSort.length, align: TextAlign.end),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Divider(height: 1, indent: Tokens.pad * 2, endIndent: Tokens.pad * 2, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(Tokens.pad, Tokens.gap, Tokens.pad, Tokens.pad * 2),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final s = rows[i];
                final on = widget.music.song?.uri == s.uri;
                final style = TextStyle(color: on ? cs.primary : cs.onSurface, fontWeight: on ? FontWeight.w600 : null);
                return Material(
                  color: on ? cs.primary.withValues(alpha: 0.10) : Colors.transparent,
                  borderRadius: BorderRadius.circular(Tokens.radiusSm),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Tokens.radiusSm),
                    onTap: () => widget.onPlay(rows, i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap * 0.75),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 40,
                            child: on ? Icon(Icons.graphic_eq_rounded, color: cs.primary, size: 20) : Text('${i + 1}', style: quiet),
                          ),
                          Expanded(
                            flex: 4,
                            child: Row(
                              children: [
                                Art(song: s, size: 36),
                                const SizedBox(width: Tokens.pad),
                                Expanded(child: Marquee(s.title, hoverOnly: true, style: style)),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 3,
                            child: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                          ),
                          Expanded(
                            flex: 3,
                            child: Text(s.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                          ),
                          SizedBox(
                            width: 72,
                            child: Text(formatTime(s.duration), textAlign: TextAlign.end, style: quiet),
                          ),
                          SizedBox(
                            width: 48,
                            child: SongMenu(song: s, music: widget.music),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
