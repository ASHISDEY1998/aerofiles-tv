import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'info.dart';
import 'library.dart';
import 'main.dart';
import 'motion.dart';
import 'server.dart';

String clock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final rest = '${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  return d.inHours > 0 ? '${d.inHours}:$rest' : rest;
}

/// `S1 E2 · The Reply`, as far as the file name tells.
String episodeLabel(Entry video) {
  final e = readEpisode(video);
  if (e == null) return video.title;
  final number = '${e.season == null ? '' : 'S${e.season} '}E${e.number}';
  return e.title.isEmpty ? number : '$number · ${e.title}';
}

/// What the player says about a video.
class About {
  const About(this.title, {this.label = '', this.overview = '', this.picture = '', this.logo = ''});

  /// As far as the file name tells.
  factory About.file(Entry video) {
    final e = readEpisode(video);
    if (e == null) return About(readName(video.title).$1);
    return e.show.isEmpty ? About(episodeLabel(video)) : About(e.show, label: episodeLabel(video));
  }

  /// With what the catalogue knows of the film or series.
  factory About.of(MediaTitle title, TitleInfo? info, Entry video) {
    if (info == null) return About.file(video);
    final name = info.name.isEmpty ? title.name : info.name;
    if (!title.isSeries) return About(name, overview: info.overview, logo: info.logo);
    final season = title.seasons.firstWhere((s) => s.episodes.contains(video));
    final place = season.episodes.indexOf(video);
    final e = info.episode(video, season.name, place);
    final read = readEpisode(video);
    final number = [
      if (read?.season case final s?) 'S$s',
      'E${read?.number ?? place + 1}',
    ].join(' ');
    return About(
      name,
      label: e == null || e.name.isEmpty ? episodeLabel(video) : '$number · ${e.name}',
      overview: e?.overview ?? '',
      picture: e?.picture ?? '',
      logo: info.logo,
    );
  }

  final String title, label, overview, picture, logo;
}

/// A named part of a video.
class Chapter {
  const Chapter(this.title, this.start);

  final String title;
  final Duration start;
}

final _opening = RegExp(
  r'\b(intro|introduction|opening|op|recap|previously)\b',
  caseSensitive: false,
);
final _credits = RegExp(r'\b(credits|end credits|ending|ed|outro)\b', caseSensitive: false);

/// The opening that plays at [at]: what to call it, and where it ends.
(String, Duration)? openingAt(List<Chapter> chapters, Duration at, Duration length) {
  // Without a chapter after it nobody knows where it ends
  for (var i = 0; i + 1 < chapters.length; i++) {
    final end = chapters[i + 1].start;
    if (at < chapters[i].start || at >= end - const Duration(seconds: 2)) continue;
    final title = chapters[i].title;
    if (!_opening.hasMatch(title) || _credits.hasMatch(title)) return null;
    // A "chapter 1: Introduction" of half the film is no opening
    if (chapters[i].start > length * 0.5 || end - chapters[i].start > const Duration(minutes: 5)) {
      return null;
    }
    final recap = RegExp(r'recap|previously', caseSensitive: false).hasMatch(title);
    return (recap ? 'Skip recap' : 'Skip intro', end);
  }
  return null;
}

/// From when the next video is offered: at the credits if the file marks them, else shortly before
/// the end. Null for short clips.
Duration? nextFrom(List<Chapter> chapters, Duration length) {
  if (length < const Duration(minutes: 5)) return null;
  for (final c in chapters) {
    if (c.start > length * 0.8 && _credits.hasMatch(c.title)) return c.start;
  }
  return length - const Duration(seconds: 25);
}

/// Seconds for one step of the arrows. They get larger the longer the key is held.
int seekStep(int repeats, [int step = 10]) => switch (repeats) {
  < 8 => step,
  < 20 => step * 3,
  _ => step * 6,
};

const _languages = {
  'en eng': 'English', 'hi hin': 'Hindi', 'bn ben': 'Bengali', 'ta tam': 'Tamil', //
  'te tel': 'Telugu', 'ml mal': 'Malayalam', 'kn kan': 'Kannada', 'mr mar': 'Marathi',
  'pa pan': 'Punjabi', 'gu guj': 'Gujarati', 'ur urd': 'Urdu', 'or ori': 'Odia',
  'ja jpn': 'Japanese', 'ko kor': 'Korean', 'zh chi zho': 'Chinese', 'es spa': 'Spanish',
  'fr fre fra': 'French', 'de ger deu': 'German', 'it ita': 'Italian', 'pt por': 'Portuguese',
  'ru rus': 'Russian', 'ar ara': 'Arabic',
};

List<String> get languageNames => _languages.values.toList()..sort();

