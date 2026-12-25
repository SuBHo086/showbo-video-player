import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../engine/playback_engine.dart';
import '../library/auto_groups.dart';
import '../library/library.dart';
import '../library/search.dart';
import '../music/music_controller.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'file_details.dart';
import 'format.dart';
import 'locked_videos.dart';
import 'music_screen.dart';
import 'settings_screen.dart' show SettingsList, DesktopLayoutOptions;
import 'player_screen.dart';
import 'settings_screen.dart';
import 'search_screen.dart';
import 'sort_filter.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

/// Home, as in the approved mobile reference: Folders · All Videos · Groups · Settings in a floating pill bar.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.engine, required this.store, required this.library, required this.music});
  final PlaybackEngine engine;
  final MusicController music;
  final AppStore store;
  final Library library;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _tab = 5; // 0 folders, 1 videos, 2 music, 3 groups, 4 settings, 5 home (large screens)
  int _beforeSettings = 5; // where Settings' Back button returns to
  void _select(int tab) {
    if (tab == 4 && _tab != 4) _beforeSettings = _tab;
    _tab = tab;
  }

  Widget get _settingsBack => IconButton(tooltip: tr('Back'), icon: const Icon(Icons.arrow_back_rounded), onPressed: () => _go(_beforeSettings));
  String _query = '';
  (String, List<VideoItem> Function(), VideoGroup?)? _open; // large screens: a folder or group shown beside the sidebar
  final _search = TextEditingController();
  late final _life = AppLifecycleListener(
    onResume: () {
      if (lib.access == true) lib.scan(); // pick up videos recorded or downloaded meanwhile
    },
    onHide: () => store.flush(), // a phone may end the app from here on without a word
    onExitRequested: () async {
      await store.flush();
      return AppExitResponse.exit;
    },
  );

  AppStore get store => widget.store;
  Library get lib => widget.library;

  @override
  void initState() {
    super.initState();
    _life;
    lib.onPlay = play;
    lib.init();
    store.saveFailed.addListener(_onSaveFailed);
    widget.music.addListener(_onMusic);
    Device.onOpened(_playOpened);
    Device.takeOpened().then((f) {
      if (f != null) WidgetsBinding.instance.addPostFrameCallback((_) => _playOpened(f));
    });
  }

  /// Whether Back closes the app or hides it depends on music playing.
  late bool _music = widget.music.active;
  void _onMusic() {
    if (_music != widget.music.active) setState(() => _music = widget.music.active);
  }

  void _onSaveFailed() {
    if (!mounted || !store.saveFailed.value) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text("Couldn't save your latest changes. Check that the device has free space. ShowBo will keep trying.")));
  }

  /// A file opened from a file manager or Explorer: play it straight away, on top of whatever was showing.
  void _playOpened(OpenedFile f) {
    if (!mounted) return;
    if (f.subtitle) {
      final player = Device.onSubtitle;
      if (player != null) return player(f);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Open the video first, then drop its subtitles on it')));
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    f.audio ? _playSong(f.uri, f.name) : _playVideo(f.uri, f.name);
  }

  void _playVideo(String uri, String name) =>
      play(context, [VideoItem(id: -1, uri: uri, name: name, folder: '', duration: Duration.zero, size: 0, width: 0, height: 0)], 0);

  void _playSong(String uri, String name) {
    final title = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
    widget.music.play([
      SongItem(id: -1, uri: uri, title: title, artist: 'Unknown artist', album: 'Unknown album', albumId: 0, duration: Duration.zero, size: 0),
    ], 0);
    openNowPlaying(context, widget.music);
  }

  Future<void> _openSong() async {
    final f = await FilePicker.pickFile(
      type: FileType.audio,
      androidOptions: const FilePickerAndroidOptions(safOptions: AndroidSAFOptions(copyToCache: false)),
    );
    if (f != null && mounted) _playSong(f.uri.toString(), f.name);
  }

  @override
  void dispose() {
    _life.dispose();
    store.saveFailed.removeListener(_onSaveFailed);
    widget.music.removeListener(_onMusic);
    _search.dispose();
    super.dispose();
  }

  Future<void> _openFile() async {
    // Read in place (content:// address); copying a whole video into the cache costs space and time.
    final f = await FilePicker.pickFile(
      type: FileType.video,
      androidOptions: const FilePickerAndroidOptions(safOptions: AndroidSAFOptions(copyToCache: false)),
    );
    if (f != null && mounted) _playVideo(f.uri.toString(), f.name);
  }

  void play(BuildContext context, List<VideoItem> items, int index) {
    widget.music.stop(closeEngine: false); // the video takes over the player
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(engine: widget.engine, store: store, library: lib, items: items, index: index),
      ),
    );
  }

  Future<void> _autoGroups() async {
    final found = suggestGroups(lib.videos);
    // Skip what an existing group of the same name already holds.
    String norm(String n) => n.toLowerCase();
    final existing = {for (final g in store.groups) norm(g.name): g};
    found.removeWhere((name, items) => existing[norm(name)]?.uris.toSet().containsAll(items.map((v) => v.uri)) ?? false);
    final picked = found.keys.toSet();
    final ok = await showPanel<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
            child: ListView(
              shrinkWrap: true,
              children: [
                const SectionHeader('Auto groups', icon: Icons.auto_awesome_rounded),
                Note(
                  found.isEmpty
                      ? 'No series or film sets found. ShowBo groups videos whose titles share a name, '
                            'like "One Piece 1001" and "One Piece 1002", or the "Hunger Games" films.'
                      : 'Found from your video titles, on this phone. Pick the groups to make.',
                ),
                for (final e in found.entries)
                  CheckboxListTile(
                    value: picked.contains(e.key),
                    onChanged: (v) => setSheet(() => v! ? picked.add(e.key) : picked.remove(e.key)),
                    title: Text(e.key),
                    subtitle: Text('${e.value.length} videos · ${e.value.take(3).map((v) => v.name).join(', ')}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                if (found.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(Tokens.pad * 1.5),
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Make groups'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true) return;
    for (final name in picked) {
      final g = existing[norm(name)] ?? store.createGroup(name);
      store.addToGroup(g, found[name]!.map((v) => v.uri));
    }
    if (mounted && picked.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Made ${picked.length} ${picked.length == 1 ? 'group' : 'groups'}.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isWide(context)) {
      // The header and sidebar follow the library (search appears once it's read) and the layout options.
      return SeenBuilder(listenable: Listenable.merge([store, lib]), builder: _wide);
    }
    if (_tab == 5) _tab = 0; // Home is a large-screen page
    final t = Theme.of(context);
    return PopScope(
      // With music playing, Back on the home screen hides the app instead of closing it, so the music goes on.
      // In Settings, Back returns to the page you came from.
      canPop: !widget.music.active && _tab != 4,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _tab == 4 ? _go(_beforeSettings) : Device.moveToBack();
      },
      child: PageScaffold(
        extendBody: true,
        appBar: AppBar(
          leading: _tab == 4 ? _settingsBack : null,
          titleSpacing: _tab == 4 ? 0 : Tokens.pad * 1.5,
          title: _tab == 4
              ? const Text('Settings')
              : Row(
                  children: [
                    Image.asset('assets/logo.png', width: 34, height: 34, excludeFromSemantics: true),
                    const SizedBox(width: Tokens.pad),
                    Text('ShowBo', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                  ],
                ),
          actions: [
            if (_tab != 4) IconButton(tooltip: tr('Search everything'), icon: const Icon(Icons.search_rounded), onPressed: _openSearch),
            if (_tab == 3 && lib.access == true) IconButton(tooltip: tr('Auto groups'), icon: const Icon(Icons.auto_awesome_rounded), onPressed: _autoGroups),
            if (_tab < 2 || _tab == 3) IconButton(tooltip: tr('Open a file'), icon: const Icon(Icons.folder_open_rounded), onPressed: _openFile),
            if (_tab == 2) IconButton(tooltip: tr('Open a song file'), icon: const Icon(Icons.folder_open_rounded), onPressed: _openSong),
            const SizedBox(width: Tokens.gap),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiniPlayer(music: widget.music),
            _PillNav(
              index: _tab,
              onTap: (i) => setState(() {
                _select(i);
                _query = '';
              }),
            ),
          ],
        ),
        floatingActionButton: _tab == 3
            ? Padding(
                padding: const EdgeInsets.only(bottom: Tokens.navHeight),
                child: FloatingActionButton.extended(
                  onPressed: () async {
                    final n = await askName(context, 'New group');
                    if (n != null) store.createGroup(n);
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New group'),
                ),
              )
            : null,
        body: SeenBuilder(
          listenable: Listenable.merge([store, lib, if (_tab == 2) widget.music]),
          builder: (context) {
            if (_tab == 4) return SettingsList(store: store, engine: widget.engine, library: lib, bottomPadding: Tokens.navHeight + Tokens.pad * 3);
            if (_tab == 2) {
              return RefreshIndicator(
                onRefresh: lib.scan,
                child: MusicTab(library: lib, music: widget.music, query: _query),
              );
            }
            return switch (lib.access) {
              null => const Center(child: CircularProgressIndicator()),
              false => _AccessPrompt(onAllow: lib.requestAccess, onOpenFile: _openFile),
              true => RefreshIndicator(
                onRefresh: lib.scan,
                child: lib.error != null
                    ? ListView(children: [Note("Couldn't read the video list: ${lib.error}")])
                    : lib.loading && lib.videos.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : _query.isNotEmpty
                    ? VideoList(
                        items: lib.videos.where((v) => v.name.toLowerCase().contains(_query)).toList(),
                        store: store,
                        library: lib,
                        onPlay: play,
                        empty: 'No videos match "$_query".',
                      )
                    : [_folders, _all, () => const SizedBox(), _groups][_tab](),
              ),
            };
          },
        ),
      ),
    );
  }

  static const _bottomSpace = EdgeInsets.only(bottom: Tokens.navHeight * 2 + Tokens.pad * 3); // nav + mini player

  Widget _all() => VideoList(items: lib.videos, store: store, library: lib, onPlay: play, empty: 'No videos found on this device.', sortable: true);

  Widget _folders() {
    final names = _folderNames;
    final cont = [for (final u in store.continueWatching) ?lib.byUri(u)];
    if (names.isEmpty) return ListView(children: const [Note('No videos found on this device.')]);
    final head = [
      if (cont.isNotEmpty) ...[
        const SectionHeader('Continue watching', icon: Icons.history_rounded),
        LayoutBuilder(
          builder: (context, c) {
            final w = (c.maxWidth - Tokens.pad * 4).clamp(0.0, Tokens.heroMax);
            return SizedBox(
              height: w * 9 / 16,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5),
                itemCount: cont.length,
                separatorBuilder: (_, _) => const SizedBox(width: Tokens.pad),
                itemBuilder: (_, i) => _HeroCard(item: cont[i], store: store, width: w, onTap: () => play(context, cont, i)),
              ),
            );
          },
        ),
      ],
      const SectionHeader('Folders', icon: Icons.folder_outlined),
    ];
    return ListView.builder(
      padding: _bottomSpace,
      itemCount: head.length + names.length,
      itemBuilder: (_, i) => i < head.length
          ? head[i]
          : Padding(padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.pad), child: _folderCard(names[i - head.length])),
    );
  }

  Widget _groups() {
    if (store.groups.isEmpty) {
      return ListView(
        children: const [
          Note(
            'Make groups like "Movies to finish" or "Kids". Add videos from the ⋮ menu on any video, '
            'or tap ✨ Auto groups to sort series and film sets for you. Each video continues where you stopped.',
          ),
        ],
      );
    }
    return ListView.builder(
      padding: _bottomSpace,
      itemCount: store.groups.length,
      itemBuilder: (_, i) =>
          Padding(padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, Tokens.gap, Tokens.pad * 1.5, Tokens.gap), child: _groupCard(store.groups[i])),
    );
  }

  // ---------------------------------------------------------------- large screens

  static const _sections = {
    'home': (5, Icons.home_rounded, 'Home'),
    'folders': (0, Icons.folder_rounded, 'Folders'),
    'videos': (1, Icons.video_library_rounded, 'Videos'),
    'music': (2, Icons.library_music_rounded, 'Music'),
    'groups': (3, Icons.bookmarks_rounded, 'Groups'),
  };

  /// One search over videos, music, folders and groups.
  void _openSearch() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SearchScreen(
        library: lib,
        store: store,
        onPlayVideo: (items, i) => play(context, items, i),
        onPlaySong: (songs, i) {
          widget.music.play(songs, i);
          openNowPlaying(context, widget.music);
        },
        onOpenFolder: (n) => _push(n, () => lib.byFolder[n] ?? const []),
        onOpenGroup: (g) => _push(g.name, () => [for (final u in g.uris) ?lib.byUri(u)], group: g),
      ),
    ),
  );

  void _go(int tab) => setState(() {
    _select(tab);
    _open = null;
    _query = '';
    _search.clear();
  });

  void _customize() => showPanel<void>(context, (_) => ListView(children: [DesktopLayoutOptions(store: store)]));

  Widget _wide(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme;
    final shown = [for (final k in store.get(S.deskSections).split(',')) ?_sections[k]];
    if (_tab != 4 && !shown.any((s) => s.$1 == _tab)) _tab = shown.isEmpty ? 4 : shown.first.$1;
    final title = _open?.$1 ?? (_tab == 4 ? 'Settings' : _sections.values.firstWhere((s) => s.$1 == _tab).$3);
    final searchable = _tab != 4 && (_tab == 2 ? lib.musicAccess == true : lib.access == true);

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, Tokens.pad * 1.5, Tokens.pad * 2, Tokens.pad),
      child: Row(
        children: [
          if (_open != null) ...[
            IconButton(tooltip: tr('Back'), icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(() => _open = null)),
            const SizedBox(width: Tokens.gap),
          ] else if (_tab == 4 && shown.isNotEmpty) ...[
            _settingsBack,
            const SizedBox(width: Tokens.gap),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (searchable && _open == null)
            SizedBox(
              width: 320,
              child: TextField(
                controller: _search,
                onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tr(_tab == 2 ? 'Search music' : 'Search videos'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(tooltip: tr('Clear search'), icon: const Icon(Icons.close_rounded), onPressed: () => _go(_tab)),
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(Tokens.radiusSm), borderSide: BorderSide.none),
                ),
              ),
            ),
          if (_tab != 4) IconButton(tooltip: tr('Search everything'), icon: const Icon(Icons.manage_search_rounded), onPressed: _openSearch),
          if (_tab == 3 && _open == null) ...[
            const SizedBox(width: Tokens.pad),
            if (lib.access == true) OutlinedButton.icon(onPressed: _autoGroups, icon: const Icon(Icons.auto_awesome_rounded), label: const Text('Auto groups')),
            const SizedBox(width: Tokens.gap),
            FilledButton.tonalIcon(
              onPressed: () async {
                final n = await askName(context, 'New group');
                if (n != null) store.createGroup(n);
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('New group'),
            ),
          ],
          if (_tab != 4) ...[
            const SizedBox(width: Tokens.pad),
            OutlinedButton.icon(onPressed: _tab == 2 ? _openSong : _openFile, icon: const Icon(Icons.folder_open_rounded), label: const Text('Open a file')),
          ],
        ],
      ),
    );

    final body = SeenBuilder(
      listenable: Listenable.merge([store, lib, if (_tab == 2) widget.music]),
      builder: (context) {
        if (_tab == 4) return SettingsList(store: store, engine: widget.engine, library: lib, bottomPadding: Tokens.pad * 2);
        if (_tab == 2) return MusicTab(library: lib, music: widget.music, query: _query);
        return switch (lib.access) {
          null => const Center(child: CircularProgressIndicator()),
          false => _AccessPrompt(onAllow: lib.requestAccess, onOpenFile: _openFile),
          true =>
            lib.error != null
                ? ListView(children: [Note("Couldn't read the video list: ${lib.error}")])
                : lib.loading && lib.videos.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _open != null
                ? _openList()
                : _query.isNotEmpty
                ? VideoList(
                    items: lib.videos.where((v) => v.name.toLowerCase().contains(_query)).toList(),
                    store: store,
                    library: lib,
                    onPlay: play,
                    empty: 'No videos match "$_query".',
                  )
                : switch (_tab) {
                    5 => _home(),
                    0 => _foldersGrid(),
                    3 => _groupsGrid(),
                    _ => _all(),
                  },
        };
      },
    );

    final side = _Sidebar(sections: shown, selected: _tab, compact: store.get(S.deskCompact), onSelect: _go, onCustomize: _customize);
    final content = Column(
      children: [
        header,
        Expanded(child: body),
        MiniPlayer(music: widget.music),
      ],
    );
    final divider = VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.4));
    final backHere = _open != null || (_tab == 4 && shown.isNotEmpty);
    return PopScope(
      // Tablets: the back key leaves an open folder or Settings, like the Back button.
      canPop: !backHere && !widget.music.active,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_open != null) return setState(() => _open = null);
        backHere ? _go(_beforeSettings) : Device.moveToBack();
      },
      child: PageScaffold(
        body: SafeArea(
          child: Row(
            children: store.get(S.deskSidebarRight) ? [Expanded(child: content), divider, side] : [side, divider, Expanded(child: content)],
          ),
        ),
      ),
    );
  }

  Widget _openList() {
    final (_, items, group) = _open!;
    final list = items();
    return VideoList(
      items: list,
      store: store,
      library: lib,
      group: group,
      onPlay: play,
      sortable: true,
      empty: group == null ? 'This folder is empty.' : 'No videos yet. Add some from the ⋮ menu on any video.',
      note: group != null && group.uris.length > list.length ? '${group.uris.length - list.length} saved videos are no longer on this device.' : null,
    );
  }

  static const _gridPad = EdgeInsets.fromLTRB(Tokens.pad * 2, 0, Tokens.pad * 2, Tokens.pad * 2);
  static const _cardGrid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 460,
    mainAxisExtent: 96,
    crossAxisSpacing: Tokens.pad,
    mainAxisSpacing: Tokens.pad,
  );

  List<String> get _folderNames => lib.byFolder.keys.toList(); // already by name

  Widget _folderCard(String n) =>
      _FolderCard(name: n, items: lib.byFolder[n]!, store: store, onTap: () => _push(n, () => lib.byFolder[n] ?? const []), menu: _folderMenu(n));

  Widget _folderMenu(String n) => PopupMenuButton<String>(
    tooltip: tr('Folder options'),
    onSelected: (_) {
      store.setFolderHidden(n, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Hidden. Settings → Hidden folders brings it back.'),
          action: SnackBarAction(label: 'Undo', onPressed: () => store.setFolderHidden(n, false)),
        ),
      );
    },
    itemBuilder: (_) => const [PopupMenuItem(value: 'hide', child: Text('Hide this folder'))],
  );

  Widget _groupCard(VideoGroup g) => _FolderCard(
    name: g.name,
    icon: Icons.bookmarks_rounded,
    items: [for (final u in g.uris) ?lib.byUri(u)],
    store: store,
    onTap: () => _push(g.name, () => [for (final u in g.uris) ?lib.byUri(u)], group: g),
    menu: _groupMenu(g),
  );

  Widget _groupMenu(VideoGroup g) => PopupMenuButton<String>(
    tooltip: tr('Group options'),
    onSelected: (a) async {
      if (a == 'rename') {
        final n = await askName(context, 'Rename group', initial: g.name);
        if (n != null) store.renameGroup(g, n);
      } else if (await confirm(context, 'Delete "${g.name}"?', 'Only the group is removed. Your videos stay on the device.', 'Delete group')) {
        store.deleteGroup(g);
      }
    },
    itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete group'))],
  );

  Widget _foldersGrid() {
    final names = _folderNames;
    if (names.isEmpty) return ListView(children: const [Note('No videos found on this device.')]);
    return GridView.builder(padding: _gridPad, gridDelegate: _cardGrid, itemCount: names.length, itemBuilder: (_, i) => _folderCard(names[i]));
  }

  Widget _groupsGrid() {
    if (store.groups.isEmpty) {
      return ListView(
        children: const [
          Note(
            'Make groups like "Movies to finish" or "Kids". Add videos from the ⋮ menu on any video, '
            'or use Auto groups to sort series and film sets for you. Each video continues where you stopped.',
          ),
        ],
      );
    }
    return GridView.builder(padding: _gridPad, gridDelegate: _cardGrid, itemCount: store.groups.length, itemBuilder: (_, i) => _groupCard(store.groups[i]));
  }

  /// Large-screen start page: what you were watching, then your folders and groups.
  Widget _home() {
    final cont = [for (final u in store.continueWatching) ?lib.byUri(u)];
    final names = _folderNames;
    final newest = lib.videos.take(10).toList();
    SliverToBoxAdapter head(String text, IconData icon) => SliverToBoxAdapter(child: SectionHeader(text, icon: icon));
    SliverPadding cards(int n, Widget Function(int) build) => SliverPadding(
      padding: _gridPad,
      sliver: SliverGrid.builder(gridDelegate: _cardGrid, itemCount: n, itemBuilder: (_, i) => build(i)),
    );
    if (cont.isEmpty && names.isEmpty && store.groups.isEmpty) return ListView(children: const [Note('No videos found on this device.')]);
    return CustomScrollView(
      slivers: [
        if (cont.isNotEmpty) ...[
          head('Continue watching', Icons.history_rounded),
          SliverToBoxAdapter(
            child: SizedBox(
              height: Tokens.heroWide * 9 / 16,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2),
                itemCount: cont.length,
                separatorBuilder: (_, _) => const SizedBox(width: Tokens.pad),
                itemBuilder: (_, i) => _HeroCard(item: cont[i], store: store, width: Tokens.heroWide, onTap: () => play(context, cont, i)),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: Tokens.pad)),
        ],
        if (newest.isNotEmpty) ...[
          head('Newest videos', Icons.new_releases_outlined),
          SliverLayoutBuilder(
            builder: (context, c) {
              final (delegate, cell) = videoGrid(c.crossAxisExtent, store);
              return SliverPadding(
                padding: _gridPad,
                sliver: SliverGrid.builder(
                  gridDelegate: delegate,
                  itemCount: newest.length,
                  itemBuilder: (_, i) => VideoCard(item: newest[i], store: store, library: lib, width: cell, onTap: () => play(context, newest, i)),
                ),
              );
            },
          ),
        ],
        if (names.isNotEmpty) ...[head('Folders', Icons.folder_outlined), cards(names.length, (i) => _folderCard(names[i]))],
        if (store.groups.isNotEmpty) ...[head('Groups', Icons.bookmarks_outlined), cards(store.groups.length, (i) => _groupCard(store.groups[i]))],
      ],
    );
  }

  void _push(String title, List<VideoItem> Function() items, {VideoGroup? group}) {
    if (isWide(context)) return setState(() => _open = (title, items, group));
    _pushPage(title, items, group: group);
  }

  void _pushPage(String title, List<VideoItem> Function() items, {VideoGroup? group}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SeenBuilder(
        listenable: Listenable.merge([store, lib]),
        builder: (context) {
          final list = items();
          return PageScaffold(
            appBar: AppBar(title: Text(title)),
            body: VideoList(
              items: list,
              store: store,
              library: lib,
              group: group,
              onPlay: play,
              sortable: true,
              empty: group == null ? 'This folder is empty.' : 'No videos yet. Add some from the ⋮ menu on any video.',
              note: group != null && group.uris.length > list.length ? '${group.uris.length - list.length} saved videos are no longer on this device.' : null,
            ),
          );
        },
      ),
    ),
  );
}

