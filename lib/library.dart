import 'files.dart';
import 'server.dart';

/// A folder on the server with everything below it.
class Folder {
  Folder(this.path, {this.folders = const [], this.videos = const [], this.images = const []});

  final String path;
  final List<Folder> folders;
  final List<Entry> videos;
  final List<Entry> images;

  String get name => path.split('/').last;
  List<Entry> get allVideos => [...videos, for (final f in folders) ...f.allVideos];
  int get allImages => folders.fold(images.length, (n, f) => n + f.allImages);
}

class Season {
  const Season(this.name, this.episodes);

  final String name;
  final List<Entry> episodes;
}

/// A film (possibly in parts) or a series.
class MediaTitle {
  const MediaTitle({
    required this.name,
    this.year = '',
    this.art,
    this.parts = const [],
    this.seasons = const [],
  });

  final String name;
  final String year;
  final Entry? art;
  final List<Entry> parts;
  final List<Season> seasons;

  bool get isSeries => seasons.isNotEmpty;
  List<Entry> get videos => isSeries ? [for (final s in seasons) ...s.episodes] : parts;
}

class Album {
  const Album(this.name, this.items);

  final String name;
  final List<Entry> items;
}

class Library {
  final movies = <MediaTitle>[];
  final series = <MediaTitle>[];
  final albums = <Album>[];

  /// Some folders were left out because there are too many.
  bool incomplete = false;

  /// How many folders could not be read.
  int closed = 0;

  /// Every video and photo in it.
  List<String> get paths => [
    for (final t in [...movies, ...series])
      for (final v in t.videos) v.path,
    for (final a in albums)
      for (final i in a.items) i.path,
  ];

  bool get isEmpty => movies.isEmpty && series.isEmpty && albums.isEmpty;

  late final _owner = {
    for (final t in [...movies, ...series])
      for (final v in t.videos) v.path: t,
  };
  MediaTitle? titleOf(String video) => _owner[video];
}

/// What phones, cameras and Windows leave on a pendrive.
const _notMedia = {'android', 'lost.dir', 'system volume information', r'$recycle.bin'};

/// Reads everything below [root]. [progress] hears how many videos and photos were found.
/// [drive] is the name of a pendrive, where films and private pictures lie side by side.
Future<Library> scan(
  Files files,
  String root, {
  String drive = '',
  void Function(int found)? progress,
}) async {
  final (tree, incomplete, closed) = await _readTree(files, root, drive, 3000, progress);
  return sortOut(tree, drive: drive)
    ..incomplete = incomplete
    ..closed = closed;
}

/// The film or series that [video] on a pendrive belongs to, without reading the whole pendrive.
Future<MediaTitle?> titleAround(Files files, String video) async {
  String above(String path) => path.substring(0, path.lastIndexOf('/'));
  var folder = above(video);
  if (folder != files.root && _seasonFolder.hasMatch(_plain(folder.split('/').last))) {
    folder = above(folder);
  }
  final (tree, _, _) = await _readTree(files, folder, files.name, 40, null);
  final top = folder == files.root ? tree : Folder(above(folder), folders: [tree]);
  return sortOut(top, drive: files.name).titleOf(video);
}

/// [left] is how many folders at most: a whole drive by mistake must not take forever.
Future<(Folder, bool incomplete, int closed)> _readTree(
  Files files,
  String root,
  String drive,
  int left,
  void Function(int found)? progress,
) async {
  var found = 0, closed = 0;
  var incomplete = false;

  Future<Folder> read(String path, int depth) async {
    final List<Entry> items;
    try {
      items = await files.list(path);
    } catch (_) {
      if (path == root) rethrow;
      closed++;
      return Folder(path); // One closed folder does not hide the others
    }
    final folders = <Folder>[];
    for (final i in items.where((i) => i.isFolder)) {
      if (drive.isNotEmpty && _notMedia.contains(i.name.toLowerCase())) continue;
      if (left <= 0 || depth >= 8) {
        incomplete = true;
        break;
      }
      left--;
      folders.add(await read(i.path, depth + 1));
    }
    final videos = [
      for (final i in items)
        if (!i.isFolder && isVideo(i.name)) i,
    ];
    final images = [
      for (final i in items)
        if (!i.isFolder && isImage(i.name)) i,
    ];
    progress?.call(found += videos.length + images.length);
    return Folder(path, folders: folders, videos: videos, images: images);
  }

  return (await read(root, 0), incomplete, closed);
}

/// `VID_20260101_120000`, `PXL_…`, `IMG_1234`, `VID-20260101-WA0001`, `20260101_120000`
final _cameraName = RegExp(
  r'^((vid|img|mov|pxl|dsc|dscn|mvi|gopr|gh\d\d|dji)[ _\-]?\d{3,}|(19|20)\d{6}[ _\-]\d{4,}|'
  r'whatsapp video|video[ _\-]?\d{4}|screen ?record)',
  caseSensitive: false,
);