/// `Hindi` for `hi`, `hin` and `hi-IN`. Empty when the file does not say.
String languageName(String? code) {
  final short = (code ?? '').toLowerCase().split(RegExp('[-_]')).first;
  if (short.isEmpty || short == 'und') return '';
  for (final e in _languages.entries) {
    if (e.key.split(' ').contains(short)) return e.value;
  }
  return code!;
}

/// The language of a track. Subtitle files next to the video have it in their name: `Film.en.srt`.
String trackLanguage(String? language, String? title, String video) {
  final named = languageName(language);
  if (named.isNotEmpty) return named;
  final parts = (title ?? '').split('.');
  if (!(title ?? '').startsWith('$video.') || parts.length < 3) return '';
  return languageName(parts[parts.length - 2]);
}

String trackName(String id, String? title, String language) {
  final extra = title ?? '';
  if (language.isEmpty) return extra.isEmpty ? 'Track $id' : extra;
  if (extra.isEmpty || extra.toLowerCase() == language.toLowerCase()) return language;
  return '$language · $extra';
}

const _shade = [Shadow(blurRadius: 4), Shadow(offset: Offset(1, 1), blurRadius: 2)];

class _Name extends StatelessWidget {
  const _Name(this.about, {required this.height});

  final About about;
  final double height;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      about.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: height * 0.55, fontWeight: FontWeight.w700, shadows: _shade),
    );
    if (about.logo.isEmpty) return text;
    return Image(
      image: ResizeImage(SavedPicture(about.logo), height: (height * 2).round()),
      height: height,
      alignment: Alignment.centerLeft,
      errorBuilder: (_, _, _) => text,
    );
  }
}

/// Title, time and buttons over the video.
class Controls extends StatelessWidget {
  const Controls({
    super.key,
    required this.about,
    required this.at,
    required this.length,
    required this.playing,
    required this.now,
    required this.playNode,
    required this.onPlay,
    required this.onSeek,
    required this.onRestart,
    required this.onSound,
    required this.onSpeed,
    required this.onPicture,
    required this.onMore,
    this.loaded = Duration.zero,
    this.speed = 1,
    this.buttons = true,
    this.seeking = false,
    this.onPrevious,
    this.onNext,
    this.onEpisodes,
    this.inside = kAlwaysCompleteAnimation,
  });

  /// How far they are in: the title comes from above, the buttons from below.
  final Animation<double> inside;

  final About about;
  final Duration at, length, loaded;
  final bool playing, seeking;
  final double speed;

  /// The time of day.
  final DateTime now;

  /// False while jumping: only the title and the time then.
  final bool buttons;
  final FocusNode playNode;
  final VoidCallback onPlay, onRestart, onSound, onSpeed, onPicture, onMore;
  final VoidCallback? onPrevious, onNext, onEpisodes;
  final KeyEventResult Function(KeyEvent event, int direction) onSeek;

  static String _day(DateTime t) =>
      '${t.hour % 12 == 0 ? 12 : t.hour % 12}:'
      '${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';

