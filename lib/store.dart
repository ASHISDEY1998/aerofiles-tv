import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_assistant.dart';
import 'server.dart';
import 'status.dart';
import 'tuning.dart';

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

  /// Which of the names of [t] is chosen.
  int tune(Tune t) => (_prefs.getInt(t.name) ?? t.first).clamp(0, t.names.length - 1);
  Future<void> setTune(Tune t, int choice) => _prefs.setInt(t.name, choice);

  /// How much later the sound comes, in ms. A soundbar is always late by the same.
  int get audioDelay => (_prefs.getInt('audioDelay') ?? 0).clamp(-maxDelay, maxDelay);
  Future<void> setAudioDelay(int ms) => _prefs.setInt('audioDelay', ms.clamp(-maxDelay, maxDelay));

  /// When the server's state is shown over a video, and which parts of it.
  GaugeMode get gauges => GaugeMode.values.asNameMap()[_prefs.getString('gauges')] ?? GaugeMode.off;
  Future<void> setGauges(GaugeMode mode) => _prefs.setString('gauges', mode.name);
  bool shows(Gauge g) =>
      _prefs.getBool('gauge ${g.name}') ?? (g == Gauge.temperature || g == Gauge.cpu);
  Future<void> setShows(Gauge g, bool on) => _prefs.setBool('gauge ${g.name}', on);

  /// The update that was put off, so that it is not offered at every start.
  String? get later => _prefs.getString('later');
  Future<void> setLater(String version) => _prefs.setString('later', version);

  /// The saved servers. Their passwords stay encrypted.
  late final List<Map<String, String>> _servers = _readServers();

  List<Map<String, String>> _readServers() {
    try {
      final saved = _prefs.getString('servers');
      if (saved != null) {
        return [for (final s in jsonDecode(saved) as List) Map<String, String>.from(s as Map)];
      }
    } catch (_) {}
    // Up to 1.2 there was only one
    if ((_prefs.getString('host') ?? '').isEmpty) return [];
    return [
      {for (final key in _serverKeys) key: _prefs.getString(key) ?? ''},
    ];
  }

  static const _serverKeys = ['host', 'folder', 'user', 'password'];

  /// Without their passwords.
  List<ServerConfig> get servers => [
    for (final s in _servers)
      ServerConfig(host: s['host'] ?? '', folder: s['folder'] ?? '', user: s['user'] ?? ''),
  ];

  /// The one that is shown.
  int get active =>
      _servers.isEmpty ? 0 : (_prefs.getInt('server') ?? 0).clamp(0, _servers.length - 1);
  Future<void> setActive(int at) => _prefs.setInt('server', at);

  /// With its password. The shown one when [at] is left out.
  Future<ServerConfig?> server([int? at]) async {
    at ??= active;
    if (at < 0 || at >= _servers.length) return null;
    final c = servers[at];
    var password = '';
    final secret = _servers[at]['password'] ?? '';
    if (secret.isNotEmpty) {
      try {
        password = await channel.invokeMethod<String>('reveal', secret) ?? '';
      } catch (_) {} // Asked for again on the server screen
    }
    return ServerConfig(host: c.host, folder: c.folder, user: c.user, password: password);
  }

  /// Saves a new server, or the one [at] again, and shows it from now on.
  Future<void> saveServer(ServerConfig c, {int? at}) async {
    final secret = c.password.isEmpty
        ? ''
        : await channel.invokeMethod<String>('protect', c.password) ?? '';
    final entry = {'host': c.host, 'folder': c.folder, 'user': c.user, 'password': secret};
    // The same one typed again
    at ??= _servers.indexWhere(
      (s) => s['host'] == c.host && s['folder'] == c.folder && s['user'] == c.user,
    );
    if (at >= 0 && at < _servers.length) {
      _servers[at] = entry;
    } else {
      at = _servers.length;
      _servers.add(entry);
    }
    await _keepServers(at);
  }

  /// Forgets a server and its login. Watch progress stays for when it is added again.
  Future<void> removeServer(int at) async {
    final shown = active;
    _servers.removeAt(at);
    await _keepServers(at < shown ? shown - 1 : (at == shown ? 0 : shown));
  }

  Future<void> _keepServers(int shown) async {
    await _prefs.setString('servers', jsonEncode(_servers));
    await setActive(shown);
    for (final key in _serverKeys) {
      await _prefs.remove(key);
    }
  }

  /// Home Assistant, for the cameras and solar panels. Null when it is not connected.
  String? get homeAddress => _prefs.getString('home');

  /// Counts up when the connection or its sensors change.
  final homeChanges = ValueNotifier(0);

  Future<HomeLink?> home() async {
    final address = homeAddress, secret = _prefs.getString('homeKey');
    if (address == null || secret == null) return null;
    try {
      final key = await channel.invokeMethod<String>('reveal', secret) ?? '';
      return HomeLink(Uri.parse(address), key);
    } on Exception catch (_) {
      return HomeLink(Uri.parse(address), ''); // Refused by Home Assistant: sign in again
    }
  }

  /// Null forgets it, and the sensors chosen for it.
  Future<void> setHome(HomeLink? link) async {
    if (link == null) {
      for (final key in ['home', 'homeKey', 'solar']) {
        await _prefs.remove(key);
      }
    } else {
      final secret = await channel.invokeMethod<String>('protect', link.key) ?? '';
      if (homeAddress != '${link.address}') await _prefs.remove('solar');
      await _prefs.setString('homeKey', secret);
      await _prefs.setString('home', '${link.address}');
    }
    homeChanges.value++;
  }

  /// Solar sensors chosen by hand.
  Map<String, String> get solarSensors => _readMap<String>('solar');
  Future<void> setSolarSensors(Map<String, String> chosen) async {
    await _prefs.setString('solar', jsonEncode(chosen));
    homeChanges.value++;
  }

  /// Films and series matched by hand: the catalogue's id, or empty for no online details.
  late final matches = _readMap<String>('matches');
  Future<void> setMatch(String title, String? id) {
    id == null ? matches.remove(title) : matches[title] = id;
    return _prefs.setString('matches', jsonEncode(matches));
  }

  Map<String, T> _readMap<T>(String key) {
    try {
      return Map<String, T>.from(jsonDecode(_prefs.getString(key)!) as Map);
    } catch (_) {
      return {}; // Nothing saved yet
    }
  }

  /// When videos were first seen on a server, in seconds, for those that came after its first scan.
  late final _news = _readMap<int>('news');

  /// Compares with the scans before. What is new gets the time of now.
  Map<String, int> noteVideos(String server, Iterable<String> paths) {
    final key = 'seen $server';
    final before = _prefs.getStringList(key);
    final seen = before?.toSet() ?? <String>{};
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final many = seen.length;
    for (final path in paths) {
      final mark = _mark(path);
      if (seen.add(mark) && before != null) _news['$server|$path'] = now;
    }
    if (seen.length != many || before == null) {
      _news.removeWhere((_, at) => now - at > 60 * 86400);
      _prefs.setStringList(key, [...seen]).ignore();
      _prefs.setString('news', jsonEncode(_news)).ignore();
    }
    return {
      for (final e in _news.entries)
        if (e.key.startsWith('$server|')) e.key.substring(server.length + 1): e.value,
    };
  }

  /// A short stand-in for a path (FNV-1a): thousands of whole paths would fill the memory.
  static String _mark(String path) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(path)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  /// What was typed for a new server but not connected yet. Only until the app closes.
  ServerConfig? draft;

  /// Forgets videos that were only just started or are as good as finished.
  Future<void> saveProgress(String path, Duration position, Duration length) async {
    if (length <= Duration.zero) return;
    final finished = position.inSeconds > length.inSeconds * 0.95;
    final first = finished && watched.add(path);
    if (finished || position.inSeconds < 15) {
      progress.remove(path);
    } else {
      progress[path] = Progress(position, length, DateTime.now().millisecondsSinceEpoch);
      if (progress.length > 100) progress.remove(recent().last);
    }
    if (first) await _prefs.setStringList('watched', [...watched]);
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
