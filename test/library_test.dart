import 'package:aerofiles_tv/library.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds the folders that [files] need.
Folder tree(String root, List<String> files) {
  final here = <Entry>[], below = <String, List<String>>{};
  for (final f in files) {
    final cut = f.indexOf('/');
    if (cut < 0) {
      here.add(Entry(path: '$root/$f', name: f, isFolder: false));
    } else {
      (below[f.substring(0, cut)] ??= []).add(f.substring(cut + 1));
    }
  }
  return Folder(
    root,
    folders: [
      for (final e in below.entries) tree(root.isEmpty ? e.key : '$root/${e.key}', e.value),
    ],
    videos: here.where((e) => isVideo(e.name)).toList(),
    images: here.where((e) => isImage(e.name)).toList(),
  );
}

void main() {
  test('names', () {
    expect(readName('The.Film.2019.1080p.WEB-DL.x264'), ('The Film', '2019'));
    expect(readName('Some Film (2021) [1080p]'), ('Some Film', '2021'));
    expect(readName('2012.2009.720p'), ('2012', '2009'));
    expect(readName('1917'), ('1917', ''));
    expect(readName('Home video'), ('Home video', ''));
  });

  test('a movie folder with films and web series, and a photo folder', () {
    final l = sortOut(
      tree('Media_Library', [
        'movie/First.Film.2020.1080p.mkv',
        'movie/Second Film (2018)/second.mp4',
        'movie/Second Film (2018)/poster.jpg',
        'movie/Second Film (2018)/sample.mp4',
        'movie/Show A/Season 1/Show.A.S01E02.The.Reply.720p.mkv',
        'movie/Show A/Season 1/Show.A.S01E01.mkv',
        'movie/Show A/Season 2/Show.A.S02E01.mkv',
        'movie/Show B/Episode 1.mp4',
        'movie/Show B/Episode 10.mp4',
        'movie/Show B/Episode 2.mp4',
        'photo/one.jpg',
        'photo/Trip/two.jpg',
        'photo/Trip/clip.mp4',
      ]),
    );
    expect(l.movies.map((m) => '${m.name} ${m.year}'), ['First Film 2020', 'Second Film 2018']);
    expect(l.movies.last.art!.name, 'poster.jpg');
    expect(l.movies.last.parts.single.name, 'second.mp4');
    expect(l.series.map((s) => s.name), ['Show A', 'Show B']);
    expect(l.series.first.seasons.map((s) => s.name), ['Season 1', 'Season 2']);
    expect(l.series.first.videos.map((v) => readEpisode(v)!.number), [1, 2, 1]);
    expect(readEpisode(l.series.first.videos[1])!.title, 'The Reply');
    expect(l.series.last.videos.map((v) => v.name), [
      'Episode 1.mp4',
      'Episode 2.mp4',
      'Episode 10.mp4',
    ]);
    expect(l.albums.map((a) => '${a.name} ${a.items.length}'), ['photo 1', 'Trip 2']);
    expect(l.titleOf('Media_Library/movie/Show B/Episode 2.mp4')!.name, 'Show B');
  });

  test('episodes without numbers, in subfolders', () {
    final l = sortOut(
      tree('M', [
        'Movies/Drama/S1/Pilot.mkv',
        'Movies/Drama/S1/Second.mkv',
        'Movies/Drama/S2/Third.mkv',
      ]),
    );
    expect(l.movies, isEmpty);
    expect(l.series.single.seasons.map((s) => s.episodes.length), [2, 1]);
  });

  test('a language folder holds films, not one series', () {
    final l = sortOut(
      tree('M', [
        'movie/Tamil/Film One/a.mkv',
        'movie/Tamil/Film Two/b.mkv',
        'movie/Pack/X.2001.mkv',
        'movie/Pack/Y.2003.mkv',
      ]),
    );
    expect(l.movies.map((m) => m.name), ['Film One', 'Film Two', 'X', 'Y']);
    expect(l.series, isEmpty);
  });

  test('two shows in one folder stay apart', () {
    final l = sortOut(
      tree('M', [
        'Web Series/A/A.S01E01.mkv',
        'Web Series/A/A.S01E02.mkv',
        'New/B/B.S01E01.mkv',
        'New/B/B.S01E02.mkv',
        'New/C/C.S01E01.mkv',
        'New/C/C.S01E02.mkv',
        'movie/Loose.Show.S01E02.mkv',
        'movie/Loose.Show.S01E01.mkv',
      ]),
    );
    expect(l.series.map((s) => '${s.name} ${s.videos.length}'), [
      'A 2',
      'B 2',
      'C 2',
      'Loose Show 2',
    ]);
  });

  test('a film in two parts plays as one', () {
    final l = sortOut(
      tree('M', ['movie/Long Film/Long Film CD1.avi', 'movie/Long Film/Long Film CD2.avi']),
    );
    expect(l.movies.single.parts.length, 2);
  });

  test('all shares at once', () {
    final l = sortOut(tree('', ['Media_Library/movie/A.mkv', 'Media_Library/photo/b.jpg']));
    expect(l.movies.single.name, 'A');
    expect(l.albums.single.name, 'photo');
  });
}
