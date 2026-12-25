import 'package:flutter/material.dart';

import 'info.dart';
import 'library.dart';
import 'look.dart';
import 'controls.dart';
import 'motion.dart';
import 'player.dart';
import 'server.dart';
import 'store.dart';

/// A film, or a series with its seasons and episodes.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({
    super.key,
    required this.store,
    required this.server,
    required this.title,
    this.info,
  });

  final Store store;
  final Server server;
  final MediaTitle title;
  final TitleInfo? info;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  late Entry _next = _nextUp();
  late int _season = _seasonOf(_next);
  late ScrollController _scroll = _scrollTo(_next);
  Entry? _shown; // The episode under the focus

  MediaTitle get _title => widget.title;

  int _seasonOf(Entry v) =>
      _title.isSeries ? _title.seasons.indexWhere((s) => s.episodes.contains(v)) : 0;

  ScrollController _scrollTo(Entry v) => ScrollController(
    initialScrollOffset: _title.isSeries
        ? Tile.width * (_title.seasons[_season].episodes.indexOf(v) - 1).clamp(0, 9999)
        : 0,
  );

  @override
  void dispose() {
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
          files: widget.server,
          videos: _title.videos,
          first: video,
          about: (v) => About.of(_title, widget.info, v),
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
    return widget.info?.episode(v, s.name, s.episodes.indexOf(v));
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
    final t = _title, info = widget.info;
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
                picture: info == null && t.art != null
                    ? NetworkImage(widget.server.address(t.art!.path))
                    : null,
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
                                ? null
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
