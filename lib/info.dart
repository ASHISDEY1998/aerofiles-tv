import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'library.dart';
import 'server.dart';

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
  Catalog({Directory? folder}) : _folder = folder ?? Directory.systemTemp {
    try {
      _saved.addAll(jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {} // Nothing saved yet
  }

  final Directory _folder;
  File get _file => File('${_folder.path}/titles.json');

  final _saved = <String, dynamic>{};
  final _read = <String, TitleInfo?>{};
  bool _closed = false;

  static String _key(MediaTitle t) => '${t.isSeries ? 'series' : 'movie'}|${t.name}|${t.year}';

  TitleInfo? of(MediaTitle t) => _read[_key(t)] ??= switch (_saved[_key(t)]) {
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
            when s == null || now - (s['at'] as int) > (s['info'] == null ? 2 : 30) * 86400)
          if (!onlySure || isPublic(t)) t,
    ];
    if (open.isEmpty) return;
    var next = 0;
    Future<void> work() async {
      while (next < open.length && !_closed) {
        final t = open[next++];
        try {
          final info = await _find(t);
          _saved[_key(t)] = {'at': now, ...?info?.toJson()};
          _read.remove(_key(t));
          if (!_closed) notifyListeners();
        } catch (e) {
          debugPrint('catalogue: $e'); // No internet: asked again next time
        }
      }
    }

    await Future.wait([work(), work(), work()]);
    try {
      await _file.writeAsString(jsonEncode(_saved));
    } catch (_) {}
  }

  @visibleForTesting
  static bool isPublic(MediaTitle t) =>
      t.isSeries ? t.videos.any((v) => readEpisode(v) != null) : t.year.isNotEmpty;

  Future<TitleInfo?> _find(MediaTitle t) async {
    final kind = t.isSeries ? 'series' : 'movie';
    Future<Map<String, dynamic>?> search(String name) async {
      final answer = await _json(
        '$_catalogue/catalog/$kind/top/search=${Uri.encodeComponent(name)}.json',
      );
      return pick(answer['metas'] as List? ?? const [], name, t.year, series: t.isSeries);
    }

    var hit = await search(t.name);
    int? season;
    final numbered = RegExp(r'^(.*\D) ?(\d)$').firstMatch(t.name);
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
  final response = await (await _web.getUrl(Uri.parse(url))).close();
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
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final name = url.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final file = File(
      '${Directory.systemTemp.path}/${name.substring(math.max(0, name.length - 120))}',
    );
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes()));
    } catch (_) {} // Not there, or cut short
    final bytes = await _get(url);
    file.writeAsBytes(bytes).ignore();
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is SavedPicture && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
