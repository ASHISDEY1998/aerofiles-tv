import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'library.dart';
import 'server.dart';
import 'stills.dart';
import 'store.dart';

/// Cinemeta, the open catalogue behind Stremio: needs no account or key. It hears the names of the
/// films and series, nothing else.
const _catalogue = 'https://v3-cinemeta.strem.io';
const _pictures = 'https://images.metahub.space';

class EpisodeInfo {
  const EpisodeInfo(this.name, this.overview, this.picture);

  final String name, overview, picture;
}

/// What the catalogue knows about a film or series.
class TitleInfo {
  TitleInfo(this._json, {this.season});

  final Map<String, dynamic> _json;

  /// Set when `Some Show 2` turned out to be season 2 of `Some Show`.
  final int? season;

  String _text(String key) => '${_json[key] ?? ''}'.trim();
  List<String> _list(String key) => [
    for (final v in _json[key] is List ? _json[key] as List : const []) '$v',
  ];

  String get id => _text('id');
  String get name => _text('name');
  String get rating => _text('imdbRating');
  String get overview => _text('description');
  List<String> get genres => _list('genres');
  List<String> get cast => _list('cast');
  String get year => RegExp(r'\d{4}').firstMatch(_text('releaseInfo'))?[0] ?? '';

  String get runtime {
    final all = int.tryParse(RegExp(r'\d+').firstMatch(_text('runtime'))?[0] ?? '') ?? 0;
    if (all == 0) return '';
    return all < 60 ? '$all min' : '${all ~/ 60} h ${all % 60} min';
  }

  String get logo => '$_pictures/logo/medium/$id/img';
  String get backdrop => '$_pictures/background/medium/$id/img';
  String get card => '$_pictures/background/small/$id/img';

  late final _episodes = {
    for (final v in _json['videos'] is List ? _json['videos'] as List : const [])
      if (v is Map) '${v['season']}:${v['episode'] ?? v['number']}': v,
  };

