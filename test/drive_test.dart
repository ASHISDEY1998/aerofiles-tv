import 'dart:async';

import 'package:aerofiles_tv/files.dart';
import 'package:aerofiles_tv/home.dart';
import 'package:aerofiles_tv/info.dart';
import 'package:aerofiles_tv/library.dart';
import 'package:aerofiles_tv/look.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/stills.dart';
import 'package:aerofiles_tv/transfer.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A pendrive with [paths] on it.
class _Stick extends LocalFiles {
  _Stick(this.paths) : super('Stick', '/usb');

  final List<String> paths;

  @override
  Future<List<Entry>> everything(String path) async {
    final found = <String, bool>{};
    for (final f in paths) {
      if (!'/usb/$f'.startsWith('$path/')) continue;
      final rest = '/usb/$f'.substring(path.length + 1).split('/');
      found[rest.first] = rest.length > 1;
    }
    return [
      for (final e in found.entries)
        Entry(path: '$path/${e.key}', name: e.key, isFolder: e.value, size: 1),
    ];
  }

  @override
  ImageProvider picture(String path) => const AssetImage('none');
  @override
  ImageProvider? look(Entry e) => null;
}

Future<Library> _read(List<String> paths) => scan(_Stick(paths), '/usb', drive: 'Stick');

