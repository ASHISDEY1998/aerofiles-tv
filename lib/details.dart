import 'package:flutter/material.dart';

import 'info.dart';
import 'library.dart';
import 'look.dart';
import 'controls.dart';
import 'dialogs.dart';
import 'files.dart';
import 'motion.dart';
import 'player.dart';
import 'server.dart';
import 'store.dart';

/// A film, or a series with its seasons and episodes.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({
    super.key,
    required this.store,
    required this.files,
    required this.title,
    this.catalog,
  });

  final Store store;
  final Files files;
  final MediaTitle title;
  final Catalog? catalog;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  late Entry _next = _nextUp();
  late int _season = _seasonOf(_next);
  late ScrollController _scroll = _scrollTo(_next);
  Entry? _shown; // The episode under the focus

  MediaTitle get _title => widget.title;
  TitleInfo? get _info => widget.catalog?.of(_title);

  @override
  void initState() {
    super.initState();
    widget.catalog?.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// A wrong or missing match in the catalogue is put right by hand.
  Future<void> _fix() async {
    final catalog = widget.catalog!, chosen = catalog.chosen(_title);
    final what = await choose<int>(
      context,
      'Details of ${_title.name}',
      [
        (Icons.search, 'Find the right title', 0),
        if (chosen != '') (Icons.visibility_off, 'No online details', 1),
        if (chosen != null) (Icons.auto_awesome, 'Find it automatically', 2),
      ],
      text: _info == null ? 'None are shown now.' : 'Now: ${_named(_info!)}',
    );
    if (what == null || !mounted) return;
    String? id;
    if (what == 1) id = '';
    if (what == 0) {
      id = await _find(catalog);
      if (id == null) return;
    }
    await _try(() => catalog.choose(_title, id));
  }

  static String _named(TitleInfo i) => i.year.isEmpty ? i.name : '${i.name} (${i.year})';

  /// The id of the title picked from a search, or null.
  Future<String?> _find(Catalog catalog) async {
    final name = await askText(context, 'Name of the film or series', _title.name, words: true);
    if (name == null || name.trim().isEmpty || !mounted) return null;
    final found = await _try(() => catalog.search(_title, name.trim()));
    if (found == null || !mounted) return null;
    if (found.isEmpty) {
      await tell(context, 'Nothing found', 'The catalogue has no title called ${name.trim()}.');
      return null;
    }
    return choose<String>(context, 'Which one is it?', [
      for (final i in found.take(12))
        (_title.isSeries ? Icons.video_library : Icons.movie, _named(i), i.id),
    ]);
  }

  Future<T?> _try<T>(Future<T> Function() job) async {
    try {
      return await job();
    } catch (_) {
      if (mounted) {
        await tell(
          context,
          'The catalogue cannot be reached',
          'Nothing was changed. Try again later.',
        );
      }
      return null;
    }
  }

  int _seasonOf(Entry v) =>
      _title.isSeries ? _title.seasons.indexWhere((s) => s.episodes.contains(v)) : 0;

  ScrollController _scrollTo(Entry v) => ScrollController(
    initialScrollOffset: _title.isSeries
        ? Tile.width * (_title.seasons[_season].episodes.indexOf(v) - 1).clamp(0, 9999)
        : 0,
  );

  @override
  void dispose() {
    widget.catalog?.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  /// The video that was started last, else the one after the last watched.
  Entry _nextUp() {
    final all = _title.videos;
    final paths = {for (final v in all) v.path: v};
    for (final p in widget.store.recent()) {
      if (paths[p] case final v?) return v;
    }
    final last = all.lastIndexWhere((v) => widget.store.watched.contains(v.path));
    return last + 1 < all.length ? all[last + 1] : all.first;
  }

  Future<void> _play(Entry video, {bool fromStart = false}) async {
    if (fromStart) widget.store.progress.remove(video.path);
    await Navigator.push(
      context,
      curtain<void>(
        PlayerScreen(
          store: widget.store,
          files: widget.files,
          videos: _title.videos,
          first: video,
          about: (v) => About.of(_title, _info, v),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _next = _nextUp();
      if (_seasonOf(_next) != _season) _choose(_seasonOf(_next));
    });
  }

  void _choose(int season) {
    if (season == _season) return;
    setState(() {
      _season = season;
      final old = _scroll;
      _scroll = ScrollController();
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    });
  }

  EpisodeInfo? _about(Entry v) {
    final s = _title.seasons[_seasonOf(v)];
    return _info?.episode(v, s.name, s.episodes.indexOf(v));
  }

  String _label(Entry v) {
    final name = _about(v)?.name ?? '';
    final e = readEpisode(v);
    if (name.isEmpty) return episodeLabel(v);
    final number = e?.number ?? _title.seasons[_seasonOf(v)].episodes.indexOf(v) + 1;
    return '$number. $name';
  }

  @override
  Widget build(BuildContext context) {
    final t = _title, info = _info;
    final started = widget.store.progress[_next.path];
    final shown = _shown;
    final about = shown == null ? null : _about(shown);
    final e = readEpisode(_next);
    final which = !t.isSeries
        ? ''
        : e == null
        ? ' next episode'
        : ' ${e.season == null ? '' : 'S${e.season} '}E${e.number}';
    return Scaffold(
      body: FocusTraversalGroup(
        policy: RowByRow(),
        child: Stack(
          children: [
            Positioned.fill(
              child: Showcase(
                name: t.name,
                info: info,
                facts: factsOf(t, info),
                picture: info == null ? widget.files.look(t.art ?? t.videos.first) : null,
                heading: shown == null ? '' : _label(shown),
                overview: shown == null || (about?.overview ?? '').isEmpty ? null : about!.overview,
                top: t.isSeries ? 27 : 96,
                cast: !t.isSeries,
              ),
            ),
            Positioned(
              left: 48,
              right: 0,
              top: t.isSeries ? 246 : 330,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Pill(
                        icon: Icons.play_arrow,
                        label: '${started == null ? 'Play' : 'Resume'}$which',
                        autofocus: true,
                        onFocused: () => setState(() => _shown = null),
                        onPressed: () => _play(_next),
                      ),
                      if (started != null)
                        Pill(
                          icon: Icons.replay,
                          label: 'From the start',
                          onFocused: () => setState(() => _shown = null),
                          onPressed: () => _play(_next, fromStart: true),
                        ),
                      if (widget.catalog != null)
                        Pill(
                          icon: Icons.edit_note,
                          label: 'Fix details',
                          onFocused: () => setState(() => _shown = null),
                          onPressed: _fix,
                        ),
                    ],
                  ),
                  if (started != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: 220,
                      child: LinearProgressIndicator(
                        value: started.fraction,
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (t.isSeries)
              Positioned(
                left: 0,
                right: 0,
                top: 316,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 32,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 48),
                        children: [
                          for (final (i, s) in t.seasons.indexed)
                            Pill(
                              label: s.name,
                              filled: false,
                              chosen: i == _season,
                              onPressed: () => _choose(i),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: Tile.withText,
                      child: ListView.builder(
                        key: ValueKey(_season),
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none, // The chosen one grows
                        padding: const EdgeInsets.symmetric(horizontal: 44),
                        itemExtent: Tile.width,
                        itemCount: t.seasons[_season].episodes.length,
                        itemBuilder: (_, i) {
                          final v = t.seasons[_season].episodes[i];
                          final picture = _about(v)?.picture ?? '';
                          return Tile(
                            title: _label(v),
                            detail: _label(v),
                            picture: picture.isNotEmpty
                                ? SavedPicture(picture)
                                : info == null
                                ? widget.files.look(v)
                                : SavedPicture(info.card),
                            progress: widget.store.progress[v.path]?.fraction,
                            seen: widget.store.watched.contains(v.path),
                            onFocused: () => setState(() => _shown = v),
                            onPressed: () => _play(v),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
