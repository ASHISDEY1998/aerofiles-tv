import 'info.dart';
import 'library.dart';
import 'server.dart';

/// What a search found, best first.
class Found {
  final titles = <MediaTitle>[];
  final episodes = <(MediaTitle, Entry)>[];
  final albums = <Album>[];
}

String _words(String s) => s
    .toLowerCase()
    .replaceAll('&', ' and ')
    .replaceAll(RegExp(r"['’]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
    .trim();

/// 0 is the name itself, 3 has the words somewhere, null does not have all of them.
int? _match(String name, String query) {
  final n = _words(name);
  if (n == query) return 0;
  if (n.startsWith(query)) return 1;
  if (' $n'.contains(' $query')) return 2;
  return query.split(' ').every(n.contains) ? 3 : null;
}

/// Films, series, episodes and albums called [text]: by the names of the files and by those of the
/// catalogue.
Found search(Library library, String text, TitleInfo? Function(MediaTitle) infoOf) {
  final query = _words(text), found = Found();
  if (query.isEmpty) return found;
  int? best(Iterable<String> names) =>
      names.map((n) => _match(n, query)).nonNulls.fold(null, (a, b) => a == null || b < a ? b : a);
  List<T> ranked<T>(List<(int, T)> hits) => [
    // By rank, and in the order of the library within it
    for (var rank = 0; rank < 4; rank++)
      for (final (r, hit) in hits)
        if (r == rank) hit,
  ];

  final titles = <(int, MediaTitle)>[], episodes = <(int, (MediaTitle, Entry))>[];
  for (final t in [...library.movies, ...library.series]) {
    final info = infoOf(t);
    if (best([t.name, ?info?.name]) case final rank?) titles.add((rank, t));
    for (final s in t.seasons) {
      for (final (i, v) in s.episodes.indexed) {
        // Not the show's name: that would list every episode of it
        final names = [?readEpisode(v)?.title, ?info?.episode(v, s.name, i)?.name];
        if (best(names) case final rank?) episodes.add((rank, (t, v)));
      }
    }
  }
  found.titles.addAll(ranked(titles));
  found.episodes.addAll(ranked(episodes).take(40));
  found.albums.addAll(
    ranked([
      for (final a in library.albums)
        if (best([a.name]) case final rank?) (rank, a),
    ]),
  );
  return found;
}
