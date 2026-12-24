import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'files.dart';
import 'library.dart';
import 'main.dart';
import 'server.dart';
import 'store.dart';

String clock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final rest = '${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  return d.inHours > 0 ? '${d.inHours}:$rest' : rest;
}

/// `Show A · S1 E2 · The Reply` or `The Film`.
String videoTitle(Entry video) {
  final e = readEpisode(video);
  if (e == null) return readName(video.title).$1;
  return e.show.isEmpty ? episodeLabel(video) : '${e.show} · ${episodeLabel(video)}';
}

/// `S1 E2 · The Reply`, as far as the file name tells.
String episodeLabel(Entry video) {
  final e = readEpisode(video);
  if (e == null) return video.title;
  final number = '${e.season == null ? '' : 'S${e.season} '}E${e.number}';
  return e.title.isEmpty ? number : '$number · ${e.title}';
}

/// Plays [videos] one after another, starting with [first].
///
/// OK pauses, left and right jump, up or down opens the buttons, Back closes.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.store,
    required this.files,
    required this.videos,
    required this.first,
  });

  final Store store;
  final Files files;
  final List<Entry> videos;
  final Entry first;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  late final Player _player;
  late final Future<void> _ready;
  final _firstSurface = Completer<void>();
  late int _index = math.max(0, widget.videos.indexOf(widget.first));
  final _subs = <StreamSubscription<dynamic>>[];
  final _screen = FocusNode(skipTraversal: true); // Or the arrows land on it, between two buttons
  final _playButton = FocusNode();
  static const _diagnose = bool.fromEnvironment('DIAG');
  Timer? _hide, _jump, _save, _reports;
  Duration? _target;

  /// The TV's video chip cannot decode this video, so mpv decodes and draws it.
  bool _software = false;
  Timer? _check;
  List<int>? _rect;
  bool _info = true; // Title and time
  bool _buttons = false;
  bool _fill = false;
  bool _gone = false;
  String _problem = '';

  Entry get _now => widget.videos[_index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'AeroFiles TV',
        logLevel: _diagnose ? MPVLogLevel.v : MPVLogLevel.warn,
        bufferSize: 32 << 20, // Kept twice, ahead and behind: 64 MB of a 2 GB TV
      ),
    );
    final s = _player.stream;
    _subs.addAll([
      s.playing.listen((on) {
        channel.invokeMethod('audioFocus', on).ignore();
        _show();
      }),
      s.buffering.listen((_) => _refresh()),
      s.position.listen((_) {
        if (_info) _refresh();
      }),
      s.videoParams.listen((_) => _refresh()),
      s.tracks.listen((_) => _refresh()),
      s.subtitle.listen((_) => _refresh()),
      s.completed.listen((done) {
        if (done) _finished();
      }),
      s.error.listen((e) {
        debugPrint('player: $e');
        // Only what leaves nothing to watch: a damaged frame or sound packet does not
        if (e.startsWith('Failed to open') || e.contains('Failed to recognize file format')) {
          _problem = 'This video could not be played.';
          _show();
        }
      }),
    ]);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'audioFocusLost') await _player.pause();
      if (call.method == 'videoSurface') await _useSurface(call.arguments as int);
    });
    if (_diagnose) {
      _subs.add(s.log.listen((l) => debugPrint('mpv ${l.prefix}: ${l.text}')));
      _reports = Timer.periodic(const Duration(seconds: 2), (_) => _report());
    }
    _save = Timer.periodic(const Duration(seconds: 15), (_) => _remember());
    _ready = _prepare();
    _open();
  }

  /// The same mpv as in AeroFiles, but the TV's video chip draws straight to the screen. Drawing
  /// each frame with the graphics chip, as phones do, is too slow on a TV even at 1080p.
  Future<void> _prepare() async {
    await _closing;
    await _native.waitForPlayerInitialization;
    await _set({
      'hwdec-codecs': 'all',
      'vd-lavc-threads': '4',
      'opengl-es': 'yes',
      'gpu-context': 'android',
      'fbo-format': 'rgba8',
      'ao': 'audiotrack,opensles',
      'audio-channels': 'stereo',
      'demuxer-lavf-o': 'scan_all_pmts=1,correct_ts_overflow=1',
      'force-seekable': 'yes',
      'cache-secs': '60',
    });
    await channel.invokeMethod('videoOpen');
    await _firstSurface.future.timeout(const Duration(seconds: 5));
  }

  dynamic get _native => _player.platform;

  Future<void> _set(Map<String, String> settings) async {
    for (final e in settings.entries) {
      await _native.setProperty(e.key, e.value, waitForInitialization: false);
    }
  }

  int _surface = 0;

  /// There is one screen area: the next video waits until the last one has left it.
  static Future<void> _closing = Future.value();

  Future<void> _changing = Future.value();

  /// Android gave the app a screen area, or took it back ([surface] is 0).
  ///
  /// One change at a time: mpv ends the whole app if it starts drawing without an area.
  Future<void> _useSurface(int surface) {
    _surface = surface;
    return _changing = _changing.then((_) => _changeSurface(surface)).catchError((Object e) {
      debugPrint('surface: $e');
    });
  }

  Future<void> _changeSurface(int surface) async {
    if (_gone || surface != _surface) return; // Closed, or already out of date
    final size = View.of(context).physicalSize;
    // While a video is open, mpv takes "auto" for none
    final tracks = _player.state.tracks.video.where((t) => t.id != 'auto' && t.id != 'no');
    await _set({
      'vid': 'no',
      'vo': 'null',
      'wid': '$surface',
      if (surface != 0) ...{
        'android-surface-size': '${size.width.round()}x${size.height.round()}',
        'hwdec': _software ? 'no' : 'mediacodec',
        'vo': _software ? 'gpu' : 'mediacodec_embed',
        'vid': tracks.isEmpty ? 'auto' : tracks.first.id,
      },
    });
    if (surface == 0) return;
    if (!_firstSurface.isCompleted) return _firstSurface.complete();
    if (_player.state.duration > Duration.zero) await _player.seek(_player.state.position);
  }

  /// A video without a picture after a few seconds needs the software way.
  void _checkPicture() {
    _check?.cancel();
    var waited = 0;
    _check = Timer.periodic(const Duration(seconds: 1), (timer) async {
      final hasVideo = _player.state.tracks.video.any((t) => t.id != 'auto' && t.id != 'no');
      if (!hasVideo || _player.state.buffering || _surface == 0) return;
      final shown = await _native.getProperty('vo-configured', waitForInitialization: false);
      if (!timer.isActive) return;
      if (shown == 'yes') return timer.cancel();
      if (++waited < 3) return;
      timer.cancel();
      if (_software) return;
      debugPrint('player: no picture from the video chip, using software');
      _software = true;
      _rect = null;
      await _useSurface(_surface);
      _refresh();
    });
  }

  Future<void> _open() async {
    final video = _now;
    _problem = '';
    _target = null;
    _show();
    try {
      await _ready;
      await widget.files.start();
      final address = widget.files.address(video.path);
      if (_gone) return;
      if (_software) {
        _software = false; // Each video gets its try with the video chip
        _rect = null;
        await _useSurface(_surface);
      }
      await _player.open(Media(address, start: widget.store.progress[video.path]?.position));
      _checkPicture();
      await _addSubtitles(video);
    } catch (e) {
      _problem = explain(e);
      _show();
    }
  }

  /// `Film.srt` and `Film.en.srt` belong to `Film.mkv`.
  Future<void> _addSubtitles(Entry video) async {
    final cut = video.path.lastIndexOf('/');
    if (cut < 0) return;
    try {
      final items = await widget.files.list(video.path.substring(0, cut));
      for (final s in items) {
        if (s.isFolder || !isSubtitle(s.name)) continue;
        if (s.title != video.title && !s.title.startsWith('${video.title}.')) continue;
        final address = widget.files.address(s.path);
        if (_gone || _now != video) return;
        await _native.command(['sub-add', address, 'auto', s.name]);
      }
    } catch (e) {
      debugPrint('subtitles: $e');
    }
  }

  void _remember() {
    if (_target != null || _player.state.position == Duration.zero) return;
    widget.store.saveProgress(_now.path, _player.state.position, _player.state.duration).ignore();
  }

  void _finished() {
    // A lost connection also ends a video, but not near its end
    final s = _player.state;
    if (s.duration > Duration.zero && s.position < s.duration * 0.95) {
      _remember();
      _problem = 'The connection to the video was lost.';
      return _show();
    }
    _remember();
    if (_index + 1 < widget.videos.length) {
      _index++;
      _open();
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  void _skip(int by) {
    final next = _index + by;
    if (next < 0 || next >= widget.videos.length) return;
    _remember();
    _index = next;
    _open();
  }

  /// Presses in quick succession add up to one jump.
  void _seek(int seconds) {
    final length = _player.state.duration;
    if (length <= Duration.zero) return;
    var to = (_target ?? _player.state.position) + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (to > length - const Duration(seconds: 2)) to = length - const Duration(seconds: 2);
    _target = to;
    _show();
    _jump?.cancel();
    _jump = Timer(const Duration(milliseconds: 400), () async {
      await _player.seek(to);
      if (_target == to) _target = null;
    });
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _show({bool buttons = false}) {
    if (!mounted || _gone) return;
    final opening = buttons && !_buttons;
    setState(() {
      _info = true;
      _buttons = _buttons || buttons;
    });
    if (opening) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _playButton.requestFocus());
    }
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 5), () {
      if (_player.state.playing && _problem.isEmpty) _close();
    });
  }

  void _close() {
    if (!mounted) return;
    setState(() => _info = _buttons = false);
    _screen.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final held = event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (!held) _player.playOrPause();
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      _player.play();
    } else if (key == LogicalKeyboardKey.mediaPause || key == LogicalKeyboardKey.mediaStop) {
      _player.pause();
    } else if (key == LogicalKeyboardKey.mediaFastForward) {
      _seek(30);
    } else if (key == LogicalKeyboardKey.mediaRewind) {
      _seek(-30);
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      if (!held) _skip(1);
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      if (!held) _skip(-1);
    } else if (_buttons) {
      _show(); // The buttons use the arrows and OK themselves
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _seek(held ? 30 : 10);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _seek(held ? -30 : -10);
    } else if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _show(buttons: true);
    } else if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
      if (held) return KeyEventResult.handled;
      _problem.isEmpty ? _player.playOrPause() : _open();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _choose(String title, List<(String, bool, VoidCallback)> options) async {
    _hide?.cancel();
    final chosen = await showDialog<VoidCallback>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 18)),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final (name, on, set) in options)
                TvRow(
                  icon: on ? Icons.radio_button_checked : Icons.radio_button_off,
                  title: name,
                  autofocus: on,
                  onPressed: () => Navigator.pop(context, set),
                ),
            ],
          ),
        ),
      ),
    );
    chosen?.call();
    _show();
  }

  static String _trackName(String id, String? title, String? language) {
    final parts = [title, language].whereType<String>().where((s) => s.isNotEmpty);
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  void _chooseSubtitles() {
    final now = _player.state.track.subtitle;
    final tracks = _player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no');
    _choose('Subtitles', [
      (
        'Off',
        now.id == 'no' || now.id == 'auto',
        () => _player.setSubtitleTrack(SubtitleTrack.no()),
      ),
      for (final t in tracks)
        (_trackName(t.id, t.title, t.language), t == now, () => _player.setSubtitleTrack(t)),
    ]);
  }

  void _chooseAudio() {
    final now = _player.state.track.audio;
    final tracks = _player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    _choose('Sound', [
      for (final (i, t) in tracks.indexed)
        (
          _trackName(t.id, t.title, t.language),
          t == now || (now.id == 'auto' && i == 0),
          () => _player.setAudioTrack(t),
        ),
    ]);
  }

  /// Tells the native layer where the picture goes.
  void _place() {
    if (!mounted || _gone) return;
    final p = _player.state.videoParams;
    final turned = p.rotate == 90 || p.rotate == 270;
    final w = ((turned ? p.dh : p.dw) ?? 0).toDouble();
    final h = ((turned ? p.dw : p.dh) ?? 0).toDouble();
    if (w <= 0 || h <= 0) return;
    final view = View.of(context).physicalSize;
    final x = view.width / w, y = view.height / h;
    final scale = _fill ? math.max(x, y) : math.min(x, y);
    final rect = _software
        ? [0, 0, view.width.round(), view.height.round()] // mpv fits the picture in itself
        : [
            ((view.width - w * scale) / 2).round(),
            ((view.height - h * scale) / 2).round(),
            (w * scale).round(),
            (h * scale).round(),
          ];
    if (listEquals(rect, _rect)) return;
    _rect = rect;
    channel.invokeMethod('videoPlace', rect);
  }

  /// Out of sight (Home, or the TV went to sleep) the video closes and frees its memory;
  /// "Continue watching" takes it up again. mpv cannot be given a second screen area anyway: it
  /// ends the whole app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || !mounted) return;
    _end(); // Now: Flutter removes the screen only when the app is back
    final me = ModalRoute.of(context);
    Navigator.popUntil(context, (route) => route == me); // An open choice of subtitles
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _end();
    _screen.dispose();
    _playButton.dispose();
    super.dispose();
  }

  void _end() {
    if (_gone) return;
    _remember();
    _gone = true;
    WidgetsBinding.instance.removeObserver(this);
    for (final t in [_hide, _jump, _save, _reports, _check]) {
      t?.cancel();
    }
    for (final s in _subs) {
      s.cancel();
    }
    channel.setMethodCallHandler(null);
    channel.invokeMethod('audioFocus', false).ignore();
    _closing = _letGo().catchError((_) {});
  }

  /// mpv lets go of the screen before the screen area goes away.
  Future<void> _letGo() async {
    try {
      await _ready.catchError((_) {});
      await _changing;
      await _set({'vid': 'no', 'vo': 'null', 'wid': '0'});
    } finally {
      await _player.dispose();
      await channel.invokeMethod('videoClose');
    }
  }

  /// With `--dart-define=DIAG=true`: how playback is going, in the system log.
  Future<void> _report() async {
    final parts = <String>[];
    for (final p in [
      'time-pos',
      'hwdec-current',
      'current-vo',
      'vo-configured',
      'video-codec',
      'paused-for-cache', //
      'demuxer-cache-duration',
      'cache-speed',
      'frame-drop-count',
      'decoder-frame-drop-count',
      'avsync',
      'seeking',
    ]) {
      parts.add('$p=${await _native.getProperty(p, waitForInitialization: false)}');
    }
    debugPrint('DIAG ${parts.join(' ')} buffering=${_player.state.buffering}');
  }

  @override
  Widget build(BuildContext context) {
    if (!_gone) WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    final s = _player.state;
    final at = _target ?? s.position;
    return PopScope(
      canPop: !_buttons,
      onPopInvokedWithResult: (left, _) {
        if (!left) _close();
      },
      child: Focus(
        focusNode: _screen,
        autofocus: true,
        onKeyEvent: _key,
        child: Material(
          type: MaterialType.transparency, // The video is behind the app
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (s.subtitle.any((line) => line.isNotEmpty))
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(80, 0, 80, _buttons ? 165 : (_info ? 115 : 36)),
                    child: Text(
                      s.subtitle.where((line) => line.isNotEmpty).join('\n'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 26,
                        height: 1.25,
                        shadows: [
                          Shadow(blurRadius: 3),
                          Shadow(offset: Offset(1.5, 1.5), blurRadius: 2),
                          Shadow(offset: Offset(-1, -1), blurRadius: 2),
                        ],
                      ),
                    ),
                  ),
                ),
              if (s.buffering && _problem.isEmpty) const Center(child: CircularProgressIndicator()),
              if (_problem.isNotEmpty)
                Center(
                  child: Text(
                    '$_problem\nPress OK to try again.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              if (_info)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(48, 40, 48, 27),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xE6000000)],
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          videoTitle(_now),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 20),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Icon(s.playing ? Icons.play_arrow : Icons.pause, size: 22),
                            const SizedBox(width: 10),
                            Text(clock(at)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: LinearProgressIndicator(
                                value: s.duration > Duration.zero
                                    ? (at.inMilliseconds / s.duration.inMilliseconds).clamp(0, 1)
                                    : 0,
                                backgroundColor: Colors.white24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(clock(s.duration)),
                          ],
                        ),
                        if (_buttons) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              _Button(Icons.skip_previous, 'Previous', () => _skip(-1)),
                              _Button(
                                s.playing ? Icons.pause : Icons.play_arrow,
                                s.playing ? 'Pause' : 'Play',
                                _player.playOrPause,
                                focusNode: _playButton,
                              ),
                              _Button(Icons.skip_next, 'Next', () => _skip(1)),
                              const Spacer(),
                              _Button(Icons.subtitles, 'Subtitles', _chooseSubtitles),
                              _Button(Icons.audiotrack, 'Sound', _chooseAudio),
                              _Button(
                                Icons.aspect_ratio,
                                _fill ? 'Whole picture' : 'Fill screen',
                                () {
                                  setState(() => _fill = !_fill);
                                  _set({'panscan': _fill ? '1' : '0'}); // Counts in software mode
                                },
                              ),
                            ],
                          ),
                        ],
                      ],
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

class _Button extends StatelessWidget {
  const _Button(this.icon, this.label, this.onPressed, {this.focusNode});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: TextButton.icon(
      focusNode: focusNode,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      label: Text(label),
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused) ? Colors.black : Colors.white,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused) ? Colors.white : Colors.white10,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
  );
}