void main() {
  Map<String, List<String>> albums(Library l) => {
    for (final a in l.albums) a.name: [for (final i in a.items) i.name],
  };

  test('films and pictures side by side on a pendrive', () async {
    final l = await _read([
      'Some.Film.2021.1080p.mkv', 'Some.Film.2021.1080p.jpg', //
      'beach.jpg', 'VID_20260101_120000.mp4', 'notes.txt',
      'Lighthouse/Season 1/Lighthouse S01E01.mkv', 'Lighthouse/Season 1/Lighthouse S01E02.mkv',
    ]);
    expect([for (final m in l.movies) (m.name, m.year)], [('Some Film', '2021')]);
    expect(l.movies.single.art?.name, 'Some.Film.2021.1080p.jpg');
    expect([for (final s in l.series) s.name], ['Lighthouse']);
    expect(albums(l), {
      'Stick': ['beach.jpg', 'VID_20260101_120000.mp4'],
    });
  });

  test('a holiday with photos and clips is an album, a film with a poster is not', () async {
    final l = await _read([
      'Goa/1.jpg', 'Goa/2.jpg', 'Goa/3.jpg', 'Goa/4.jpg', 'Goa/dance.mp4', //
      'Clips/VID-20260101-WA0001.mp4', 'Clips/PXL_20260101_1200.mp4',
      'A Film (2020)/film.mkv', 'A Film (2020)/poster.jpg',
      'DCIM/Camera/IMG_1.jpg',
    ]);
    expect(albums(l).keys, unorderedEquals(['Goa', 'Clips', 'Camera']));
    expect(albums(l)['Goa'], contains('dance.mp4'));
    expect([for (final m in l.movies) m.name], ['A Film']);
    expect(l.series, isEmpty);
  });

  test('what Android and Windows leave behind is not shown', () async {
    final l = await _read([
      'Android/data/app/cache.jpg', 'System Volume Information/x.jpg', r'$RECYCLE.BIN/old.mp4', //
      'LOST.DIR/1.jpg',
    ]);
    expect(l.isEmpty, isTrue);
  });

  test('beside films on the server nothing changes', () {
    const film = Entry(path: 'M/a film.mkv', name: 'a film.mkv', isFolder: false);
    const other = Entry(path: 'M/other.jpg', name: 'other.jpg', isFolder: false);
    final l = sortOut(Folder('M', videos: [film], images: [other]));
    expect((l.movies.length, l.albums.length), (1, 0));
  });

  test('only what is surely a film or series is looked up online', () async {
    final l = await _read([
      'mix.mp4', 'A Film (2020).mkv', 'Lighthouse/S01E01.mkv', 'Lighthouse/S01E02.mkv', //
      'Dance class/first.mp4', 'Dance class/second.mp4',
    ]);
    final titles = [...l.movies, ...l.series];
    expect(titles, hasLength(4));
    expect(
      [
        for (final t in titles)
          if (Catalog.isPublic(t)) t.name,
      ],
      ['A Film', 'Lighthouse'],
    );
  });

  test('pictures from videos are made one by one, and not beside the player', () async {
    final log = <String>[];
    final first = Completer<void>();
    final jobs = [
      VideoStill.inLine(() async {
        log.add('a');
        await first.future;
        log.add('a done');
      }),
      VideoStill.inLine(() async => log.add('b')),
      VideoStill.inLine(() async => throw const Problem('damaged')).catchError((_) {}),
      VideoStill.inLine(() async => log.add('d')),
    ];
    await pumpEventQueue();
    expect(log, ['a']);
    final free = VideoStill.pause().then((_) => log.add('player'));
    first.complete();
    await free;
    await pumpEventQueue();
    expect(log, ['a', 'a done', 'player']);
    VideoStill.resume();
    await Future.wait(jobs);
    expect(log.skip(3), ['d', 'b']);
  });

  group('the gallery', () {
    late List<Map<String, Object>> plugged;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settle(tester);
    }

    Future<void> open(WidgetTester tester, {LocalFiles? drive}) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      const tv = {'name': 'x', 'path': '/tv', 'removable': false, 'free': 5, 'total': 9};
      const stick = {'name': 'Stick', 'path': '/usb', 'removable': true, 'free': 1, 'total': 2};
      plugged = drive == null ? [tv] : [tv, stick];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.aerofiles.tv/system'),
        (c) async => switch (c.method) {
          'volumes' => plugged,
          'storageAllowed' => true,
          _ => null,
        },
      );
      final store = await Store.open();
      final keys = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: keys,
          home: HomeScreen(store: store),
        ),
      );
      await settle(tester);
      if (drive != null) {
        keys.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => HomeScreen(store: store, drive: drive),
          ),
        );
        await settle(tester);
      }
    }

    const files = [
      'Film A (2020).mkv',
      'Lighthouse/S01E01.mkv',
      'Lighthouse/S01E02.mkv',
      'Trip/1.jpg',
    ];
    List<String> tiles(WidgetTester tester) => [
      for (final t in tester.widgetList<Tile>(find.byType(Tile))) t.title,
    ];

    testWidgets('has the tabs of the library, and Back leaves it', (tester) async {
      await open(tester, drive: _Stick(files));
      expect(find.text('Stick'), findsOneWidget);
      expect(tiles(tester), containsAll(['Film A', 'Lighthouse']));
      expect(find.widgetWithText(Pill, 'Folders'), findsOneWidget);
      expect(find.widgetWithText(Pill, 'Settings'), findsNothing);

      await tester.binding.handlePopRoute(); // To the tab
      await settle(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(tiles(tester), ['Film A']);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(tiles(tester), ['Lighthouse']);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(tiles(tester), ['1']);
      expect(find.text('Trip'), findsWidgets);
      await tester.binding.handlePopRoute(); // To Home
      await settle(tester);
      expect(find.text('Stick'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.widgetWithText(Pill, 'Settings'), findsOneWidget);
    });

    testWidgets('closes when the pendrive is pulled out', (tester) async {
      await open(tester, drive: _Stick(files));
      System.changes.value++; // Something else changed
      await settle(tester);
      expect(find.widgetWithText(Pill, 'Folders'), findsOneWidget);
      plugged = [plugged.first];
      System.changes.value++;
      await settle(tester);
      expect(find.widgetWithText(Pill, 'Folders'), findsNothing);
      expect(find.widgetWithText(Pill, 'Settings'), findsOneWidget);
    });

    testWidgets('without videos or photos it says where the files are', (tester) async {
      await open(tester, drive: _Stick(['app.apk']));
      expect(find.textContaining('no videos or photos'), findsOneWidget);
    });

    testWidgets('plugging one in offers the gallery first', (tester) async {
      await open(tester);
      plugged = [
        ...plugged,
        {'name': 'Stick', 'path': '/none', 'removable': true, 'free': 1, 'total': 2},
      ];
      System.changes.value++;
      await settle(tester);
      expect(find.text('Stick is connected'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.widgetWithText(Pill, 'Movies'), findsOneWidget);
    });
  });
}