final _photoFolder = RegExp(r'^(my |all )?(photos?|pictures?|pics?|images?|camera|dcim|gallery)$');
final _sectionFolder = RegExp(
  r'^((my|all|web|tv|new|old|kids|hd|4k|hindi|english|odia|hollywood|bollywood|south) ?)*'
  r'(movies?|films?|videos?|series|shows?|media|media library)$',
);
final _seasonFolder = RegExp(
  r'^(?:.*\b)?(?:season|series|volume|vol|book|part|s) ?0*(\d{1,3})\b',
  caseSensitive: false,
);
final _episode = RegExp(
  r'^(.*?)(?:\bs(\d{1,2}) ?e(?:p ?)?(\d{1,3})|\b(\d{1,2})x(\d{2,3})\b|\b(?:episode|ep|e) ?(\d{1,3})\b)(.*)$',
  caseSensitive: false,
);
final _year = RegExp(r'[(\[ ]((?:19|20)\d\d)(?=[)\] ]|$)');
final _noise = RegExp(
  r'[(\[ ](2160p|1080p|720p|480p|4k|uhd|web ?dl|web ?rip|blu ?ray|br ?rip|bd ?rip|hd ?rip|hdtv|dvd ?rip|dvdscr|'
  r'hdr\d*|x26[45]|h ?26[45]|hevc|10bit|aac|dd ?p?5|esubs?|dual audio|multi audio|remux|proper|nf|amzn)\b.*',
  caseSensitive: false,
);
final _part = RegExp(r'\b(?:cd|disc|part) ?\d+$', caseSensitive: false);
final _extra = RegExp(r'\b(sample|trailer)\b', caseSensitive: false);
final _artName = RegExp(r'\b(poster|folder|cover|movie|show)$', caseSensitive: false);

String _plain(String name) =>
    name.replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(' +'), ' ').trim();

/// `The.Film.2019.1080p.WEB-DL` is ("The Film", "2019").
(String name, String year) readName(String raw) {
  var s = _plain(raw);
  final year = _year.allMatches(s).where((m) => m.start > 0).lastOrNull;
  if (year != null) s = s.substring(0, year.start);
  s = s.replaceFirst(_noise, '').replaceAll(RegExp(r'[\s\-(\[]+$'), '');
  return (s.isEmpty ? _plain(raw) : s, year?[1] ?? '');
}

class EpisodeName {
  const EpisodeName(this.show, this.season, this.number, this.title);

  final String show;
  final int? season;
  final int number;
  final String title;
}

EpisodeName? readEpisode(Entry video) {
  final m = _episode.firstMatch(_plain(video.title));
  if (m == null) return null;
  String tidy(String s) => s.replaceAll(RegExp(r'^[\s\-:]+|[\s\-:(\[]+$'), '');
  final rest = ' ${tidy(m[7]!)}'.replaceFirst(_noise, '');
  return EpisodeName(
    readName(tidy(m[1]!)).$1,
    int.tryParse(m[2] ?? m[4] ?? ''),
    int.parse(m[3] ?? m[5] ?? m[6]!),
    tidy(rest),
  );
}

/// Films, series and photos, told apart by what the folders contain.
Library sortOut(Folder root, {String drive = ''}) => (_Sorter(root, drive)..section(root)).finish();

class _Sorter {
  _Sorter(this._root, this._drive);

  final Folder _root;
  final String _drive;
  bool get _onDrive => _drive.isNotEmpty;

  final _library = Library();
  final _loose = <String, List<Entry>>{}; // Episodes that lie beside films, by show

  /// A folder of titles, such as `Movies` or `Hindi`.
  void section(Folder f) {
    for (final v in f.videos) {
      if (_onDrive && _cameraName.hasMatch(v.title)) continue; // In the album
      final e = readEpisode(v);
      if (e != null && e.show.isNotEmpty) {
        (_loose[e.show.toLowerCase()] ??= []).add(v);
      } else {
        _movie(v.title, [v], _art(f, v));
      }
    }
    if (_onDrive) {
      _loosePictures(f);
    } else if (f.videos.isEmpty) {
      _album(f);
    }
    for (final s in f.folders) {
      final name = _plain(s.name.replaceAll('-', ' ')).toLowerCase();
      if (_photoFolder.hasMatch(name)) {
        _photos(s);
      } else if (f.path.isEmpty || _sectionFolder.hasMatch(name)) {
        section(s);
      } else {
        _title(s);
      }
    }
  }

  /// Pictures beside films that are not their posters, and clips from a camera.
  void _loosePictures(Folder f) {
    final posters = {for (final v in f.videos) _art(f, v)};
    _album(
      Folder(
        f.path,
        images: [
          for (final i in f.images)
            if (!posters.contains(i) && !_artName.hasMatch(_plain(i.title))) i,
        ],
        videos: f.videos.where((v) => _cameraName.hasMatch(v.title)).toList(),
      ),
      videosToo: true,
    );
  }

