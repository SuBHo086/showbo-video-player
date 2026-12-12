import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../library/library.dart';
import '../music/lyrics.dart';
import '../music/music_controller.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'equalizer_sheet.dart';
import 'format.dart';
import 'player_screen.dart' show PlayerTimeline;
import 'tokens.dart';
import 'visualizer.dart';
import 'widgets.dart';

/// Cover art, or a branded placeholder when the file has none.
class Art extends StatelessWidget {
  const Art({super.key, required this.song, required this.size, this.circle = false});
  final SongItem song;
  final double size;
  final bool circle;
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
                  child: Icon(Icons.music_note_rounded, color: cs.onSurface, size: size * 0.42),
                ),
        ),
      ),
    );
  }
}

void openNowPlaying(BuildContext context, MusicController music) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MusicPlayerScreen(music: music)));

enum _MusicView { songs, albums, artists }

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
            builder: (_) => Scaffold(
              appBar: AppBar(title: Text(title)),
              body: _songList(list),
              bottomNavigationBar: MiniPlayer(music: widget.music),
            ),
          ),
        );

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
              title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${s.artist} · ${formatTime(s.duration)}', maxLines: 1, overflow: TextOverflow.ellipsis),
              selected: widget.music.song?.uri == s.uri,
              onTap: () => _play(list, i),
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
            child: FilledButton.icon(onPressed: lib.requestAccess, icon: const Icon(Icons.library_music_rounded), label: const Text('Allow access to music')),
          ),
        ],
      );
    }
    const bottom = EdgeInsets.only(bottom: Tokens.navHeight * 2 + Tokens.pad * 3); // room for the mini player and the nav
    final q = widget.query;
    if (q.isNotEmpty) {
      return _songList(lib.songs.where((s) => '${s.title} ${s.artist} ${s.album}'.toLowerCase().contains(q)).toList(), padding: bottom);
    }
    final cs = Theme.of(context).colorScheme;
    Widget body;
    switch (_view) {
      case _MusicView.songs:
        body = _songList(lib.songs, padding: bottom);
      case _MusicView.albums:
        final albums = <int, List<SongItem>>{};
        for (final s in lib.songs) {
          (albums[s.albumId] ??= []).add(s);
        }
        final keys = albums.keys.toList()..sort((a, b) => albums[a]!.first.album.toLowerCase().compareTo(albums[b]!.first.album.toLowerCase()));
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
        final artists = <String, List<SongItem>>{};
        for (final s in lib.songs) {
          (artists[s.artist] ??= []).add(s);
        }
        final names = artists.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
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
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.pad),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<_MusicView>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: _MusicView.songs, label: Text('Songs')),
                    ButtonSegment(value: _MusicView.albums, label: Text('Albums')),
                    ButtonSegment(value: _MusicView.artists, label: Text('Artists')),
                  ],
                  selected: {_view},
                  onSelectionChanged: (s) => setState(() => _view = s.first),
                ),
              ),
              if (lib.songs.isNotEmpty) ...[
                const SizedBox(width: Tokens.gap),
                IconButton.filled(
                  tooltip: 'Shuffle all',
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
                      Text(
                        s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        s.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: e.playing ? 'Pause' : 'Play',
                  icon: Icon(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  onPressed: e.playOrPause,
                ),
                IconButton(tooltip: 'Next', icon: const Icon(Icons.skip_next_rounded), onPressed: music.next),
                IconButton(tooltip: 'Stop music', icon: const Icon(Icons.close_rounded), onPressed: music.stop),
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
  bool _lyrics = false;

  void _queue() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final next = m.upNext;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              const SectionHeader('Up next', icon: Icons.queue_music_rounded),
              for (final (k, s) in next.indexed)
                ListTile(
                  leading: Art(song: s, size: 40),
                  title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(s.artist, maxLines: 1),
                  selected: k == 0,
                  onTap: () {
                    Navigator.pop(ctx);
                    m.go(k);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _loadLyricsFile() async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Choose a lyrics file (.lrc or .txt)');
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
      final colors = visualizerColors(style, cs.primary, useAccent: store.get(S.visualizerAccent));
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const Text('Now playing'),
          actions: [
            IconButton(
              tooltip: _lyrics ? 'Hide lyrics' : 'Lyrics',
              isSelected: _lyrics,
              color: _lyrics ? cs.primary : null,
              icon: const Icon(Icons.lyrics_rounded),
              onPressed: () => setState(() => _lyrics = !_lyrics),
            ),
            PopupMenuButton<VisualizerStyle>(
              tooltip: 'Visualizer style',
              icon: const Icon(Icons.blur_circular_rounded),
              initialValue: style,
              onSelected: (v) => store.set(S.visualizer, v),
              itemBuilder: (_) => [for (final e in visualizerNames.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
            ),
            IconButton(
              tooltip: 'Equalizer',
              icon: const Icon(Icons.equalizer_rounded),
              onPressed: () => EqualizerSheet.show(context, store, () => e.setSound(soundFrom(store))),
            ),
            IconButton(tooltip: 'Up next', icon: const Icon(Icons.queue_music_rounded), onPressed: _queue),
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
                background: _Backdrop(song: song, colors: colors),
                cover: (d) => Art(song: song, size: d, circle: true),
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
                      colors: [Colors.transparent, Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.92)],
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
                  if (style != VisualizerStyle.off && !_lyrics && (m.analysing || m.spectrum == null))
                    Text(
                      m.analysing ? 'Reading the music for the visualizer…' : "The visualizer can't read this song's format.",
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, Tokens.pad, Tokens.pad * 2, 0),
                    child: Column(
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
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
                              tooltip: store.get(S.shuffle) ? 'Shuffle on' : 'Shuffle off',
                              isSelected: store.get(S.shuffle),
                              color: store.get(S.shuffle) ? cs.primary : cs.onSurfaceVariant,
                              icon: const Icon(Icons.shuffle_rounded),
                              onPressed: m.toggleShuffle,
                            ),
                            IconButton(tooltip: 'Previous', iconSize: 36, icon: const Icon(Icons.skip_previous_rounded), onPressed: m.previous),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: st.animate ? [BoxShadow(color: cs.primary.withValues(alpha: 0.5), blurRadius: 24)] : null,
                              ),
                              child: IconButton.filled(
                                tooltip: e.playing ? 'Pause' : 'Play',
                                iconSize: 44,
                                padding: const EdgeInsets.all(Tokens.pad * 1.2),
                                icon: Icon(e.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                onPressed: e.playOrPause,
                              ),
                            ),
                            IconButton(tooltip: 'Next', iconSize: 36, icon: const Icon(Icons.skip_next_rounded), onPressed: m.next),
                            IconButton(
                              tooltip: switch (repeat) {
                                LoopMode.off => 'Repeat off',
                                LoopMode.all => 'Repeat all',
                                LoopMode.one => 'Repeat this song',
                              },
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

/// The song's cover, drawn tiny and stretched: a soft, cheap blur behind the visualizer.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.song, required this.colors});
  final SongItem song;
  final List<Color> colors;
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: Device.art(song.id, song.uri),
    builder: (_, s) => s.data != null
        ? Image.memory(s.data!, cacheWidth: 32, fit: BoxFit.cover, filterQuality: FilterQuality.high, gaplessPlayback: true)
        : DecoratedBox(
            decoration: BoxDecoration(gradient: RadialGradient(colors: [colors[1], colors[2]], radius: 1.1)),
          ),
  );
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
                                Expanded(
                                  child: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                                ),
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
