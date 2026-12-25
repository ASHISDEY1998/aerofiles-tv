import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

import 'browse.dart';
import 'control.dart';
import 'details.dart';
import 'files.dart';
import 'info.dart';
import 'library.dart';
import 'look.dart';
import 'main.dart';
import 'motion.dart';
import 'photos.dart';
import 'controls.dart';
import 'player.dart';
import 'search.dart';
import 'dialogs.dart';
import 'server.dart';
import 'settings.dart';
import 'setup.dart';
import 'status.dart';
import 'store.dart';
import 'system.dart';
import 'update.dart';

/// One thing to choose on the home page.
class _Item {
  const _Item(
    this.name,
    this.open, {
    this.title,
    this.album,
    this.photo,
    this.video,
    this.files,
    this.more = false,
  });

  final String name;
  final VoidCallback open;
  final MediaTitle? title;
  final Album? album;

  /// One picture or video of [album].
  final Entry? photo;

  /// One video of [title]: the one that goes on, a new or a found one.
  final Entry? video;

  /// Where it is, when not with the rest of the library.
  final Files? files;
  final bool more;

  /// The same after the library was read again.
  Key get key =>
      ValueKey((video ?? photo ?? title?.videos.first ?? album?.items.first)?.path ?? name);
}

class _Row {
  const _Row(this.key, this.name, this.items);

  final String key;

  /// Empty when it goes on from the row above.
  final String name;
  final List<_Item> items;

  double get height => name.isEmpty ? Tile.withText + 8 : 168;
}

enum _Tab {
  home('Home'),
  movies('Movies'),
  series('Series'),
  photos('Photos'),
  folders('Folders'),
  control('Control room'),
  // Tools, as icons on the right
  search('Search', Icons.search),
  settings('Settings', Icons.settings);

  const _Tab(this.label, [this.icon]);
  final String label;
  final IconData? icon;

  bool get isLibrary => index < folders.index || this == search;

  /// Whether a pendrive's page has it, and the app without a server.
  bool get onDrive => index <= folders.index || this == search;
  bool get always => this == control || this == settings;
}

