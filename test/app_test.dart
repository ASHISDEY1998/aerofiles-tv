import 'package:aerofiles_tv/main.dart';
import 'package:aerofiles_tv/look.dart';
import 'package:aerofiles_tv/byte_range.dart';
import 'package:aerofiles_tv/controls.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/setup.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:dart_smb2/dart_smb2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('folders with spaces split into share and inside', () {
    final path = cleanPath('/Storage Drive HDD//Media_Library/');
    expect(path, 'Storage Drive HDD/Media_Library');
    expect(splitShare(path), ('Storage Drive HDD', 'Media_Library'));
    expect(splitShare('Media_Library'), ('Media_Library', ''));
  });

  test('episodes sort by number', () {
    final names = ['Episode 10.mkv', 'episode 2.mkv', 'Episode 1.mkv']..sort(compareNames);
    expect(names, ['Episode 1.mkv', 'episode 2.mkv', 'Episode 10.mkv']);
  });

  test('videos are told from other files', () {
    expect(isVideo('A.B.MKV'), isTrue);
    expect(isVideo('notes.txt'), isFalse);
    expect(isVideo('mp4'), isFalse);
  });

  test('ranges for a file above 4 GB', () {
    const size = 5000000000;
    expect(ByteRange.parse('bytes=4500000000-', size)!.length, 500000000);
    expect(ByteRange.parse('bytes=$size-', size)!.isUnsatisfiable, isTrue);
  });

  test('a refused folder says what to check', () {
    const refused = Smb2Exception('x', 13, Smb2ErrorType.accessDenied);
    expect(explain(refused), contains('password'));
    expect(explain(refused, changing: true), contains('write access'));
  });

  test('a wrapped connection error is understood', () {
    const seen =
        'Worker failed to start: Smb2Exception(Smb2ErrorType.fileNotFound, errno=2): '
        'Connect failed: Tree Connect failed with (0xc00000cc) STATUS_BAD_NETWORK_NAME.';
    expect(explain(const Smb2Exception(seen)), contains('does not share this folder'));
    const denied = 'Worker failed to start: Smb2Exception(Smb2ErrorType.accessDenied, errno=13): x';
    expect(explain(const Smb2Exception(denied)), contains('not allowed'));
    expect(explain(NothingShared()), contains('share the folder with this user'));
  });

  test('titles in the player', () {
    Entry v(String n) => Entry(path: 'x/$n', name: n, isFolder: false);
    expect(About.file(v('First.Film.2020.1080p.mkv')).title, 'First Film');
    final e = About.file(v('Show.A.S01E02.The.Reply.720p.mkv'));
    expect((e.title, e.label), ('Show A', 'S1 E2 · The Reply'));
    expect(About.file(v('Episode 3.mp4')).title, 'E3');
  });

  test('time', () {
    expect(clock(const Duration(minutes: 5, seconds: 7)), '05:07');
    expect(clock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });

  test('progress is kept, and forgotten at the end', () async {
    final store = await Store.open();
    const length = Duration(minutes: 100);
    await store.saveProgress('s/a.mkv', const Duration(minutes: 40), length);
    expect((await Store.open()).progress['s/a.mkv']!.fraction, closeTo(0.4, 0.01));
    await store.saveProgress('s/a.mkv', const Duration(minutes: 99), length);
    expect((await Store.open()).progress, isEmpty);
    expect((await Store.open()).watched, {'s/a.mkv'});
  });

  testWidgets('the server screen works with the remote alone', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: SetupScreen(store: await Store.open())));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Folder, for example Drive/Movies'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Drive/Movies');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Drive/Movies'), findsOneWidget);

    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.text('Enter the server address first.'), findsOneWidget);
  });

  testWidgets('down does not jump over a short row', (tester) async {
    Widget card(String name, {bool first = false}) => SizedBox(
      width: Tile.width,
      height: Tile.withText,
      child: Tile(title: name, autofocus: first, onPressed: () {}),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FocusTraversalGroup(
            policy: RowByRow(),
            child: ListView(
              children: [
                SizedBox(
                  height: Tile.withText,
                  child: Row(children: [card('a'), card('b'), card('c', first: true)]),
                ),
                SizedBox(
                  height: Tile.withText,
                  child: Row(children: [card('d')]),
                ),
                TvRow(icon: Icons.folder, title: 'e', onPressed: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    String now() => tester
        .widget<Tile>(
          find.ancestor(
            of: find.byWidget(FocusManager.instance.primaryFocus!.context!.widget),
            matching: find.byType(Tile),
          ),
        )
        .title;
    expect(now(), 'c');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(now(), 'd');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Nothing there: not back up to b
    await tester.pump();
    expect(now(), 'd');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(now(), 'a');
  });
}