/// Large screens: the sections down the side. Right-click it (or use the button at its foot) to arrange it.
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.sections, required this.selected, required this.compact, required this.onSelect, required this.onCustomize});
  final List<(int, IconData, String)> sections;
  final int selected;
  final bool compact;
  final ValueChanged<int> onSelect;
  final VoidCallback onCustomize;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget item(int tab, IconData icon, String label) => _SideItem(icon: icon, label: label, on: tab == selected, compact: compact, onTap: () => onSelect(tab));
    return GestureDetector(
      onSecondaryTap: onCustomize,
      child: SizedBox(
        width: compact ? Tokens.sidebarCompact : Tokens.sidebar,
        child: Padding(
          padding: const EdgeInsets.all(Tokens.pad),
          child: Column(
            crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Tokens.gap, Tokens.gap, Tokens.gap, Tokens.pad * 1.5),
                child: Row(
                  mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
                  children: [
                    Image.asset('assets/logo.png', width: 34, height: 34, excludeFromSemantics: true),
                    if (!compact) ...[const SizedBox(width: Tokens.pad), Text('ShowBo', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600))],
                  ],
                ),
              ),
              for (final (tab, icon, label) in sections) item(tab, icon, label),
              const Spacer(),
              _SideItem(icon: Icons.dashboard_customize_outlined, label: 'Arrange sidebar', on: false, compact: compact, onTap: onCustomize),
              item(4, Icons.settings_rounded, 'Settings'),
            ],
          ),
        ),
      ),
    );
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({required this.icon, required this.label, required this.on, required this.compact, required this.onTap});
  final IconData icon;
  final String label;
  final bool on, compact;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, st = ShowBoStyle.of(context);
    final color = on ? cs.primary : cs.onSurfaceVariant;
    final tile = Material(
      color: on ? cs.primary.withValues(alpha: 0.16) : Colors.transparent,
      borderRadius: BorderRadius.circular(st.radius * 0.7),
      child: InkWell(
        borderRadius: BorderRadius.circular(st.radius * 0.7),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? Tokens.pad : Tokens.pad * 1.2, vertical: Tokens.pad * 0.9),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Icon(icon, color: color, size: 22),
              if (!compact) ...[
                const SizedBox(width: Tokens.pad),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: on ? cs.primary : cs.onSurface, fontWeight: on ? FontWeight.w600 : null),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: Tokens.gap / 2),
      child: Semantics(
        selected: on,
        button: true,
        label: tr(label),
        child: compact ? Tooltip(message: tr(label), child: tile) : tile,
      ),
    );
  }
}