/// Tabs that switch as the focus moves over them. The library shows the chosen title in large, and
/// rows of films, series and photos below it.
///
/// With [drive] the same for a pendrive, as a page of its own.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store, this.server, this.drive});

  final Store store;
  final Server? server;
  final LocalFiles? drive;

  /// How long the library is not read again by itself.
  @visibleForTesting
  static Duration rest = const Duration(minutes: 5);

  Files? get files => drive ?? server;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _continue = 'Continue watching', _recent = 'Recently added';

  late final _catalog = Catalog(store: widget.store);
  final _tabs = {for (final t in _Tab.values) t: FocusNode()};
  final _again = FocusNode(); // Refresh
  late _Tab _tab = widget.files == null ? _Tab.control : _Tab.home;
  late final _policy = RowByRow(chosen: () => _tabs[_tab], bar: _bar);
  late final _rowPolicy = RowByRow(follow: false, chosen: () => _tabs[_tab], bar: _bar);
  ScrollController _scroll = ScrollController();
  final _shown = ValueNotifier<_Item?>(null);
  Timer? _settle, _updates, _rounds;
  Library? _library;
  int _turn = 0; // Only the last scan counts
  final _age = Stopwatch(); // Since the library was read
  List<(MediaTitle, Entry)> _new = const [];
  List<(Files, MediaTitle, String path)> _onDrives = const []; // Unfinished ones on pendrives
  String _query = '';
  Found _hits = Found();
  String _problem = '';
  int _way = 1; // The tabs come in from the side they are on
  String _row = ''; // The row with the focus
  int _found = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.files != null) _load();
    if (widget.drive != null) return System.changes.addListener(_checkDrive);
    homeServer = widget.server;
    if (widget.server != null) {
      _rounds = Timer.periodic(const Duration(minutes: 15), (_) => _look());
      System.changes.addListener(_readDrives);
      _readDrives();
    }
    _updates = Timer(const Duration(seconds: 3), () => checkQuietly(context, widget.store));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    System.changes.removeListener(_checkDrive);
    System.changes.removeListener(_readDrives);
    _rounds?.cancel();
    _settle?.cancel();
    _updates?.cancel();
    _catalog.dispose();
    _scroll.dispose();
    _shown.dispose();
    _again.dispose();
    for (final node in _tabs.values) {
      node.dispose();
    }
    if (widget.drive == null && homeServer == widget.server) {
      homeServer = null; // Unless a new home took over
    }
    widget.server?.close().ignore();
    super.dispose();
  }

  /// Leaves when the pendrive was pulled out.
  Future<void> _checkDrive() async {
    final volumes = await System.volumes();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (!volumes.any((v) => v.path == widget.drive!.root)) Navigator.pop(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _look();
  }

  Future<void> _load() async {
    final turn = ++_turn;
    setState(() {
      _library = null;
      _problem = '';
      _found = 0;
    });
    try {
      await _files.start();
      final library = await scan(
        _files,
        _files.root,
        drive: widget.drive?.name ?? '',
        progress: (n) {
          if (mounted && turn == _turn) setState(() => _found = n);
        },
      );
      if (!mounted || turn != _turn) return;
      setState(() => _take(library));
      _preview();
      // Straight to the first film, unless the user has already gone elsewhere
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tab == _Tab.home && _tabs[_tab]!.hasFocus) _enter();
      });
      await _catalog.fill(library, onlySure: widget.drive != null);
    } catch (e) {
      if (mounted && turn == _turn) setState(() => _problem = explain(e));
    }
  }

  void _take(Library library) {
    _library = library;
    _age
      ..reset()
      ..start();
    _new = widget.server == null ? const [] : _newIn(library);
    _hits = search(library, _query, _catalog.of);
  }

  /// Titles with a video from the last month, newest first.
  List<(MediaTitle, Entry)> _newIn(Library library) {
    final config = widget.server!.config;
    final titles = [...library.movies, ...library.series];
    // A folder that could not be read this time must not look new the next time
    final seen = library.closed > 0
        ? const <String, int>{}
        : widget.store.noteVideos('${config.host}|${config.folder}', [
            for (final t in titles)
              for (final v in t.videos) v.path,
          ]);
    int at(Entry v) => seen[v.path] ?? v.added;
    final since = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30 * 86400;
    final found = [
      for (final t in titles) (t, t.videos.reduce((a, b) => at(b) > at(a) ? b : a)),
    ].where((f) => at(f.$2) > since).toList()..sort((a, b) => at(b.$2).compareTo(at(a.$2)));
    return found.take(15).toList();
  }

  /// Reads the library again without a word, and shows it only when something is different.
  Future<void> _look() async {
    final before = _library;
    if (widget.server == null || before == null || _age.elapsed < HomeScreen.rest) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return; // Not beside a video
    _age.reset();
    final turn = ++_turn;
    try {
      final library = await scan(_files, _files.root);
      if (!mounted || turn != _turn || library.closed > before.closed) return;
      if (listEquals(library.paths, before.paths)) return;
      setState(() => _take(library));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        // What had the focus may be gone
        if (FocusManager.instance.primaryFocus is FocusScopeNode) _tabs[_tab]!.requestFocus();
        _scrollTo(_row);
        _checkShown();
      });
      await _catalog.fill(library);
    } catch (_) {} // The server is off for now: what was read before stays
  }

  /// Finds what was not finished on the pendrives that are plugged in.
  Future<void> _readDrives() async {
    final found = <(Files, MediaTitle, String)>[];
    try {
      final paths = widget.store.recent().where((p) => p.startsWith('/')).take(10).toList();
      if (paths.isNotEmpty && await System.storageAllowed()) {
        for (final v in await System.volumes()) {
          if (!v.removable) continue;
          final files = LocalFiles(v.name, v.path);
          for (final p in paths.where((p) => p.startsWith('${v.path}/'))) {
            try {
              if (await titleAround(files, p) case final t?) found.add((files, t, p));
            } catch (_) {} // Deleted since
          }
        }
      }
    } catch (_) {}
    if (!mounted || found.isEmpty && _onDrives.isEmpty) return;
    setState(() => _onDrives = found);
    _checkShown();
    final library = Library();
    for (final (_, t, _) in found) {
      (t.isSeries ? library.series : library.movies).add(t);
    }
    await _catalog.fill(library, onlySure: true);
  }

  Future<void> _ask() async {
    final text = await askText(context, 'Search', _query, words: true);
    if (text == null || !mounted) return;
    setState(() {
      _query = text.trim();
      _hits = search(_library ?? Library(), _query, _catalog.of);
      _scroll.hasClients ? _scroll.jumpTo(0) : null;
    });
    _preview();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tab == _Tab.search) _enter();
    });
  }

  Files get _files => widget.files!;

  void _select(_Tab tab) {
    if (tab == _tab) return;
    final old = _scroll;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    setState(() {
      _way = tab.index > _tab.index ? 1 : -1;
      _tab = tab;
      _row = '';
      _scroll = ScrollController();
    });
    _preview();
    // Something may have been watched on a pendrive, from the control room
    if (tab == _Tab.home && widget.server != null) _readDrives();
  }

  /// What is shown in large may just have left its row.
  void _checkShown() {
    final library = _library, key = _shown.value?.key;
    if (library == null || key == null) return;
    if (!_rows(library).any((r) => r.items.any((i) => i.key == key))) _preview();
  }

  /// Shows the first title of the tab before one is chosen.
  void _preview() {
    _settle?.cancel();
    final library = _library;
    _shown.value = library == null ? null : _rows(library).firstOrNull?.items.first;
  }

  /// From the tabs into what they show.
  void _enter() => _tabs[_tab]!.focusInDirection(TraversalDirection.down);

  void _back() {
    if (!_tabs[_tab]!.hasFocus) {
      _tabs[_tab]!.requestFocus();
      if (_scroll.hasClients) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    } else if (_tab != _Tab.home && widget.files != null) {
      _tabs[_Tab.home]!.requestFocus();
    } else if (widget.drive != null) {
      Navigator.pop(context);
    } else {
      SystemNavigator.pop();
    }
  }

  Future<void> _go(Widget screen, {bool video = false}) async {
    await Navigator.push(context, video ? curtain<void>(screen) : page<void>(screen));
    if (!mounted) return;
    if (widget.drive != null) _checkDrive();
    if (widget.server != null) {
      _readDrives();
      _look();
    }
    setState(() {}); // Shows the new progress, perhaps in a new first row
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollTo(_row);
      _checkShown();
    });
  }

  void _play(MediaTitle title, Entry from, [Files? files]) => _go(
    video: true,
    PlayerScreen(
      store: widget.store,
      files: files ?? _files,
      videos: title.videos,
      first: from,
      about: (v) => About.of(title, _catalog.of(title), v),
    ),
  );

  void _open(MediaTitle title) =>
      _go(DetailsScreen(store: widget.store, files: _files, title: title, catalog: _catalog));

  ImageProvider? _own(Entry? picture, [Files? files]) =>
      picture == null ? null : (files ?? _files).look(picture);

  static Entry? _cover(Album a) =>
      a.items.where((i) => isImage(i.name)).firstOrNull ?? a.items.firstOrNull;

  _Item _titleItem(MediaTitle t) => _Item(t.name, () => _open(t), title: t);
  _Item _albumItem(Album a) => _Item(a.name, () => _openAlbum(a), album: a);

  void _openAlbum(Album a) => _go(AlbumScreen(store: widget.store, files: _files, album: a));

  _Item _photoItem(Album a, Entry e) => _Item(
    e.title,
    () {
      final photos = a.items.where((i) => isImage(i.name)).toList();
      _go(
        video: !isImage(e.name),
        isImage(e.name)
            ? PhotoScreen(files: _files, photos: photos, first: photos.indexOf(e))
            : PlayerScreen(store: widget.store, files: _files, videos: [e], first: e),
      );
    },
    album: a,
    photo: e,
  );

  Widget _tile(_Item item, VoidCallback onFocused) {
    final t = item.title, a = item.album, photo = item.photo;
    final info = t == null ? null : _catalog.of(t);
    final e = item.video == null || !t!.isSeries ? null : readEpisode(item.video!);
    return Tile(
      key: item.key,
      title: item.name,
      detail: e != null
          ? '${t!.name}  ·  ${e.season == null ? '' : 'S${e.season} '}E${e.number}'
          : info == null && !item.more
          ? item.name
          : '',
      picture: info != null
          ? SavedPicture(info.card)
          : photo != null
          ? _own(photo)
          : _own(t == null ? _cover(a!) : t.art ?? t.videos.first, item.files),
      logo: info == null ? null : SavedPicture(info.logo),
      progress: item.video != null
          ? widget.store.progress[item.video!.path]?.fraction
          : t == null || t.isSeries
          ? null
          : widget.store.progress[t.parts.first.path]?.fraction,
      onFocused: onFocused,
      onPressed: item.open,
    );
  }

  static const _few = 20;

  /// The first ones, and a way to the others.
  List<_Item> _some(List<_Item> items, VoidCallback all) => [
    ...items.take(_few),
    if (items.length > _few) _Item('See all ${items.length}', all, more: true),
  ];

  /// A grid in rows of four.
  List<_Row> _grid(String name, List<_Item> items) => [
    for (var i = 0; i < items.length; i += 4)
      _Row('$name $i', i == 0 ? name : '', items.skip(i).take(4).toList()),
  ];

  List<_Row> _rows(Library library) => switch (_tab) {
    _Tab.home => _homeRows(library),
    _Tab.movies => _grid('Movies', library.movies.map(_titleItem).toList()),
    _Tab.series => _grid('Series', library.series.map(_titleItem).toList()),
    _Tab.photos => [
      for (final (i, a) in library.albums.indexed)
        _Row(
          'album $i',
          a.name,
          _some([for (final e in a.items) _photoItem(a, e)], () => _openAlbum(a)),
        ),
    ],
    _Tab.search => [
      ..._grid('Movies and series', _hits.titles.map(_titleItem).toList()),
      ..._grid('Episodes', [
        for (final (t, v) in _hits.episodes) _Item(t.name, () => _play(t, v), title: t, video: v),
      ]),
      ..._grid('Photos', _hits.albums.map(_albumItem).toList()),
    ],
    _Tab.folders || _Tab.control || _Tab.settings => const [],
  };

  List<_Row> _homeRows(Library library) {
    final going = [
      for (final path in widget.store.recent())
        if (library.titleOf(path) case final t?)
          (null, t, t.videos.firstWhere((v) => v.path == path))
        else
          for (final (files, t, p) in _onDrives)
            if (p == path) (files, t, t.videos.firstWhere((v) => v.path == path)),
    ].take(10);
    _Row row(_Tab tab, List<_Item> items) =>
        _Row(tab.label, tab.label, _some(items, () => _tabs[tab]!.requestFocus()));
    return [
      _Row(_continue, _continue, [
        for (final (files, t, v) in going)
          _Item(t.name, () => _play(t, v, files), title: t, video: v, files: files),
      ]),
      _Row(_recent, _recent, [
        for (final (t, v) in _new) _Item(t.name, () => _open(t), title: t, video: v),
      ]),
      row(_Tab.movies, library.movies.map(_titleItem).toList()),
      row(_Tab.series, library.series.map(_titleItem).toList()),
      row(_Tab.photos, library.albums.map(_albumItem).toList()),
    ].where((r) => r.items.isNotEmpty).toList();
  }

  void _scrollTo(String row) {
    final library = _library;
    if (library == null || !_scroll.hasClients) return;
    var top = 0.0;
    for (final r in _rows(library)) {
      if (r.key == row) {
        if (_scroll.offset == top) return;
        _scroll.animateTo(top, duration: motion(context, 300), curve: Curves.easeOutCubic);
        return;
      }
      top += r.height;
    }
  }

  void _focused(String row, _Item item) {
    _row = row;
    _scrollTo(row);
    _settle?.cancel();
    // Not for every item that is only passed
    _settle = Timer(Duration(milliseconds: _shown.value == null ? 0 : 150), () {
      _shown.value = item;
    });
  }

  Widget _showcase(_Item? item) {
    if (item == null || item.more) return const SizedBox();
    final t = item.title, a = item.album, photo = item.photo;
    if (photo != null) {
      return Showcase(name: a!.name, facts: [photo.title], picture: _own(photo));
    }
    if (a != null) {
      return Showcase(
        name: a.name,
        facts: [a.items.length == 1 ? '1 photo' : '${a.items.length} photos and videos'],
        picture: _own(_cover(a)),
      );
    }
    final info = _catalog.of(t!);
    return Showcase(
      name: t.name,
      info: info,
      facts: factsOf(t, info),
      picture: info == null ? _own(t.art ?? t.videos.first, item.files) : null,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _back();
    },
    child: Scaffold(
      body: FocusTraversalGroup(
        policy: _tab.isLibrary ? _rowPolicy : _policy,
        child: Stack(
          children: [
            if (_tab.isLibrary)
              Positioned.fill(key: const ValueKey('library'), child: _libraryPage())
            else if (_tab == _Tab.folders)
              Positioned.fill(
                key: const ValueKey('folders'),
                child: Arrive(
                  from: Offset(36.0 * _way, 0),
                  child: BrowseScreen(
                    store: widget.store,
                    files: _files,
                    path: _files.root,
                    tabs: _policy,
                  ),
                ),
              )
            else if (_tab == _Tab.settings)
              Positioned.fill(
                key: const ValueKey('settings'),
                child: Arrive(
                  from: Offset(36.0 * _way, 0),
                  child: SettingsTab(store: widget.store, server: widget.server),
                ),
              ),
            // With keys, or a page that goes away takes the state of these with it
            if (widget.drive == null)
              Positioned.fill(
                key: const ValueKey('control'),
                child: ControlRoom(
                  store: widget.store,
                  server: widget.server,
                  visible: _tab == _Tab.control,
                ),
              ),
            Positioned(key: const ValueKey('menu'), left: 48, right: 48, top: 22, child: _menu()),
          ],
        ),
      ),
    ),
  );

  Widget _menu() => Row(
    children: [
      if (widget.drive != null) ...[
        const Icon(Icons.usb, size: 20, color: accent),
        const SizedBox(width: 6),
      ],
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 170),
        child: Text(
          widget.drive?.name ?? 'AeroFiles',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: accent),
        ),
      ),
      const SizedBox(width: 20),
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final t in _Tab.values)
                if (t.icon == null && _has(t)) _pill(t),
            ],
          ),
        ),
      ),
      if (_has(_Tab.search)) _pill(_Tab.search),
      // Always there: the remote passes it on the way to the settings
      if (widget.files != null)
        Pill(
          label: 'Refresh',
          icon: Icons.refresh,
          iconOnly: true,
          filled: false,
          focusNode: _again,
          onPressed: _refresh,
        ),
      if (_has(_Tab.settings)) _pill(_Tab.settings),
    ],
  );

  bool _has(_Tab t) => widget.drive != null ? t.onDrive : widget.server != null || t.always;

  /// From left to right.
  List<FocusNode> _bar() => [
    for (final t in _Tab.values)
      if (_has(t)) ...[_tabs[t]!, if (t == _Tab.search) _again],
  ];

  Widget _pill(_Tab t) => Pill(
    label: t.label,
    icon: t.icon,
    iconOnly: t.icon != null,
    filled: false,
    chosen: t == _tab,
    autofocus: t == _tab,
    focusNode: _tabs[t],
    onFocused: () => _select(t),
    onPressed: t == _Tab.search ? _ask : _enter,
  );

  void _refresh() {
    _tabs[_Tab.home]!.requestFocus(); // Shows that it is reading, from any tab
    _load();
  }

  Widget _libraryPage() {
    final library = _library;
    if (library == null || _problem.isNotEmpty) return _waiting();
    final rows = _rows(library);
    final note = _tab == _Tab.search
        ? rows.isNotEmpty
              ? ''
              : _query.isEmpty
              ? 'Press OK to search for a film, series, episode or album. '
                    'If the keyboard has a microphone, you can say the name.'
              : 'Nothing is called “$_query”. Press OK to search again.'
        : rows.isEmpty
        ? widget.drive != null && _tab == _Tab.home
              ? 'There are no videos or photos on this pendrive. Its other files are in Folders.'
              : 'There is nothing here yet.'
        : library.incomplete
        ? 'This is very large, so only a part is shown. '
              '${widget.drive != null ? 'The rest is in Folders.' : 'Choose a smaller folder in Server settings.'}'
        : '';
    return ListenableBuilder(
      listenable: _catalog,
      builder: (context, _) => Stack(
        children: [
          Positioned.fill(
            child: ValueListenableBuilder(
              valueListenable: _shown,
              builder: (_, item, _) => _showcase(item),
            ),
          ),
          if (note.isNotEmpty)
            Positioned(
              left: 48,
              top: rows.isEmpty ? 90 : 58,
              child: Text(note, style: TextStyle(fontSize: rows.isEmpty ? 16 : 13)),
            ),
          Positioned.fill(
            top: 280, // Room for the first row to grow
            child: Arrive(
              key: ValueKey(_tab),
              from: Offset(36.0 * _way, 0),
              child: ListView.builder(
                controller: _scroll,
                // The last row can come to the top too
                padding: EdgeInsets.only(top: 4, bottom: rows.isEmpty ? 0 : 256 - rows.last.height),
                // The remote only reaches rows that exist. Photos are large, so fewer of them.
                scrollCacheExtent: ScrollCacheExtent.pixels(_tab == _Tab.photos ? 400 : 1000),
                itemCount: rows.length,
                // Rows can come in above: the focus stays where it is
                findChildIndexCallback: (key) => _at(rows.map((r) => ValueKey(r.key)), key),
                itemBuilder: (_, i) => _rowOf(rows[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static int? _at(Iterable<Key> keys, Key key) {
    final at = keys.toList().indexOf(key);
    return at < 0 ? null : at;
  }

  Widget _rowOf(_Row row) => SizedBox(
    key: ValueKey(row.key),
    height: row.height,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row.name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 48, bottom: 7),
            child: Text(
              row.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, height: 1.2, fontWeight: FontWeight.w700),
            ),
          ),
        SizedBox(
          height: Tile.withText,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none, // The chosen one grows
            scrollCacheExtent: const ScrollCacheExtent.pixels(400), // A held arrow runs ahead
            padding: const EdgeInsets.symmetric(horizontal: 44),
            itemExtent: Tile.width,
            itemCount: row.items.length,
            findChildIndexCallback: (key) => _at(row.items.map((i) => i.key), key),
            itemBuilder: (_, i) => _tile(row.items[i], () => _focused(row.key, row.items[i])),
          ),
        ),
      ],
    ),
  );

  Widget _waiting() => Padding(
    padding: const EdgeInsets.fromLTRB(48, 90, 48, 27),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_problem.isEmpty) ...[
          Text('Reading your library… $_found', style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 14),
          const LinearProgressIndicator(),
        ] else ...[
          Text(_problem, style: const TextStyle(fontSize: 16, color: problemColor)),
          const SizedBox(height: 10),
          TvRow(icon: Icons.refresh, title: 'Try again', onPressed: _retry),
          if (widget.server != null)
            TvRow(
              icon: Icons.settings,
              title: 'Server settings',
              detail: widget.server!.config.host,
              onPressed: () => serverMenu(context, widget.store),
            ),
        ],
      ],
    ),
  );

  void _retry() {
    _tabs[_tab]!.requestFocus(); // The row that has the focus goes away
    _load();
  }
}