  Widget _from(double y, Widget child) => FadeTransition(
    opacity: inside,
    child: AnimatedBuilder(
      animation: inside,
      child: child,
      builder: (_, child) =>
          Transform.translate(offset: Offset(0, y * (1 - inside.value)), child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final left = length - at;
    return Column(
      children: [
        _from(
          -24,
          Container(
            padding: const EdgeInsets.fromLTRB(48, 27, 48, 50),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xCC000000), Colors.transparent],
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Name(about, height: 40),
                      if (about.label.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            about.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, shadows: _shade),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_day(now), style: const TextStyle(fontSize: 16, shadows: _shade)),
                    if (length > Duration.zero)
                      Text(
                        'Ends at ${_day(now.add(left * (1 / speed)))}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white70,
                          shadows: _shade,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        _from(
          24,
          Container(
            padding: const EdgeInsets.fromLTRB(48, 50, 48, 22),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0xE6000000)],
              ),
            ),
            child: Column(
              children: [
                TimeBar(
                  at: at,
                  length: length,
                  loaded: loaded,
                  seeking: seeking,
                  focusable: buttons,
                  onSeek: onSeek,
                  onPlay: onPlay,
                  onDown: playNode.requestFocus,
                ),
                Presence(
                  shown: buttons,
                  atOnce: true,
                  builder: (inside) => SizeTransition(
                    sizeFactor: inside,
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        children: [
                          _Round(
                            playing ? Icons.pause : Icons.play_arrow,
                            playing ? 'Pause' : 'Play',
                            onPlay,
                            focusNode: playNode,
                          ),
                          _Round(Icons.replay, 'From start', onRestart),
                          // With keys the focus stays on Next when Previous appears before it
                          if (onPrevious case final go?)
                            _Round(
                              key: const ValueKey('previous'),
                              Icons.skip_previous,
                              'Previous',
                              go,
                            ),
                          if (onNext case final go?)
                            _Round(key: const ValueKey('next'), Icons.skip_next, 'Next', go),
                          const Spacer(),
                          if (onEpisodes case final go?)
                            _Round(Icons.video_library, 'Episodes', go),
                          _Round(Icons.subtitles, 'Sound, subtitles', onSound),
                          _Round(Icons.speed, speed == 1 ? 'Speed' : 'Speed ${speed}x', onSpeed),
                          _Round(Icons.aspect_ratio, 'Picture', onPicture),
                          _Round(Icons.tune, 'More', onMore),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// How far the video is. With the focus on it, left and right move through the video.
class TimeBar extends StatefulWidget {
  const TimeBar({
    super.key,
    required this.at,
    required this.length,
    required this.loaded,
    required this.seeking,
    required this.focusable,
    required this.onSeek,
    required this.onPlay,
    required this.onDown,
  });

  final Duration at, length, loaded;
  final bool seeking, focusable;
  final KeyEventResult Function(KeyEvent event, int direction) onSeek;
  final VoidCallback onPlay, onDown;

  @override
  State<TimeBar> createState() => _TimeBarState();
}

class _TimeBarState extends State<TimeBar> {
  bool _focused = false;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) return widget.onSeek(event, 1);
    if (key == LogicalKeyboardKey.arrowLeft) return widget.onSeek(event, -1);
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
      widget.onPlay();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      widget.onDown();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  double _share(Duration d) => widget.length <= Duration.zero
      ? 0
      : (d.inMilliseconds / widget.length.inMilliseconds).clamp(0, 1).toDouble();

  @override
  Widget build(BuildContext context) {
    final strong = _focused || widget.seeking;
    final at = _share(widget.at);
    const times = TextStyle(fontSize: 14, fontFeatures: [FontFeature.tabularFigures()]);
    return Focus(
      canRequestFocus: widget.focusable,
      onKeyEvent: _key,
      onFocusChange: (on) => setState(() => _focused = on),
      child: SizedBox(
        height: 44,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(height: 20, child: Text(clock(widget.at), style: times)),
            const SizedBox(width: 14),
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) => TweenAnimationBuilder<double>(
                  // Glides along while jumping
                  tween: Tween(end: at),
                  duration: widget.seeking ? motion(context, 140) : Duration.zero,
                  curve: Curves.easeOut,
                  builder: (_, at, _) => Lit(
                    on: strong,
                    builder: (_, light) {
                      final x = box.maxWidth * at;
                      final thick = 4 + 2 * light, knob = 12 + 6 * light;
                      Widget line(double width, Color color) => Positioned(
                        left: 0,
                        bottom: 10 - thick / 2,
                        width: width,
                        height: thick,
                        child: ColoredBox(color: color),
                      );
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          line(box.maxWidth, Colors.white24),
                          line(box.maxWidth * _share(widget.loaded), Colors.white38),
                          line(x, accent),
                          Positioned(
                            left: x - knob / 2,
                            bottom: 10 - knob / 2,
                            child: Container(
                              width: knob,
                              height: knob,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          if (strong)
                            Positioned(
                              left: (x - 36).clamp(0, box.maxWidth - 72),
                              bottom: 23,
                              width: 72,
                              child: Text(
                                clock(widget.at),
                                textAlign: TextAlign.center,
                                style: times.copyWith(fontWeight: FontWeight.w700, shadows: _shade),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            SizedBox(
              height: 20,
              child: Text(
                widget.length > Duration.zero ? '-${clock(widget.length - widget.at)}' : '',
                style: times,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A round button. Its name shows while it has the focus.
class _Round extends StatefulWidget {
  const _Round(this.icon, this.label, this.onPressed, {super.key, this.focusNode});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  State<_Round> createState() => _RoundState();
}

class _RoundState extends State<_Round> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Lit(
    on: _focused,
    builder: (_, light) => SizedBox(
      width: 64,
      height: 66,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          InkWell(
            focusNode: widget.focusNode,
            focusColor: Colors.transparent,
            customBorder: const CircleBorder(),
            onFocusChange: (on) => setState(() => _focused = on),
            onTap: widget.onPressed,
            child: Transform.scale(
              scale: 1 + 0.1 * light,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Color.lerp(Colors.white12, Colors.white, light),
                  shape: BoxShape.circle,
                ),
                child: Icon(widget.icon, color: inkOn(light), size: 26),
              ),
            ),
          ),
          if (_focused)
            Positioned(
              top: 50,
              left: -40,
              right: -40,
              child: Opacity(
                opacity: light,
                child: Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    shadows: _shade,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// What is being watched, after a pause of some seconds.
class PausedView extends StatelessWidget {
  const PausedView(this.about, {super.key, required this.left});

  final About about;
  final Duration left;

  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xB3000000),
    padding: const EdgeInsets.symmetric(horizontal: 48),
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('You are watching', style: TextStyle(fontSize: 14, color: Colors.white70)),
          const SizedBox(height: 10),
          _Name(about, height: 72),
          if (about.label.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(about.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          ],
          if (about.overview.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              about.overview,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, height: 1.4),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Paused · ${clock(left)} left',
            style: const TextStyle(fontSize: 14, color: Colors.white70),
          ),
        ],
      ),
    ),
  );
}

/// Offered near the end. OK plays it, Back stays.
class NextCard extends StatelessWidget {
  const NextCard(this.next, {super.key, required this.left});

  final About next;
  final Duration left;

  @override
  Widget build(BuildContext context) => Container(
    width: 330,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xF2101419),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Next in ${clock(left)}', style: const TextStyle(fontSize: 13, color: Colors.white70)),
        const SizedBox(height: 8),
        Row(
          children: [
            if (next.picture.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: _Still(next.picture, width: 112),
              ),
            Expanded(
              child: Text(
                next.label.isEmpty ? next.title : next.label,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Row(
          children: [
            OkHint('Play now'),
            SizedBox(width: 12),
            Text('Back: stay here', style: TextStyle(fontSize: 13, color: Colors.white70)),
          ],
        ),
      ],
    ),
  );
}

/// Looks like a button with the focus: OK does it.
class OkHint extends StatelessWidget {
  const OkHint(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 9, 16, 9),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.skip_next, size: 20, color: Colors.black),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black),
        ),
      ],
    ),
  );
}

class _Still extends StatelessWidget {
  const _Still(this.url, {required this.width});

  final String url;
  final double width;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: SizedBox(
      width: width,
      height: width * 9 / 16,
      child: url.isEmpty
          ? const ColoredBox(color: Color(0xFF2A333F), child: Icon(Icons.movie, size: 24))
          : Image(
              image: ResizeImage(SavedPicture(url), width: (width * 2).round()),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF2A333F)),
            ),
    ),
  );
}

/// A panel on the right. The video goes on beside it, and Back closes it.
Future<T?> showSide<T>(BuildContext context, String title, WidgetBuilder content) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x55000000),
      transitionDuration: motion(context, 260),
      transitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0.44, 0), end: Offset.zero).animate(
          CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        ),
        child: child,
      ),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: const Color(0xF2101419),
          child: SizedBox(
            width: 420,
            height: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 27, 24, 10),
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                ),
                Expanded(child: Builder(builder: content)),
              ],
            ),
          ),
        ),
      ),
    );