  /// [place] is the episode's position in its folder, for files without a number.
  EpisodeInfo? episode(Entry video, String folder, int place) {
    final e = readEpisode(video);
    final number = e?.number ?? place + 1;
    final inFolder = int.tryParse(RegExp(r'\d+').firstMatch(folder)?[0] ?? '');
    for (final s in [season, e?.season, inFolder, if (e?.season == null) 1]) {
      if (_episodes['$s:$number'] case final v?) {
        return EpisodeInfo(
          '${v['name'] ?? v['title'] ?? ''}',
          '${v['overview'] ?? v['description'] ?? ''}',
          '${v['thumbnail'] ?? ''}',
        );
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'season': season, 'info': _json};

  static TitleInfo? fromJson(Map<String, dynamic> j) =>
      j['info'] == null ? null : TitleInfo(j['info'], season: j['season']);

  /// Only what the app shows.
  static Map<String, dynamic> trim(Map<String, dynamic> meta) => {
    for (final k in [
      'id', 'name', 'imdbRating', 'description', 'genres', 'cast', 'releaseInfo', 'runtime', //
    ])
      if (meta[k] != null) k: meta[k],
    if (meta['videos'] is List)
      'videos': [
        for (final v in meta['videos'] as List)
          {
            for (final k in ['season', 'episode', 'number', 'name', 'overview', 'thumbnail'])
              if (v[k] != null) k: v[k],
          },
      ],
  };
}

String _bare(String s) =>
    s.toLowerCase().replaceAll('&', 'and').replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// The search result that is [name], or none: a wrong poster is worse than no poster.
Map<String, dynamic>? pick(List<dynamic> found, String name, String year, {bool series = false}) {
  final wanted = _bare(name);
  if (wanted.isEmpty) return null;
  int? apart(Map<String, dynamic> m) {
    final a = int.tryParse(year);
    final b = int.tryParse(RegExp(r'\d{4}').firstMatch('${m['releaseInfo']}')?[0] ?? '');
    return a == null || b == null ? null : (a - b).abs();
  }

  final all = found.whereType<Map<String, dynamic>>().toList();
  final same = all.where((m) => _bare('${m['name']}') == wanted).toList();
  // The year in a series' folder is often that of a later season
  final near = same.where((m) => series || (apart(m) ?? 0) <= 1).toList();
  near.sort((a, b) => (apart(a) ?? 0).compareTo(apart(b) ?? 0));
  if (near.isNotEmpty) return near.first;
  if (wanted.length < 5) return null;
  return all.where((m) {
    final other = _bare('${m['name']}');
    return apart(m) == 0 && (other.startsWith(wanted) || wanted.startsWith(other));
  }).firstOrNull;
}

/// Looks up films and series, and remembers the answers.
class Catalog extends ChangeNotifier {
  Catalog({this.store, Directory? folder}) : _folder = folder ?? Directory.systemTemp {
    _merge();
  }

  /// Takes over what the file knows better: a pendrive's gallery and the home page share it.
  void _merge() {
    try {
      (jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>).forEach((key, there) {
        final here = _saved[key];
        if (here != null && (here['at'] as int) >= (there['at'] as int)) return;
        _saved[key] = there;
        _read.remove(key);
      });
    } catch (_) {} // Nothing saved yet
  }

  /// Remembers what was matched by hand. The cache does not: it can be cleaned.
  final Store? store;
  final Directory _folder;
  File get _file => File('${_folder.path}/titles.json');

  final _saved = <String, dynamic>{};
  final _read = <String, TitleInfo?>{};
  bool _closed = false;

  static String _key(MediaTitle t) => '${t.isSeries ? 'series' : 'movie'}|${t.name}|${t.year}';

  /// The id chosen by hand, empty for no details, null when nothing was chosen.
  String? chosen(MediaTitle t) => store?.matches[_key(t)];

  TitleInfo? of(MediaTitle t) => chosen(t) == ''
      ? null
      : _read[_key(t)] ??= switch (_saved[_key(t)]) {
          final Map<String, dynamic> j => TitleInfo.fromJson(j),
          _ => null,
        };

  /// Asks for what is not known yet. Ratings are asked for again after a month, unknown titles
  /// after two days.
  ///
  /// [onlySure] leaves out what may be a private video: films without a year, and series without
  /// numbered episodes.
  Future<void> fill(Library library, {bool onlySure = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final open = [
      for (final t in [...library.movies, ...library.series])
        if (_saved[_key(t)] case final s
            when chosen(t) != '' &&
                (_other(t, s) ||
                    s == null ||
                    now - (s['at'] as int) > (s['info'] == null ? 2 : 30) * 86400))
          if (!onlySure || chosen(t) != null || isPublic(t)) t,
    ];
    if (open.isEmpty) return;
    var next = 0;
    Future<void> work() async {
      while (next < open.length && !_closed) {
        final t = open[next++];
        try {
          final info = await _find(t);
          _keep(t, info);
          if (!_closed) notifyListeners();
        } catch (e) {
          debugPrint('catalogue: $e'); // No internet: asked again next time
        }
      }
    }

    await Future.wait([work(), work(), work()]);
    await _write();
  }

  /// Saved details of another title than the one chosen by hand.
  bool _other(MediaTitle t, dynamic saved) {
    final id = chosen(t);
    return id != null && (saved is! Map || (saved['info'] as Map?)?['id'] != id);
  }

  void _keep(MediaTitle t, TitleInfo? info) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _saved[_key(t)] = {'at': now, ...?info?.toJson()};
    _read.remove(_key(t));
  }

  static Future<void> _writing = Future.value();

  /// One after the other, or one would read what another has only half written.
  Future<void> _write() => _writing = _writing.then((_) async {
    _merge();
    try {
      await _file.writeAsString(jsonEncode(_saved));
    } catch (_) {}
  });

  static String _kind(MediaTitle t) => t.isSeries ? 'series' : 'movie';

  /// What the catalogue has under [name].
  Future<List<TitleInfo>> search(MediaTitle t, String name) async => [
    for (final m in await _search(_kind(t), name))
      if (m is Map<String, dynamic> && '${m['id'] ?? ''}'.isNotEmpty) TitleInfo(m),
  ];

  /// Uses [id] for this title from now on. Empty: no online details. Null: finds it by itself.
  Future<void> choose(MediaTitle t, String? id) async {
    // First the details: without internet everything stays as it was
    final info = switch (id) {
      '' => null,
      null => await _find(t, byHand: false),
      _ => await _byId(t, id),
    };
    await store?.setMatch(_key(t), id);
    _keep(t, info);
    if (!_closed) notifyListeners();
    await _write();
  }

  Future<TitleInfo> _byId(MediaTitle t, String id) async {
    final meta = (await _json('$_catalogue/meta/${_kind(t)}/$id.json'))['meta'];
    if (meta is! Map<String, dynamic> || meta['id'] == null) throw const HttpException('no title');
    final found = TitleInfo(TitleInfo.trim(meta));
    // `Some Show 2` with the show itself chosen is its second season
    final numbered = _numbered.firstMatch(t.name);
    final part = t.isSeries && numbered != null && _bare(numbered[1]!) == _bare(found.name);
    return part ? TitleInfo(found._json, season: int.parse(numbered[2]!)) : found;
  }

  static final _numbered = RegExp(r'^(.*\D) ?(\d)$');

  Future<List<dynamic>> _search(String kind, String name) async {
    final answer = await _json(
      '$_catalogue/catalog/$kind/top/search=${Uri.encodeComponent(name)}.json',
    );
    return answer['metas'] as List? ?? const [];
  }

  @visibleForTesting
  static bool isPublic(MediaTitle t) =>
      t.isSeries ? t.videos.any((v) => readEpisode(v) != null) : t.year.isNotEmpty;

  Future<TitleInfo?> _find(MediaTitle t, {bool byHand = true}) async {
    if (byHand) {
      if (chosen(t) case final id? when id.isNotEmpty) return _byId(t, id);
    }
    final kind = _kind(t);
    Future<Map<String, dynamic>?> search(String name) async =>
        pick(await _search(kind, name), name, t.year, series: t.isSeries);

    var hit = await search(t.name);
    int? season;
    final numbered = _numbered.firstMatch(t.name);
    if (hit == null && t.isSeries && numbered != null) {
      hit = await search(numbered[1]!.trim());
      season = int.parse(numbered[2]!);
    }
    if (hit == null) return null;
    final meta = (await _json('$_catalogue/meta/$kind/${hit['id']}.json'))['meta'];
    return TitleInfo(TitleInfo.trim({...hit, ...?(meta as Map<String, dynamic>?)}), season: season);
  }

  static Future<Map<String, dynamic>> _json(String url) async =>
      jsonDecode(utf8.decode(await _get(url))) as Map<String, dynamic>;

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

final _web = HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..maxConnectionsPerHost = 4;

Future<Uint8List> _get(String url) async {
  final request = await _web.getUrl(Uri.parse(url));
  final response = await request.close().timeout(const Duration(seconds: 20));
  final bytes = await consolidateHttpClientResponseBytes(
    response,
  ).timeout(const Duration(seconds: 20));
  if (response.statusCode != HttpStatus.ok) throw HttpException('${response.statusCode}');
  return bytes;
}

/// A picture from the internet that is kept on the TV, in the part Android may empty.
@immutable
class SavedPicture extends ImageProvider<SavedPicture> {
  const SavedPicture(this.url);

  final String url;

  @override
  Future<SavedPicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(SavedPicture key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1)
        ..addEphemeralErrorListener((_, _) => forgetPicture(key));

  /// How long to wait before trying again: when the TV wakes, its Wi-Fi may not be there yet.
  @visibleForTesting
  static List<Duration> waits = const [Duration(seconds: 2), Duration(seconds: 8)];

  static Future<Uint8List> _fetch(String url) async {
    for (final wait in waits) {
      try {
        return await _get(url);
      } on Exception catch (e) {
        if (e is HttpException && e.message.startsWith('4')) rethrow; // There is no such picture
      }
      await Future<void>.delayed(wait);
    }
    return _get(url);
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final name = url.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final file = File(
      '${Directory.systemTemp.path}/${name.substring(math.max(0, name.length - 120))}',
    );
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes()));
    } catch (_) {} // Not there, or cut short
    final bytes = await _fetch(url);
    file.writeAsBytes(bytes).ignore();
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is SavedPicture && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
