import 'package:aerofiles_tv/info.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> hit(String name, String year) => {
  'id': '$name$year',
  'name': name,
  'releaseInfo': year,
};
Entry video(String name) => Entry(path: 'x/$name', name: name, isFolder: false);

void main() {
  test('picks the right film', () {
    final found = [hit('The Film', '1998'), hit('The Film', '2019'), hit('The Film 2', '2021')];
    expect(pick(found, 'The.Film', '2019')!['releaseInfo'], '2019');
    expect(pick(found, 'The Film', '')!['releaseInfo'], '1998');
    expect(pick(found, 'The Film', '2005'), isNull);
    expect(
      pick([hit("Someone's Film: The End", '2026')], 'Someone s Film-The End', '2026'),
      isNotNull,
    );
    expect(pick([hit('Other Things', '2019')], 'The Film', '2019'), isNull);
    expect(pick([hit('The Film: Longer Name', '2019')], 'The Film', '2019'), isNotNull);
    expect(pick([hit('The Film: Longer Name', '2018')], 'The Film', '2019'), isNull);
  });

  test('a series ignores the year of a later season', () {
    expect(pick([hit('Show', '2020–')], 'Show', '2024', series: true), isNotNull);
  });

  test('episodes', () {
    final json = {
      'id': 'x',
      'runtime': '148 min',
      'videos': [
        {'season': 1, 'episode': 2, 'name': 'One two'},
        {'season': 2, 'episode': 1, 'name': 'Two one'},
      ],
    };
    final info = TitleInfo(json);
    expect(info.runtime, '2 h 28 min');
    expect(info.episode(video('Show.S01E02.mkv'), 'Season 1', 0)!.name, 'One two');
    expect(info.episode(video('first.mkv'), 'Season 2', 0)!.name, 'Two one');
    expect(info.episode(video('Show.S03E01.mkv'), 'Season 3', 0), isNull);
    // `Show 2` is season 2, whatever its files say
    expect(
      TitleInfo(json, season: 2).episode(video('Show.S01E01.mkv'), 'Season 1', 0)!.name,
      'Two one',
    );
  });
}
