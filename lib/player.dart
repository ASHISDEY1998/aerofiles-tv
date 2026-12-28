import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'controls.dart';
import 'dialogs.dart';
import 'files.dart';
import 'main.dart';
import 'motion.dart';
import 'server.dart';
import 'status.dart';
import 'stills.dart';
import 'store.dart';
import 'tuning.dart';

enum _Repeat { off, one, all }

/// Plays [videos] one after another, starting with [first].
///
/// OK pauses, left and right jump, up or down opens the buttons, Back closes. While "Skip intro"
/// or the next video is offered, OK takes the offer.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.store,
    required this.files,
    required this.videos,
    required this.first,
    this.about,
    this.live = false,
  });

  final Store store;
  final Files files;
  final List<Entry> videos;
  final Entry first;

  /// Names and pictures from the catalogue.
  final About Function(Entry video)? about;

  /// Cameras: there is no end and nothing to jump to. Left and right change the camera.
  final bool live;

  @visibleForTesting
  static Player Function(PlayerConfiguration configuration) newPlayer = (c) =>
      Player(configuration: c);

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
  Timer? _hide, _jump, _save, _reports, _pulse;

  /// The video that the player's position and length belong to. Null while the next one opens.
  Entry? _loaded;
  int _opened = 0; // Counts, so that only the last of several quick choices goes on
  Duration? _target;
  Duration _from = Duration.zero; // Where a jump started
  int _repeats = 0; // How long an arrow is held
  IconData? _icon; // Shown for a moment on play and pause
  int _second = -1;
  List<Chapter> _chapters = const [];
  bool _stay = false; // The next video was turned down
  bool _resting = false; // Paused for a while: shows what this is
  bool _soundSet = false, _subtitlesSet = false; // The remembered languages were applied
  double _delay = 0; // Of the subtitles, in seconds

  /// The TV's video chip cannot decode this video, so mpv decodes and draws it.
  late bool _software = _wantsSoftware;
  Timer? _check;
  List<int>? _rect;
  bool _info = true; // Title and time
  bool _buttons = false;

  /// Openings that were skipped by themselves: who goes back into one wants to see it.
  final _skipped = <Duration>{};
  _Repeat _repeat = _Repeat.off;
  Timer? _sleep;
  DateTime? _sleepAt;
  bool _sleepAfter = false; // Stops at the end of this video

  /// What the TV was asked to show. Some TVs do it, but go on naming the usual one.
  ScreenMode? _mode;

  bool _gone = false;
  String _problem = '';

  late final _gauges = PlayerGauges.of(widget.store, fromServer: widget.files is Server);

  Entry get _now => widget.videos[_index];
  int? get _next {
    if (_index + 1 < widget.videos.length) return _index + 1;
    return _repeat == _Repeat.all ? 0 : null;
  }

  Store get _store => widget.store;
  bool get _wantsSoftware => !widget.live && _store.tune(Tune.decoder) == 1;
  About _about(Entry v) => widget.about?.call(v) ?? About.file(v);

  (String, Duration)? get _opening =>
      _target != null ? null : openingAt(_chapters, _player.state.position, _player.state.duration);

  bool get _offersNext {
    final s = _player.state;
    final from = nextFrom(_chapters, s.duration);
    return !widget.live &&
        _loaded != null &&
        _next != null &&
        _next != _index &&
        _repeat != _Repeat.one &&
        !_sleepAfter &&
        !_stay &&
        _target == null &&
        from != null &&
        s.position >= from;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = PlayerScreen.newPlayer(
      const PlayerConfiguration(
        title: 'AeroFiles TV',
        logLevel: _diagnose ? MPVLogLevel.v : MPVLogLevel.warn,
        bufferSize: 32 << 20, // Kept twice, ahead and behind: 64 MB of a 2 GB TV
      ),
    );
    final s = _player.stream;
    _subs.addAll([
      s.playing.listen((on) {
        channel.invokeMethod('audioFocus', on).ignore();
        channel.invokeMethod('videoAwake', on).ignore(); // Paused, the TV may go to sleep
        _resting = false;
        _show();
      }),
      s.buffering.listen((_) => _refresh()),
      s.position.listen((at) {
        if (at.inSeconds == _second) return; // Drawing more often costs frames
        _second = at.inSeconds;
        _skipIntro();
        if (_info || _chapters.isNotEmpty || _offersNext) _refresh();
      }),
      s.duration.listen((length) {
        if (length <= Duration.zero) return;
        _readChapters(_now);
        _matchScreen().ignore();
      }),
      s.videoParams.listen((_) => _refresh()),
      s.tracks.listen((_) {
        _useLanguages();
        _refresh();
      }),
      s.subtitle.listen((_) => _refresh()),
      s.completed.listen((done) {
        if (done) _finished();
      }),
      s.error.listen((e) {
        debugPrint('player: $e');
        // Only what leaves nothing to watch: a damaged frame or sound packet does not
        if (e.startsWith('Failed to open') || e.contains('Failed to recognize file format')) {
          _problem = widget.live
              ? 'The live picture could not be opened.'
              : 'This video could not be played.';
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
      if (widget.live) ...{
        // Home Assistant first has to wake the camera
        'network-timeout': '30',
        'demuxer-lavf-o':
            'allowed_extensions=ALL,protocol_whitelist=[file,http,https,tcp,tls,crypto,data]',
      } else ...{
        'demuxer-lavf-o': 'scan_all_pmts=1,correct_ts_overflow=1',
        'force-seekable': 'yes',
        'cache-secs': '60',
        'volume-max': '${volumes.last}',
        'volume': '${volumes[_store.tune(Tune.boost)]}',
        'audio-spdif': _spdif,
        'audio-delay': '${_store.audioDelay / 1000}',
      },
    });
    await _shapeSoftware();
    if (_rate != 1) await _player.setRate(_rate);
    await channel.invokeMethod('videoOpen');
    await _firstSurface.future.timeout(const Duration(seconds: 5));
  }

  dynamic get _native => _player.platform;

  String get _spdif => _store.tune(Tune.passthrough) == 1 ? 'ac3,eac3,dts' : '';

  /// Where the TV's video chip draws, [_place] gives the picture its shape. mpv would do it twice.
  Future<void> _shapeSoftware() =>
      _set(mpvShape(_software && !widget.live ? _store.tune(Tune.shape) : 0));

  Future<void> _decodeWith({required bool software}) async {
    if (_software == software) return;
    _software = software;
    _rect = null;
    await _shapeSoftware();
    await _useSurface(_surface);
  }

  Future<(ScreenMode, List<ScreenMode>)?> _screenModes() async {
    final read = await channel.invokeListMethod<List<Object?>>('screenModes');
    if (read == null || read.isEmpty) return null;
    final all = [
      for (final m in read)
        ScreenMode(m[0]! as int, m[1]! as int, m[2]! as int, (m[3]! as num).toDouble()),
    ];
    return (_mode ?? all.first, all.sublist(1));
  }

  /// Lets the TV show as many pictures a second as the video has, or a multiple of it.
  Future<void> _matchScreen() async {
    if (widget.live) return;
    if (_store.tune(Tune.refresh) == 0) return _usualScreen();
    final video = _now;
    final read = await _native.getProperty('container-fps', waitForInitialization: false) as String;
    final modes = await _screenModes();
    if (_gone || _now != video || modes == null) return;
    final mode = modeFor(double.tryParse(read) ?? 0, modes.$1, modes.$2);
    if (mode == null) return;
    debugPrint('player: $read pictures a second, the TV goes to ${mode.rate}');
    _mode = mode;
    await channel.invokeMethod('screenMode', mode.id);
  }

  Future<void> _usualScreen() async {
    if (_mode == null) return;
    _mode = null;
    await channel.invokeMethod('screenMode', 0);
  }

  void _skipIntro() {
    if (_store.tune(Tune.intros) == 0 || _loaded == null) return;
    final end = _opening?.$2;
    if (end == null || !_skipped.add(end)) return;
    _player.seek(end);
  }

  Future<void> _set(Map<String, String> settings) async {
    for (final e in settings.entries) {
      await _native.setProperty(e.key, e.value, waitForInitialization: false);
    }
  }

  int _surface = 0;

  /// There is one screen area: the next video waits until the last one has left it.
  static Future<void>? _closing;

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
      await _decodeWith(software: true);
      _refresh();
    });
  }

  Future<void> _open() async {
    final video = _now, opened = ++_opened;
    bool late() => _gone || opened != _opened;
    _loaded = null;
    _problem = '';
    _target = null;
    _chapters = const [];
    _stay = _resting = _soundSet = _subtitlesSet = false;
    _skipped.clear();
    _jump?.cancel();
    _show();
    try {
      await _ready;
      final address = await widget.files.open(video.path);
      if (late()) return;
      await VideoStill.pause();
      if (late()) return;
      // Each video gets its try with the video chip
      await _decodeWith(software: _wantsSoftware);
      if (late()) return;
      await _player.open(Media(address, start: widget.store.progress[video.path]?.position));
      if (late()) return;
      _loaded = video;
      _checkPicture();
      if (_delay != 0) _setDelay(0); // It belonged to the last file
      await _addSubtitles(video);
    } catch (e) {
      if (late()) return;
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

  Future<void> _readChapters(Entry video) async {
    Future<String> get(String name) async =>
        await _native.getProperty('chapter-list/$name', waitForInitialization: false) as String;
    final found = <Chapter>[];
    final count = int.tryParse(await get('count')) ?? 0;
    for (var i = 0; i < count && i < 100; i++) {
      final start = double.tryParse(await get('$i/time')) ?? 0;
      found.add(Chapter(await get('$i/title'), Duration(milliseconds: (start * 1000).round())));
    }
    if (_gone || _now != video) return;
    _chapters = found;
    _refresh();
  }

  static List<T> _real<T>(List<T> tracks, String Function(T) id) => [
    for (final t in tracks)
      if (id(t) != 'auto' && id(t) != 'no') t,
  ];

  List<AudioTrack> get _sounds => _real(_player.state.tracks.audio, (t) => t.id);
  List<SubtitleTrack> get _subtitles => _real(_player.state.tracks.subtitle, (t) => t.id);

  String _language(String? language, String? title) => trackLanguage(language, title, _now.title);

  /// The languages chosen last time, where this video has them.
  void _useLanguages() {
    if (_gone) return;
    final sound = widget.store.soundLanguage, subtitles = widget.store.subtitleLanguage;
    if (!_soundSet && sound.isNotEmpty) {
      for (final t in _sounds) {
        if (_language(t.language, t.title) != sound) continue;
        _soundSet = true;
        _player.setAudioTrack(t).ignore();
        break;
      }
    }
    if (!_subtitlesSet && subtitles == 'off' && _subtitles.isNotEmpty) {
      _subtitlesSet = true; // mpv turns some on by itself
      _player.setSubtitleTrack(SubtitleTrack.no()).ignore();
    } else if (!_subtitlesSet && subtitles.isNotEmpty) {
      for (final t in _subtitles) {
        if (_language(t.language, t.title) != subtitles) continue;
        _subtitlesSet = true;
        _player.setSubtitleTrack(t).ignore();
        break;
      }
    }
  }

  void _setDelay(double seconds) {
    _delay = seconds;
    _set({'sub-delay': seconds.toStringAsFixed(1)}).ignore();
  }

  void _remember() {
    final video = _loaded;
    if (widget.live) return;
    if (video == null || _target != null || _player.state.position == Duration.zero) return;
    widget.store.saveProgress(video.path, _player.state.position, _player.state.duration).ignore();
  }

  void _finished() {
    if (_loaded == null) return; // The end of the one before
    if (widget.live) {
      _problem = 'The live picture stopped.';
      return _show();
    }
    // A lost connection also ends a video, but not near its end
    final s = _player.state;
    if (s.duration > Duration.zero && s.position < s.duration * 0.95) {
      _remember();
      _problem = 'The connection to the video was lost.';
      return _show();
    }
    _remember();
    if (!mounted) return;
    _closePanels();
    final next = _repeat == _Repeat.one ? _index : _next;
    if (next != null && !_sleepAfter && (!_stay || _repeat == _Repeat.one)) {
      _index = next;
      _open();
    } else {
      Navigator.pop(context);
    }
  }

  /// An open choice of subtitles, speed or episodes.
  void _closePanels() {
    final me = ModalRoute.of(context);
    Navigator.popUntil(context, (route) => route == me);
  }

  void _skip(int by) {
    var next = _index + by;
    if (_repeat == _Repeat.all) next %= widget.videos.length;
    if (next < 0 || next >= widget.videos.length) return;
    _remember();
    _index = next;
    _open();
  }

  /// Presses in quick succession add up to one jump.
  void _seek(int seconds) {
    final length = _player.state.duration;
    if (widget.live || _loaded == null || length <= Duration.zero) return;
    if (_target == null) _from = _player.state.position;
    var to = (_target ?? _from) + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (to > length - const Duration(seconds: 2)) to = length - const Duration(seconds: 2);
    _target = to;
    _show();
    _jump?.cancel();
    _jump = Timer(const Duration(milliseconds: 400), () async {
      await _player.seek(to);
      if (_target == to) _target = null;
      _refresh();
    });
  }

  KeyEventResult _arrow(KeyEvent event, int direction) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    _repeats = event is KeyRepeatEvent ? _repeats + 1 : 0;
    _seek(direction * seekStep(_repeats, jumps[_store.tune(Tune.jump)]));
    return KeyEventResult.handled;
  }

  void _playOrPause() {
    _icon = _player.state.playing ? Icons.pause : Icons.play_arrow;
    _pulse?.cancel();
    _pulse = Timer(const Duration(milliseconds: 700), () {
      _icon = null;
      _refresh();
    });
    _player.playOrPause();
  }

  void _restart() {
    _target = null;
    _jump?.cancel();
    _player.seek(Duration.zero);
    _player.play();
    _close();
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
      if (_problem.isNotEmpty || ModalRoute.of(context)?.isCurrent != true) return;
      _resting = !widget.live && !_player.state.playing && _player.state.duration > Duration.zero;
      if (_player.state.playing || _resting) _close();
    });
  }

  void _close() {
    if (!mounted) return;
    setState(() => _info = _buttons = false);
    _screen.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_gone || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final held = event is KeyRepeatEvent;
    final ok = key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    _resting = false;
    if (widget.live) {
      final by = switch (key) {
        LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.mediaTrackNext => 1,
        LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.mediaTrackPrevious => -1,
        _ => 0,
      };
      if (by == 0 && !ok) return KeyEventResult.ignored;
      if (held) return KeyEventResult.handled;
      if (by != 0) {
        _skip(by);
      } else {
        _problem.isEmpty ? _show() : _open();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (!held) _playOrPause();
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
      return _arrow(event, 1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      return _arrow(event, -1);
    } else if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _show(buttons: true);
    } else if (ok) {
      if (held) return KeyEventResult.handled;
      if (_problem.isNotEmpty) {
        _open();
      } else if (_opening case (_, final end)?) {
        _from = _player.state.position;
        _player.seek(end);
      } else if (_offersNext) {
        _skip(1);
      } else {
        _playOrPause();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Panels stay open while something is tried out: the video goes on beside them.
  Future<void> _side(String title, List<Widget> Function(VoidCallback changed) rows) async {
    await showSide<void>(
      context,
      title,
      (_) => StatefulBuilder(
        builder: (_, set) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 27),
          child: ListView(children: rows(() => set(() {}))),
        ),
      ),
    );
    _show();
  }

  static Widget _option(String name, bool on, VoidCallback choose, {bool autofocus = false}) =>
      TvRow(
        icon: on ? Icons.radio_button_checked : Icons.radio_button_off,
        title: name,
        autofocus: autofocus,
        onPressed: choose,
      );

  static Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
    child: Text(text, style: const TextStyle(fontSize: 14, color: Colors.white70)),
  );

  Future<void> _chooseSound() async {
    final sounds = _sounds, subtitles = _subtitles;
    // What mpv plays: it may have picked a track by itself
    var sound = await _native.getProperty('aid', waitForInitialization: false) as String;
    var subtitle = await _native.getProperty('sid', waitForInitialization: false) as String;
    if (!mounted || _gone) return;
    if (!subtitles.any((t) => t.id == subtitle)) subtitle = 'no';
    String name(String id, String? title, String? language) =>
        trackName(id, title, _language(language, title));
    await _side(
      'Sound and subtitles',
      (changed) => [
        _heading('Sound'),
        for (final t in sounds)
          _option(name(t.id, t.title, t.language), t.id == sound, autofocus: t.id == sound, () {
            _soundSet = true;
            _player.setAudioTrack(t);
            widget.store.setSoundLanguage(_language(t.language, t.title));
            sound = t.id;
            changed();
          }),
        _heading('Subtitles'),
        _option('Off', subtitle == 'no', autofocus: !sounds.any((t) => t.id == sound), () {
          _subtitlesSet = true;
          _player.setSubtitleTrack(SubtitleTrack.no());
          widget.store.setSubtitleLanguage('off');
          subtitle = 'no';
          changed();
        }),
        for (final t in subtitles)
          _option(name(t.id, t.title, t.language), t.id == subtitle, () {
            _subtitlesSet = true;
            _player.setSubtitleTrack(t);
            widget.store.setSubtitleLanguage(_language(t.language, t.title));
            subtitle = t.id;
            changed();
          }),
        if (subtitles.isNotEmpty) ...[
          _heading('How subtitles look'),
          for (final t in const [
            Tune.subtitleSize,
            Tune.subtitleColor,
            Tune.subtitleBack,
            Tune.subtitlePlace,
          ])
            _tuneRow(t, changed),
          _heading('Subtitle timing'),
          for (final (label, by) in [('Show earlier', -0.5), ('Show later', 0.5)])
            TvRow(
              icon: by < 0 ? Icons.remove : Icons.add,
              title: label,
              detail: _delay == 0 ? '' : '${_delay > 0 ? '+' : ''}$_delay s',
              onPressed: () {
                _setDelay(_delay + by);
                changed();
              },
            ),
        ],
        _heading('Sound timing and volume, for all videos'),
        for (final (label, by) in [('Sound earlier', -delayStep), ('Sound later', delayStep)])
          TvRow(
            icon: by < 0 ? Icons.remove : Icons.add,
            title: label,
            detail: _store.audioDelay == 0 ? '' : delayText(_store.audioDelay),
            onPressed: () {
              _store.setAudioDelay(_store.audioDelay + by);
              _set({'audio-delay': '${_store.audioDelay / 1000}'}).ignore();
              changed();
            },
          ),
        _tuneRow(Tune.boost, changed),
        _tuneRow(Tune.passthrough, changed),
      ],
    );
  }

  /// OK takes the next choice, and the video shows at once what it does.
  Widget _tuneRow(Tune t, VoidCallback changed) => TvRow(
    icon: t.icon,
    title: t.title,
    detail: t.names[_store.tune(t)],
    onPressed: () {
      _useTune(t, (_store.tune(t) + 1) % t.names.length);
      changed();
    },
  );

  void _useTune(Tune t, int choice) {
    _store.setTune(t, choice);
    switch (t) {
      case Tune.shape:
        _shapeSoftware().ignore();
      case Tune.refresh:
        _matchScreen().ignore();
      case Tune.decoder:
        _decodeWith(software: choice == 1).then((_) => _checkPicture()).ignore();
      case Tune.boost:
        _set({'volume': '${volumes[choice]}'}).ignore();
      case Tune.passthrough:
        _changeSoundOutput().ignore();
      default:
    }
    _refresh();
  }

  /// mpv chooses the way to the soundbar only when a track starts.
  Future<void> _changeSoundOutput() async {
    final track = await _native.getProperty('aid', waitForInitialization: false) as String;
    await _set({'aid': 'no', 'audio-spdif': _spdif});
    await _set({'aid': track});
  }

  void _choosePicture() => _side(
    'Picture',
    (changed) => [
      for (final (i, name) in Tune.shape.names.indexed)
        _option(name, _store.tune(Tune.shape) == i, autofocus: _store.tune(Tune.shape) == i, () {
          _useTune(Tune.shape, i);
          changed();
        }),
      _heading('For all videos'),
      _tuneRow(Tune.refresh, changed),
      _tuneRow(Tune.decoder, changed),
    ],
  );

  static const _repeatNames = {
    _Repeat.off: 'Off',
    _Repeat.one: 'This video',
    _Repeat.all: 'All videos here',
  };

  Future<void> _more() => _side(
    'More',
    (changed) => [
      TvRow(
        icon: Icons.bedtime,
        title: 'Sleep timer',
        autofocus: true,
        detail: switch (_sleepAt) {
          _ when _sleepAfter => 'After this video',
          final at? => 'In ${(at.difference(DateTime.now()).inSeconds / 60).ceil()} min',
          _ => 'Off',
        },
        onPressed: () async {
          await _chooseSleep();
          if (mounted && !_gone) changed();
        },
      ),
      TvRow(
        icon: _repeat == _Repeat.one ? Icons.repeat_one : Icons.repeat,
        title: 'Repeat',
        detail: _repeatNames[_repeat]!,
        onPressed: () {
          _repeat = _Repeat.values[(_repeat.index + 1) % _Repeat.values.length];
          _refresh();
          changed();
        },
      ),
      _tuneRow(Tune.intros, changed),
      _tuneRow(Tune.jump, changed),
      TvRow(icon: Icons.info, title: 'Video information', onPressed: _showFacts),
    ],
  );

  /// Pauses the video then, and a paused video lets the TV go to sleep.
  Future<void> _chooseSleep() async {
    final chosen = await choose<int>(context, 'Sleep timer', [
      (Icons.close, 'Off', 0),
      (Icons.movie, 'After this video', -1),
      for (final m in const [15, 30, 45, 60, 90, 120]) (Icons.bedtime, '$m minutes', m),
    ], text: 'The video pauses and keeps its place.');
    if (chosen == null || _gone) return;
    _sleep?.cancel();
    _sleepAfter = chosen == -1;
    _sleepAt = null;
    if (chosen <= 0) return;
    final time = Duration(minutes: chosen);
    _sleepAt = DateTime.now().add(time);
    _sleep = Timer(time, () {
      _sleepAt = null;
      _player.pause();
      _remember();
      _show();
    });
  }

  Future<void> _showFacts() async {
    final read = {
      for (final name in factNames)
        name: await _native.getProperty(name, waitForInitialization: false) as String,
    };
    if (!mounted || _gone) return;
    await showSide<void>(
      context,
      'Video information',
      (_) => Focus(
        autofocus: true,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 27),
          children: [
            Text(_now.name, style: const TextStyle(fontSize: 14, color: Colors.white70)),
            for (final (name, value) in videoFacts(read))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: Text(name, style: const TextStyle(color: Colors.white70)),
                    ),
                    Expanded(child: Text(value)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _chooseSpeed() => _side(
    'Speed',
    (changed) => [
      for (final rate in speeds)
        _option(rate == 1 ? 'Normal' : '${rate}x', _rate == rate, autofocus: _rate == rate, () {
          _rate = rate;
          _player.setRate(rate);
          changed();
        }),
    ],
  );

  late double _rate = widget.live ? 1 : speeds[_store.tune(Tune.speed)];

  Future<void> _chooseEpisode() async {
    final chosen = await chooseEpisode(
      context,
      [for (final v in widget.videos) _about(v)],
      _index,
      (i) {
        final path = widget.videos[i].path;
        return widget.store.progress[path]?.fraction ??
            (widget.store.watched.contains(path) ? 1 : null);
      },
    );
    if (!mounted) return;
    if (chosen != null && chosen != _index) return _skip(chosen - _index);
    _show();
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
    final rect = _software
        ? [0, 0, view.width.round(), view.height.round()] // mpv fits the picture in itself
        : placeVideo(view, Size(w, h), widget.live ? 0 : _store.tune(Tune.shape));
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
    _closePanels();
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
    VideoStill.resume();
    WidgetsBinding.instance.removeObserver(this);
    for (final t in [_hide, _jump, _save, _reports, _check, _pulse, _sleep]) {
      t?.cancel();
    }
    for (final s in _subs) {
      s.cancel();
    }
    channel.setMethodCallHandler(null);
    if (!_firstSurface.isCompleted) _firstSurface.complete(); // Nobody waits for it any more
    channel.invokeMethod('audioFocus', false).ignore();
    final closing = _closing = _letGo().catchError((_) {});
    closing.whenComplete(() {
      if (identical(_closing, closing)) _closing = null;
    });
  }

  /// mpv lets go of the screen before the screen area goes away.
  Future<void> _letGo() async {
    try {
      await _ready.catchError((_) {});
      await _changing;
      await _set({'vid': 'no', 'vo': 'null', 'wid': '0'});
    } finally {
      await _usualScreen().catchError((_) {});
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
      'volume',
      'speed',
      'audio-delay',
      'audio-spdif',
      'audio-out-params/format',
      'container-fps',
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
    final jump = _target == null ? 0 : (at - _from).inSeconds;
    final opening = _opening;
    final offersNext = opening == null && _offersNext;
    final place = _store.tune(Tune.subtitlePlace);
    final buttons = _buttons; // Not read later: the controls leave as they were
    final quiet = !_buttons && !_resting && _problem.isEmpty;
    return PopScope(
      canPop: !_buttons && !offersNext,
      onPopInvokedWithResult: (left, _) {
        // Now, not after the page has faded: the page below looks for the position, and the next
        // video may be opened by then
        if (left) return _end();
        if (!_buttons) _stay = true;
        _close();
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
              if (!_resting && s.subtitle.any((line) => line.isNotEmpty))
                Align(
                  alignment: place == 2 ? Alignment.topCenter : Alignment.bottomCenter,
                  child: AnimatedPadding(
                    duration: motion(context, 200),
                    curve: Curves.easeOutCubic,
                    padding: place == 2
                        ? EdgeInsets.fromLTRB(80, _info ? 110 : 36, 80, 0)
                        : EdgeInsets.fromLTRB(
                            80,
                            0,
                            80,
                            math.max(place == 1 ? 100 : 0, _buttons ? 160 : (_info ? 90 : 36)),
                          ),
                    child: Text(
                      s.subtitle.where((line) => line.isNotEmpty).join('\n'),
                      textAlign: TextAlign.center,
                      style: subtitleStyle(
                        size: _store.tune(Tune.subtitleSize),
                        color: _store.tune(Tune.subtitleColor),
                        back: _store.tune(Tune.subtitleBack),
                      ),
                    ),
                  ),
                ),
              if (_resting)
                Arrive(ms: 450, child: PausedView(_about(_now), left: s.duration - s.position)),
              if (_problem.isNotEmpty)
                Center(
                  child: Text(
                    '$_problem\nPress OK to try again.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20),
                  ),
                )
              else if (jump != 0)
                Align(
                  alignment: Alignment(jump > 0 ? 0.6 : -0.6, 0),
                  child: Text(
                    '${jump > 0 ? '+' : '-'}${jump.abs() < 60 ? '${jump.abs()} s' : clock(Duration(seconds: jump.abs()))}',
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      shadows: [Shadow(blurRadius: 6)],
                    ),
                  ),
                )
              else if (s.buffering)
                const Center(child: CircularProgressIndicator())
              else if (_icon != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: Icon(_icon, size: 48),
                  ),
                ),
              Presence(
                shown: _info,
                builder: (inside) => widget.live
                    ? _LiveTitle(_now.title, widget.videos.length)
                    : Controls(
                        inside: inside,
                        about: _about(_now),
                        at: at,
                        length: s.duration,
                        loaded: s.buffer,
                        playing: s.playing,
                        speed: _rate,
                        now: DateTime.now(),
                        buttons: buttons,
                        seeking: _target != null,
                        playNode: _playButton,
                        onPlay: _playOrPause,
                        onSeek: _arrow,
                        onRestart: _restart,
                        onPrevious: _index > 0 || (_repeat == _Repeat.all && _next != _index)
                            ? () => _skip(-1)
                            : null,
                        onNext: _next != null && _next != _index ? () => _skip(1) : null,
                        onEpisodes: widget.videos.length > 1 ? _chooseEpisode : null,
                        onSound: _chooseSound,
                        onSpeed: _chooseSpeed,
                        onPicture: _choosePicture,
                        onMore: _more,
                      ),
              ),
              if (_gauges case final gauges?)
                AnimatedPositioned(
                  duration: motion(context, 240),
                  curve: Curves.easeOutCubic,
                  right: 48,
                  top: _info ? 76 : 24, // Below the clock
                  child: gauges,
                ),
              if (quiet && (opening != null || offersNext))
                Positioned(
                  right: 48,
                  bottom: _info ? 96 : 40,
                  child: Arrive(
                    key: ValueKey(opening == null),
                    from: const Offset(40, 0),
                    ms: 320,
                    child: opening != null
                        ? OkHint(opening.$1)
                        : NextCard(
                            _about(widget.videos[_next!]),
                            left: (s.duration - s.position) * (1 / _rate),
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

/// Which camera this is.
class _LiveTitle extends StatelessWidget {
  const _LiveTitle(this.name, this.cameras);

  final String name;
  final int cameras;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(48, 27, 48, 40),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFD32F2F),
              borderRadius: BorderRadius.circular(4),
            ),
            child: const Text('LIVE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          if (cameras > 1)
            const Text(
              'Left or right for the other cameras',
              style: TextStyle(fontSize: 14, color: Colors.white70),
            ),
        ],
      ),
    ),
  );
}