class _PillNav extends StatelessWidget {
  const _PillNav({required this.index, required this.onTap});
  final int index;
  final ValueChanged<int> onTap;
  static const _items = [
    (Icons.folder_rounded, 'Folders'),
    (Icons.video_library_rounded, 'Videos'),
    (Icons.library_music_rounded, 'Music'),
    (Icons.bookmarks_rounded, 'Groups'),
    (Icons.settings_rounded, 'Settings'),
  ];
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, st = ShowBoStyle.of(context);
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, 0, Tokens.pad * 1.5, Tokens.pad),
      child: Glass(
        circle: true,
        padding: const EdgeInsets.all(Tokens.gap),
        child: SizedBox(
          height: Tokens.navHeight - Tokens.gap * 2,
          child: Row(
            children: [
              for (final (i, (icon, label)) in _items.indexed)
                Expanded(
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    label: tr(label),
                    child: GestureDetector(
                      onTap: () => onTap(i),
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: st.fade,
                        curve: Curves.easeOutCubic,
                        decoration: ShapeDecoration(
                          shape: const StadiumBorder(),
                          // Fade within the accent colour at a fixed blur: lerping to null/black shrank the glow into a bright flash.
                          color: cs.primary.withValues(alpha: i == index ? 0.18 : 0),
                          shadows: st.animate ? [BoxShadow(color: cs.primary.withValues(alpha: i == index ? 0.35 : 0), blurRadius: 18)] : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(icon, color: i == index ? cs.primary : cs.onSurfaceVariant, size: 22),
                            const SizedBox(height: 2),
                            Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11,
                                color: i == index ? cs.primary : cs.onSurfaceVariant,
                                fontWeight: i == index ? FontWeight.w600 : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccessPrompt extends StatelessWidget {
  const _AccessPrompt({required this.onAllow, required this.onOpenFile});
  final VoidCallback onAllow, onOpenFile;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Tokens.pad * 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/logo.png', width: Tokens.logo, height: Tokens.logo, semanticLabel: tr('ShowBo logo')),
              const SizedBox(height: Tokens.pad * 2),
              Text('Find all your videos', style: t.textTheme.headlineSmall, textAlign: TextAlign.center),
              const SizedBox(height: Tokens.gap),
              Text(
                'ShowBo lists the videos on this device so you can play them. It never changes your files, '
                'deletes only when you ask, and has no internet access.',
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: Tokens.pad * 2),
              FilledButton.icon(onPressed: onAllow, icon: const Icon(Icons.video_library_rounded), label: const Text('Allow access to videos')),
              const SizedBox(height: Tokens.gap),
              TextButton(onPressed: onOpenFile, child: const Text('Open a single file instead')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Thumbnail with duration badge and resume progress.
class Thumb extends StatelessWidget {
  const Thumb({super.key, required this.item, required this.store, required this.width, this.badge = true});
  final VideoItem item;
  final AppStore store;
  final double width;
  final bool badge;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pos = store.positionOf(item.uri);
    final frac = pos == null || item.duration <= Duration.zero ? null : (pos.inMilliseconds / item.duration.inMilliseconds).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(Tokens.radiusSm),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: cs.surfaceContainerHighest),
            if (item.id >= 0)
              FutureBuilder(
                future: Device.thumbnail(item.id, item.uri),
                builder: (_, s) => s.data == null
                    ? Icon(Icons.movie_outlined, color: cs.onSurfaceVariant)
                    : Image.memory(
                        s.data!,
                        cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 320),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
              ),
            if (badge && item.duration > Duration.zero)
              Positioned(
                right: Tokens.gap,
                bottom: Tokens.gap,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Tokens.stage.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Tokens.gap)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Tokens.gap, vertical: 1),
                    child: Text(formatTime(item.duration), style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ),
                ),
              ),
            if (frac != null)
              Align(
                alignment: Alignment.bottomLeft,
                child: LinearProgressIndicator(value: frac, minHeight: 3, backgroundColor: Colors.white24),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.item, required this.store, required this.width, required this.onTap});
  final VideoItem item;
  final AppStore store;
  final double width;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, st = ShowBoStyle.of(context);
    final left = item.duration - (store.positionOf(item.uri) ?? Duration.zero);
    return Semantics(
      button: true,
      label: tr('Continue ${item.name}'),
      child: GestureDetector(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(st.radius),
            boxShadow: st.animate ? [BoxShadow(color: cs.primary.withValues(alpha: 0.25), blurRadius: 24, spreadRadius: -6)] : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(st.radius),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Thumb(item: item, store: store, width: width, badge: false),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87]),
                    ),
                  ),
                ),
                Positioned(
                  left: Tokens.pad * 1.5,
                  right: Tokens.pad * 5,
                  bottom: Tokens.pad * 1.2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Marquee(
                        item.name,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                      if (item.duration > Duration.zero) Text('${formatTime(left)} left', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                ),
                Positioned(
                  right: Tokens.pad,
                  bottom: Tokens.pad,
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.white.withValues(alpha: 0.18),
                    child: const Icon(Icons.play_arrow_rounded, color: Colors.white),
                  ),
                ),
                if (item.duration > Duration.zero)
                  Positioned(
                    right: Tokens.pad,
                    top: Tokens.pad,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Tokens.gap)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Tokens.gap, vertical: 2),
                        child: Text(formatTime(item.duration), style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({required this.name, required this.items, required this.store, required this.onTap, this.icon = Icons.folder_rounded, this.menu});
  final String name;
  final List<VideoItem> items;
  final AppStore store;
  final VoidCallback onTap;
  final IconData icon;
  final Widget? menu;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme, st = ShowBoStyle.of(context);
    final watched = items.where((v) => store.isWatched(v.uri)).length;
    final thumbs = items.take(3).toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Tokens.pad),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(st.radius * 0.6)),
                child: Icon(icon, color: cs.onSurfaceVariant),
              ),
              const SizedBox(width: Tokens.pad),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Marquee(name, hoverOnly: true, style: t.textTheme.titleMedium),
                    Text(
                      '${items.length} ${items.length == 1 ? 'video' : 'videos'}${watched > 0 ? ' · $watched watched' : ''}',
                      style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: Tokens.gap),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: items.isEmpty ? 0 : watched / items.length,
                        minHeight: 3,
                        backgroundColor: cs.surfaceContainerHighest,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Tokens.pad),
              SizedBox(
                width: 74,
                height: 42,
                child: Stack(
                  children: [
                    for (final (i, v) in thumbs.indexed.toList().reversed)
                      Positioned(
                        left: i * 14.0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(Tokens.radiusSm),
                            border: Border.all(color: cs.surface, width: 2),
                          ),
                          child: Thumb(item: v, store: store, width: 46, badge: false),
                        ),
                      ),
                  ],
                ),
              ),
              ?menu,
            ],
          ),
        ),
      ),
    );
  }
}