  /// A holiday with photos and clips, not a film with its poster.
  bool _isPrivate(Folder f, List<Entry> videos) =>
      videos.every((v) => _cameraName.hasMatch(v.title)) ||
      (f.allImages > videos.length + 2 &&
          videos.every((v) => readEpisode(v) == null && readName(v.title).$2.isEmpty));

  void _photos(Folder f) {
    _album(f, videosToo: true);
    f.folders.forEach(_photos);
  }

  void _album(Folder f, {bool videosToo = false}) {
    final items = [...f.images, if (videosToo) ...f.videos]
      ..sort((a, b) => compareNames(a.name, b.name));
    if (items.isEmpty || (!videosToo && items.every((i) => _artName.hasMatch(_plain(i.title))))) {
      return;
    }
    _library.albums.add(Album(f.path == _root.path && _onDrive ? _drive : f.name, items));
  }

  /// One film or series, or after all a folder of them.
  void _title(Folder f) {
    final everything = f.allVideos;
    if (everything.isEmpty || (_onDrive && _isPrivate(f, everything))) return _photos(f);
    final real = [
      for (final v in everything)
        if (!_extra.hasMatch(_plain(v.title))) v,
    ];
    final videos = real.isEmpty ? everything : real;
    if (videos.length == 1) return _movie(f.name, videos, _art(f));

    final inFolders = f.folders.where((s) => s.allVideos.isNotEmpty).toList();
    final names = [for (final v in videos) readEpisode(v)];
    final shows = {for (final n in names) n?.show.toLowerCase() ?? ''};
    final isSeries =
        inFolders.any((s) => _seasonFolder.hasMatch(_plain(s.name))) ||
        f.videos.where((v) => readEpisode(v) != null).length * 2 > f.videos.length ||
        (shows.length == 1 && shows.first.isNotEmpty);
    if (isSeries) return _series(f, videos.toSet());
    if (inFolders.isNotEmpty) return section(f);
    if (videos.every((v) => _part.hasMatch(readName(v.title).$1))) {
      return _movie(f.name, videos, _art(f));
    }
    if (videos.where((v) => readName(v.title).$2.isNotEmpty).length * 2 >= videos.length) {
      return section(f);
    }
    _series(f, videos.toSet());
  }

  void _movie(String raw, List<Entry> parts, Entry? art) {
    final (name, year) = readName(raw);
    _library.movies.add(MediaTitle(name: name, year: year, art: art, parts: parts));
  }

  void _series(Folder f, Set<Entry> wanted) {
    final seasons = <String, List<Entry>>{};
    void add(Folder from, String? season) {
      for (final v in from.videos.where(wanted.contains)) {
        final own = readEpisode(v)?.season;
        (seasons[season ?? 'Season ${own ?? 1}'] ??= []).add(v);
      }
      for (final s in from.folders) {
        final number = _seasonFolder.firstMatch(_plain(s.name))?[1];
        final marked = s.allVideos.any((v) => readEpisode(v)?.season != null);
        add(s, number != null ? 'Season ${int.parse(number)}' : season ?? (marked ? null : s.name));
      }
    }

    add(f, null);
    final (name, year) = readName(
      f.name.replaceFirst(RegExp(r'[ ._]s\d{1,2}([ ._].*)?$', caseSensitive: false), ''),
    );
    _library.series.add(MediaTitle(name: name, year: year, art: _art(f), seasons: _order(seasons)));
  }

  static List<Season> _order(Map<String, List<Entry>> seasons) => [
    for (final name in seasons.keys.toList()..sort(compareNames))
      Season(
        name,
        seasons[name]!..sort((a, b) {
          final x = readEpisode(a), y = readEpisode(b);
          final c = x != null && y != null ? x.number.compareTo(y.number) : 0;
          return c != 0 ? c : compareNames(a.name, b.name);
        }),
      ),
  ];

  /// `poster.jpg` or a picture named like the video; in a title's own folder, any picture.
  static Entry? _art(Folder f, [Entry? video]) {
    if (video != null) {
      return f.images
          .where((i) => i.title == video.title || i.title == '${video.title}-poster')
          .firstOrNull;
    }
    return f.images
            .where((i) => _artName.hasMatch(_plain(i.title.replaceAll('-', ' '))))
            .firstOrNull ??
        f.images.firstOrNull ??
        f.folders.map(_art).nonNulls.firstOrNull;
  }

  Library finish() {
    for (final episodes in _loose.values) {
      final seasons = <String, List<Entry>>{};
      for (final v in episodes) {
        (seasons['Season ${readEpisode(v)!.season ?? 1}'] ??= []).add(v);
      }
      _library.series.add(
        MediaTitle(name: readEpisode(episodes.first)!.show, seasons: _order(seasons)),
      );
    }
    _library.movies.sort((a, b) => compareNames(a.name, b.name));
    _library.series.sort((a, b) => compareNames(a.name, b.name));
    return _library;
  }
}