/// The episodes, starting at the one that plays. Gives the index of the chosen one.
Future<int?> chooseEpisode(
  BuildContext context,
  List<About> videos,
  int playing,
  double? Function(int index) progress,
) {
  const height = 88.0;
  final scroll = ScrollController(initialScrollOffset: height * (playing - 1).clamp(0, 9999));
  return showSide<int>(
    context,
    'Episodes',
    (context) => ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 27),
      itemExtent: height,
      itemCount: videos.length,
      itemBuilder: (context, i) => _EpisodeRow(
        videos[i],
        playing: i == playing,
        progress: progress(i),
        onPressed: () => Navigator.pop(context, i),
      ),
    ),
  );
}

class _EpisodeRow extends StatefulWidget {
  const _EpisodeRow(
    this.about, {
    required this.playing,
    required this.progress,
    required this.onPressed,
  });

  final About about;
  final bool playing;
  final double? progress;
  final VoidCallback onPressed;

  @override
  State<_EpisodeRow> createState() => _EpisodeRowState();
}

class _EpisodeRowState extends State<_EpisodeRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.about;
    final note = widget.playing
        ? 'Playing now'
        : widget.progress == 1
        ? 'Watched'
        : a.overview;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        autofocus: widget.playing,
        focusColor: Colors.transparent,
        onFocusChange: (on) => setState(() => _focused = on),
        onTap: widget.onPressed,
        child: Lit(
          on: _focused,
          builder: (_, light) {
            final ink = inkOn(light);
            return Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: light),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Stack(
                    children: [
                      _Still(a.picture, width: 120),
                      if (widget.progress case final p?)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(value: p, minHeight: 3),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.label.isEmpty ? a.title : a.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
                        ),
                        if (note.isNotEmpty)
                          Text(
                            note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.7)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