/// A list of videos with sort, multi-select, mark watched, add to group and delete.
class VideoList extends StatefulWidget {
  const VideoList({
    super.key,
    required this.items,
    required this.store,
    required this.library,
    required this.onPlay,
    required this.empty,
    this.group,
    this.note,
    this.sortable = false,
  });
  final List<VideoItem> items;
  final AppStore store;
  final Library library;
  final void Function(BuildContext, List<VideoItem>, int) onPlay;
  final String empty;
  final String? note;
  final VideoGroup? group;
  final bool sortable;
  @override
  State<VideoList> createState() => _VideoListState();
}

class _VideoListState extends State<VideoList> {
  Set<SearchFilter> _filters = const {};
  final Set<String> _sel = {};

  AppStore get store => widget.store;

  void _toggle(VideoItem v) => setState(() => _sel.contains(v.uri) ? _sel.remove(v.uri) : _sel.add(v.uri));

  /// Large screens: thumbnails in as many columns as fit, at the size chosen in the desktop layout options.
  Widget _grid(List<VideoItem> list) => LayoutBuilder(
    builder: (context, c) {
      final (delegate, cell) = videoGrid(c.maxWidth, store);
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, 0, Tokens.pad * 2, Tokens.pad * 2),
        gridDelegate: delegate,
        itemCount: list.length,
        itemBuilder: (_, i) {
          final v = list[i];
          return VideoCard(
            item: v,
            store: store,
            library: widget.library,
            group: widget.group,
            width: cell,
            selected: _sel.contains(v.uri),
            selecting: _sel.isNotEmpty,
            onTap: () => _sel.isNotEmpty || HardwareKeyboard.instance.isControlPressed ? _toggle(v) : widget.onPlay(context, list, i),
            onLongPress: () => _toggle(v),
          );
        },
      );
    },
  );

  List<VideoItem> _list = const [];
  Object? _listFor;

  /// The videos in the chosen order, kept until something they depend on changes: sorting thousands of names on every redraw makes scrolling stutter.
  List<VideoItem> get _shown {
    final by = widget.sortable ? store.get(S.videoSort) : SortBy.newest;
    final now = (widget.items, by, _filters);
    final follows = by == SortBy.played || _filters.isNotEmpty; // these also change with what was watched
    if (follows || _listFor != now) {
      _listFor = now;
      _list = sortVideos(_filters.isEmpty ? widget.items : widget.items.where((v) => _filters.every((f) => f.accepts(v, store))).toList(), by, store);
    }
    return _list;
  }

  @override
  Widget build(BuildContext context) {
    final list = _shown;
    if (_sel.isNotEmpty) _sel.retainAll({for (final v in list) v.uri});
    final chosen = _sel.isEmpty ? const <VideoItem>[] : list.where((v) => _sel.contains(v.uri)).toList();
    final t = Theme.of(context);
    return Column(
      children: [
        if (_sel.isNotEmpty)
          Material(
            color: t.colorScheme.primary.withValues(alpha: 0.12),
            child: Row(
              children: [
                IconButton(tooltip: tr('Clear selection'), icon: const Icon(Icons.close_rounded), onPressed: () => setState(_sel.clear)),
                Expanded(child: Text('${_sel.length} selected', style: t.textTheme.titleSmall)),
                IconButton(
                  tooltip: tr('Select all'),
                  icon: const Icon(Icons.select_all_rounded),
                  onPressed: () => setState(() => _sel.addAll(list.map((v) => v.uri))),
                ),
                IconButton(
                  tooltip: tr('Mark as watched'),
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  onPressed: () {
                    store.setWatched(chosen.map((v) => v.uri), true);
                    setState(_sel.clear);
                  },
                ),
                IconButton(tooltip: tr('Share'), icon: const Icon(Icons.share_outlined), onPressed: () => Device.share([for (final v in chosen) v.uri])),
                IconButton(
                  tooltip: tr('Lock'),
                  icon: const Icon(Icons.lock_outline_rounded),
                  onPressed: () async {
                    await LockedVideos.lock(context, widget.library, chosen);
                    if (mounted) setState(_sel.clear);
                  },
                ),
                IconButton(
                  tooltip: tr('Delete'),
                  icon: Icon(Icons.delete_outline_rounded, color: t.colorScheme.error),
                  onPressed: () async {
                    if (await deleteVideos(context, widget.library, chosen)) setState(_sel.clear);
                  },
                ),
              ],
            ),
          )
        else if (widget.sortable && widget.items.length > 1)
          SortFilterBar(
            value: (sort: store.get(S.videoSort), filters: _filters, kind: SearchKind.all),
            onChanged: (v) {
              store.set(S.videoSort, v.sort);
              setState(() => _filters = v.filters);
            },
          ),
        Expanded(
          child: list.isEmpty
              ? ListView(children: [Note(_filters.isEmpty ? widget.empty : 'No videos match these filters.')])
              : isWide(context)
              ? _grid(list)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: Tokens.navHeight + Tokens.pad * 3),
                  itemCount: list.length + (widget.note == null ? 0 : 1),
                  itemBuilder: (_, i) {
                    if (widget.note != null && i == 0) return Note(widget.note!);
                    final n = i - (widget.note == null ? 0 : 1), v = list[n];
                    return VideoTile(
                      item: v,
                      store: store,
                      library: widget.library,
                      group: widget.group,
                      selected: _sel.contains(v.uri),
                      selecting: _sel.isNotEmpty,
                      onTap: () => _sel.isNotEmpty ? _toggle(v) : widget.onPlay(context, list, n),
                      onLongPress: () => _toggle(v),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Confirms, then deletes through the system. Returns true when deleted.
Future<bool> deleteVideos(BuildContext context, Library lib, List<VideoItem> items) async {
  if (items.isEmpty) return false;
  final trash = await Device.deleteIsTrash();
  if (!context.mounted) return false;
  final what = items.length == 1 ? '"${items.first.name}"' : '${items.length} videos';
  final ok = await confirm(
    context,
    'Delete $what?',
    trash && Device.isDesktop
        ? 'The file${items.length == 1 ? '' : 's'} will move to the Recycle Bin, where you can restore ${items.length == 1 ? 'it' : 'them'}. Windows asks first if a file is too big for the bin.'
        : trash
        ? 'The file${items.length == 1 ? '' : 's'} will move to your phone\'s trash, where you can restore ${items.length == 1 ? 'it' : 'them'} for 30 days. Android will ask you to confirm.'
        : 'The file${items.length == 1 ? ' is' : 's are'} removed from this device permanently. This can\'t be undone.',
    'Delete',
    danger: true,
  );
  if (!ok) return false;
  final done = await lib.delete(items);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(done ? (trash ? (Device.isDesktop ? 'Moved to the Recycle Bin' : 'Moved to trash') : 'Deleted') : 'Nothing was deleted')),
    );
  }
  return done;
}

class VideoTile extends StatelessWidget {
  const VideoTile({
    super.key,
    required this.item,
    required this.store,
    required this.library,
    required this.onTap,
    this.onLongPress,
    this.group,
    this.selected = false,
    this.selecting = false,
  });
  final VideoItem item;
  final AppStore store;
  final Library library;
  final VideoGroup? group;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected, selecting;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme;
    final pos = store.positionOf(item.uri);
    final watched = store.isWatched(item.uri);
    final status = pos != null && item.duration > Duration.zero
        ? '${formatTime(item.duration - pos)} left'
        : watched
        ? 'Watched'
        : null;
    final info = [item.quality, if (item.size > 0) formatSize(item.size), status].whereType<String>().join(' · ');
    return Material(
      color: selected ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5, vertical: Tokens.gap),
          child: Row(
            children: [
              if (selecting) ...[
                Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, color: selected ? cs.primary : cs.outline),
                const SizedBox(width: Tokens.pad),
              ],
              Thumb(item: item, store: store, width: Tokens.thumb),
              const SizedBox(width: Tokens.pad),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Name(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyLarge),
                    if (info.isNotEmpty)
                      Text(
                        info,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (pos != null && item.duration > Duration.zero)
                SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    value: pos.inMilliseconds / item.duration.inMilliseconds,
                    strokeWidth: 2.5,
                    backgroundColor: cs.surfaceContainerHighest,
                    semanticsLabel: 'In progress',
                  ),
                )
              else if (watched)
                Icon(Icons.check_circle_rounded, color: cs.primary, size: 22, semanticLabel: tr('Watched')),
              if (!selecting) PopupMenuButton<String>(tooltip: tr('More'), onSelected: (a) => act(context, a), itemBuilder: menu),
            ],
          ),
        ),
      ),
    );
  }

  /// The ⋮ menu, shared by the list row, the grid card and right-click.
  List<PopupMenuEntry<String>> menu(BuildContext context) => [
    PopupMenuItem(value: 'watched', child: Text(store.isWatched(item.uri) ? 'Mark as unwatched' : 'Mark as watched')),
    const PopupMenuItem(value: 'add', child: Text('Add to group…')),
    if (group != null) const PopupMenuItem(value: 'remove', child: Text('Remove from this group')),
    const PopupMenuItem(value: 'share', child: Text('Share')),
    const PopupMenuItem(value: 'details', child: Text('File details')),
    const PopupMenuItem(value: 'lock', child: Text('Lock')),
    if (item.id >= 0)
      PopupMenuItem(
        value: 'delete',
        child: Text('Delete from device', style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ),
  ];

  void act(BuildContext context, String a) => switch (a) {
    'watched' => store.setWatched([item.uri], !store.isWatched(item.uri)),
    'remove' => store.toggleInGroup(group!, item.uri),
    'delete' => deleteVideos(context, library, [item]),
    'share' => Device.share([item.uri]),
    'details' => showPanel<void>(context, (_) => FileDetails(item: item)),
    'lock' => LockedVideos.lock(context, library, [item]),
    _ => _addToGroup(context),
  };

  void _addToGroup(BuildContext context) => showPanel<void>(
    context,
    (_) => ListenableBuilder(
      listenable: store,
      builder: (ctx, _) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            SectionHeader('Add "${item.name}" to', icon: Icons.bookmarks_outlined),
            for (final g in store.groups)
              CheckboxListTile(value: g.uris.contains(item.uri), title: Name(g.name), onChanged: (_) => store.toggleInGroup(g, item.uri)),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('New group'),
              onTap: () async {
                final n = await askName(ctx, 'New group');
                if (n != null) store.toggleInGroup(store.createGroup(n), item.uri);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// Large screens: a video as a thumbnail card. Ctrl+click or long-press selects; right-click opens the menu.
class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.item,
    required this.store,
    required this.library,
    required this.width,
    required this.onTap,
    this.onLongPress,
    this.group,
    this.selected = false,
    this.selecting = false,
  });
  final VideoItem item;
  final AppStore store;
  final Library library;
  final VideoGroup? group;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected, selecting;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme, st = ShowBoStyle.of(context);
    final tile = VideoTile(item: item, store: store, library: library, group: group, onTap: onTap); // its menu and actions
    final pos = store.positionOf(item.uri);
    final status = pos != null && item.duration > Duration.zero
        ? '${formatTime(item.duration - pos)} left'
        : store.isWatched(item.uri)
        ? 'Watched'
        : null;
    final info = [item.quality, if (item.size > 0) formatSize(item.size), status].whereType<String>().join(' · ');
    return Material(
      color: selected ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: BorderRadius.circular(st.radius * 0.7),
      child: InkWell(
        borderRadius: BorderRadius.circular(st.radius * 0.7),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapUp: selecting
            ? null
            : (d) async {
                final a = await showMenu<String>(
                  context: context,
                  position: RelativeRect.fromLTRB(d.globalPosition.dx, d.globalPosition.dy, d.globalPosition.dx, d.globalPosition.dy),
                  items: tile.menu(context),
                );
                if (a != null && context.mounted) tile.act(context, a);
              },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                Thumb(item: item, store: store, width: width),
                if (selecting)
                  Positioned(
                    left: Tokens.gap,
                    top: Tokens.gap,
                    child: Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, color: selected ? cs.primary : Colors.white),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Tokens.gap, Tokens.gap, 0, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Marquee(item.name, hoverOnly: true, style: t.textTheme.bodyLarge),
                        if (info.isNotEmpty)
                          Text(
                            info,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  if (!selecting)
                    PopupMenuButton<String>(tooltip: tr('More'), padding: EdgeInsets.zero, onSelected: (a) => tile.act(context, a), itemBuilder: tile.menu),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Columns for a thumbnail grid [width] wide (with Tokens.pad * 2 at each side), sized by the user's thumbnail choice.
(SliverGridDelegate, double) videoGrid(double width, AppStore store) {
  const gap = Tokens.pad;
  final target = switch (store.get(S.deskTile)) {
    TileSize.small => 200.0,
    TileSize.medium => 260.0,
    TileSize.large => 340.0,
  };
  final inner = width - Tokens.pad * 4;
  final cols = math.max(1, ((inner + gap) / (target + gap)).floor());
  final cell = (inner - gap * (cols - 1)) / cols;
  return (
    SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, crossAxisSpacing: gap, mainAxisSpacing: gap, mainAxisExtent: cell * 9 / 16 + 64),
    cell,
  );
}
