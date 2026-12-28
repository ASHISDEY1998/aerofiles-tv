import 'package:aerofiles_tv/controls.dart';
import 'package:aerofiles_tv/info.dart';
import 'package:aerofiles_tv/library.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _s(int seconds) => Duration(seconds: seconds);
Entry _v(String name) => Entry(path: 'x/$name', name: name, isFolder: false);

void main() {
  test('an opening is offered only while it plays, and only when its end is known', () {
    const length = Duration(minutes: 40);
    final chapters = [
      Chapter('Recap', _s(0)),
      Chapter('Opening', _s(60)),
      Chapter('Part A', _s(150)),
      Chapter('Ending', _s(2280)),
    ];
    expect(openingAt(chapters, _s(5), length), ('Skip recap', _s(60)));
    expect(openingAt(chapters, _s(61), length), ('Skip intro', _s(150)));
    expect(openingAt(chapters, _s(149), length), isNull);
    expect(openingAt(chapters, _s(200), length), isNull);
    expect(openingAt(chapters, _s(2300), length), isNull);
    expect(openingAt([Chapter('Intro', _s(0))], _s(5), length), isNull);
    expect(openingAt(const [], _s(5), length), isNull);
    // A long first chapter that is only called introduction
    expect(
      openingAt([Chapter('Introduction', _s(0)), Chapter('2', _s(900))], _s(5), length),
      isNull,
    );
    expect(openingAt([Chapter('Chopin', _s(0)), Chapter('2', _s(90))], _s(5), length), isNull);
  });

  test('the next video is offered at the credits, or shortly before the end', () {
    const length = Duration(minutes: 40);
    expect(nextFrom(const [], length), length - _s(25));
    expect(nextFrom([Chapter('Credits', _s(2280))], length), _s(2280));
    expect(nextFrom([Chapter('Opening credits', _s(30))], length), length - _s(25));
    expect(nextFrom(const [], const Duration(minutes: 3)), isNull);
  });

  test('a held arrow moves faster', () {
    expect([0, 7, 8, 19, 20, 99].map(seekStep), [10, 10, 30, 30, 60, 60]);
  });

  test('languages of tracks', () {
    expect(languageName('hin'), 'Hindi');
    expect(languageName('en-US'), 'English');
    expect(languageName('und'), '');
    expect(languageName('xx'), 'xx');
    expect(trackLanguage(null, 'Film.en.srt', 'Film'), 'English');
    expect(trackLanguage(null, 'Film.srt', 'Film'), '');
    expect(trackLanguage('ta', 'Commentary', 'Film'), 'Tamil');
    expect(trackName('2', null, ''), 'Track 2');
    expect(trackName('2', 'English', 'English'), 'English');
    expect(trackName('2', 'Commentary', 'English'), 'English · Commentary');
  });

  test('episode names from the catalogue, or else from the file', () {
    final one = _v('Show.S02E01.mkv'), two = _v('Show.S02E02.mkv');
    final title = MediaTitle(
      name: 'Show',
      seasons: [
        Season('Season 2', [one, two]),
      ],
    );
    final info = TitleInfo({
      'id': 'tt1',
      'name': 'The Show',
      'videos': [
        {'season': 2, 'episode': 1, 'name': 'First', 'overview': 'Text', 'thumbnail': 'p'},
      ],
    });
    final a = About.of(title, info, one);
    expect((a.title, a.label, a.overview, a.picture), ('The Show', 'S2 E1 · First', 'Text', 'p'));
    expect(About.of(title, info, two).label, 'S2 E2');
    expect(About.of(title, null, one).title, 'Show');
  });

  testWidgets('the remote reaches the time bar and every button', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final done = <String>[];
    final play = FocusNode();
    addTearDown(play.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Controls(
            about: const About('The Show', label: 'S1 E2 · The Reply'),
            at: _s(600),
            length: _s(3600),
            playing: true,
            now: DateTime(2026, 1, 1, 23, 30),
            playNode: play,
            onPlay: () => done.add('play'),
            onSeek: (event, direction) {
              if (event is KeyDownEvent) done.add('seek $direction');
              return KeyEventResult.handled;
            },
            onRestart: () => done.add('restart'),
            onPrevious: () => done.add('previous'),
            onNext: () => done.add('next'),
            onEpisodes: () => done.add('episodes'),
            onSound: () => done.add('sound'),
            onSpeed: () => done.add('speed'),
            onPicture: () => done.add('picture'),
            onMore: () => done.add('more'),
          ),
        ),
      ),
    );
    expect(find.text('Ends at 12:20 am'), findsOneWidget);
    expect(find.text('-50:00'), findsOneWidget);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    play.requestFocus();
    await tester.pump();
    for (var i = 0; i < 9; i++) {
      await press(LogicalKeyboardKey.select);
      await press(LogicalKeyboardKey.arrowRight);
    }
    expect(done, [
      'play',
      'restart',
      'previous',
      'next',
      'episodes',
      'sound',
      'speed',
      'picture',
      'more',
    ]);
    done.clear();
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.select);
    expect(done, ['seek 1', 'seek -1', 'play']);
    await press(LogicalKeyboardKey.arrowDown);
    expect(play.hasFocus, isTrue);
  });

  testWidgets('the focus stays on Next when Previous appears', (tester) async {
    final done = <String>[];
    final play = FocusNode();
    addTearDown(play.dispose);
    Future<void> show({VoidCallback? onPrevious}) => tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Controls(
            about: const About('The Show'),
            at: _s(0),
            length: _s(3600),
            playing: true,
            now: DateTime(2026),
            playNode: play,
            onPlay: () {},
            onSeek: (_, _) => KeyEventResult.handled,
            onRestart: () {},
            onPrevious: onPrevious,
            onNext: () => done.add('next'),
            onSound: () {},
            onSpeed: () {},
            onPicture: () {},
            onMore: () {},
          ),
        ),
      ),
    );
    await show();
    play.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await show(onPrevious: () => done.add('previous'));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(done, ['next', 'next']);
  });

  testWidgets('the episode list opens at the one that plays', (tester) async {
    int? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () async => chosen = await chooseEpisode(
              context,
              [for (var i = 0; i < 40; i++) About('Show', label: 'E$i')],
              20,
              (i) => i < 20 ? 1 : null,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Playing now'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(chosen, 21);
  });
}
