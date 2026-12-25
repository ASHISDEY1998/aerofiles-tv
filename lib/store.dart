import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server.dart';
import 'status.dart';

const channel = MethodChannel('com.aerofiles.tv/native');

/// Where a video was stopped.
class Progress {
  const Progress(this.position, this.length, this.savedAt);

  final Duration position;
  final Duration length;
  final int savedAt;

  double get fraction =>
      length.inSeconds == 0 ? 0 : (position.inSeconds / length.inSeconds).clamp(0, 1).toDouble();
}

/// What the app remembers. The password is encrypted with a key that stays in the TV's keystore.
class Store {
  Store._(this._prefs) {
    final saved = _prefs.getString('progress');
    if (saved == null) return;
    try {
      (jsonDecode(saved) as Map<String, dynamic>).forEach((path, v) {
        progress[path] = Progress(Duration(seconds: v[0]), Duration(seconds: v[1]), v[2]);
      });
    } catch (_) {}
  }

  static Future<Store> open() async => Store._(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;
  final progress = <String, Progress>{};
  late final watched = (_prefs.getStringList('watched') ?? const []).toSet();

  /// Whether this version is a beta itself.
  bool runsBeta = false;

  /// Who installed a beta gets the next one too, until it is turned off.
  bool get beta => _prefs.getBool('beta') ?? runsBeta;
  Future<void> setBeta(bool on) => _prefs.setBool('beta', on);

  /// The languages chosen in the player, as it names them, or empty. Subtitles can be `off`.
  String get soundLanguage => _prefs.getString('sound') ?? '';
  Future<void> setSoundLanguage(String name) => _prefs.setString('sound', name);
  String get subtitleLanguage => _prefs.getString('subtitles') ?? '';
  Future<void> setSubtitleLanguage(String name) => _prefs.setString('subtitles', name);

  /// 0 small, 1 medium, 2 large.
  int get subtitleSize => (_prefs.getInt('subtitleSize') ?? 1).clamp(0, 2);
  Future<void> setSubtitleSize(int size) => _prefs.setInt('subtitleSize', size);

  /// When the server's state is shown over a video, and which parts of it.
  GaugeMode get gauges => GaugeMode.values.asNameMap()[_prefs.getString('gauges')] ?? GaugeMode.off;
  Future<void> setGauges(GaugeMode mode) => _prefs.setString('gauges', mode.name);
  bool shows(Gauge g) =>
      _prefs.getBool('gauge ${g.name}') ?? (g == Gauge.temperature || g == Gauge.cpu);
  Future<void> setShows(Gauge g, bool on) => _prefs.setBool('gauge ${g.name}', on);

  /// The update that was put off, so that it is not offered at every start.
  String? get later => _prefs.getString('later');
  Future<void> setLater(String version) => _prefs.setString('later', version);

  Future<ServerConfig?> server() async {
    final host = _prefs.getString('host') ?? '';
    if (host.isEmpty) return null;
    var password = '';
    final secret = _prefs.getString('password') ?? '';
    if (secret.isNotEmpty) {
      try {
        password = await channel.invokeMethod<String>('reveal', secret) ?? '';
      } catch (_) {} // Asked for again on the server screen
    }
    return ServerConfig(
      host: host,
      folder: _prefs.getString('folder') ?? '',
      user: _prefs.getString('user') ?? '',
      password: password,
    );
  }

  Future<void> saveServer(ServerConfig c) async {
    final secret = c.password.isEmpty
        ? ''
        : await channel.invokeMethod<String>('protect', c.password) ?? '';
    await _prefs.setString('host', c.host);
    await _prefs.setString('folder', c.folder);
    await _prefs.setString('user', c.user);
    await _prefs.setString('password', secret);
  }

  /// Forgets the server and its login. Watch progress stays for when it is added again.
  Future<void> removeServer() async {
    draft = null;
    for (final key in ['password', 'user', 'folder', 'host']) {
      await _prefs.remove(key);
    }
  }

  /// What was typed for a new server but not connected yet. Only until the app closes.
  ServerConfig? draft;

  /// Forgets videos that were only just started or are as good as finished.
  Future<void> saveProgress(String path, Duration position, Duration length) async {
    if (length <= Duration.zero) return;
    final finished = position.inSeconds > length.inSeconds * 0.95;
    if (finished && watched.add(path)) await _prefs.setStringList('watched', [...watched]);
    if (finished || position.inSeconds < 15) {
      progress.remove(path);
    } else {
      progress[path] = Progress(position, length, DateTime.now().millisecondsSinceEpoch);
      if (progress.length > 100) progress.remove(recent().last);
    }
    await _prefs.setString(
      'progress',
      jsonEncode({
        for (final e in progress.entries)
          e.key: [e.value.position.inSeconds, e.value.length.inSeconds, e.value.savedAt],
      }),
    );
  }

  /// Unfinished videos, latest first.
  List<String> recent() =>
      progress.keys.toList()..sort((a, b) => progress[b]!.savedAt.compareTo(progress[a]!.savedAt));
}
