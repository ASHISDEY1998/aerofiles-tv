import 'dart:convert';
import 'dart:io';

import 'package:aerofiles_tv/details.dart';
import 'package:aerofiles_tv/files.dart';
import 'package:aerofiles_tv/home.dart';
import 'package:aerofiles_tv/info.dart';
import 'package:aerofiles_tv/library.dart';
import 'package:aerofiles_tv/look.dart';
import 'package:aerofiles_tv/search.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/setup.dart';
import 'package:aerofiles_tv/status.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Entry> _list(Iterable<String> files, String path, Map<String, int> added) {
  final found = <String, bool>{};
  for (final f in files) {
    if (!f.startsWith('$path/')) continue;
    final rest = f.substring(path.length + 1).split('/');
    found[rest.first] = rest.length > 1;
  }
  return [
    for (final e in found.entries)
      Entry(
        path: '$path/${e.key}',
        name: e.key,
        isFolder: e.value,
        size: 1,
        added: added['$path/${e.key}'] ?? 0,
      ),
  ];
}

class _Fake extends Server {
  _Fake(this.files) : super(const ServerConfig(host: 'x', folder: 'M'));

  List<String> files;
  final added = <String, int>{};
  String closed = '';
  int reads = 0;

  @override
  Future<void> start() async {}
  @override
  Future<void> close() async {}
  @override
  Future<List<Disk>> space() async => const [];
  @override
  String address(String path) => 'http://127.0.0.1:1/x';
  @override
  Future<List<Entry>> everything(String path) async {
    reads++;
    if (path == closed) throw const FileSystemException('closed');
    return _list(files, path, added);
  }
}

class _Stick extends LocalFiles {
  _Stick(this.files) : super('Stick', '/usb');

  final List<String> files;
  final opened = <String>[];

  @override
  Future<List<Entry>> everything(String path) async {
    opened.add(path);
    return _list(files, path, const {});
  }
}

void main() {
  const secrets = MethodChannel('com.aerofiles.tv/native');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      secrets,
      (c) async => switch (c.method) {
        'protect' => 'locked ${c.arguments}',
        'reveal' => (c.arguments as String).substring(7),
        _ => null,
      },
    );
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  group('servers', () {
    test('the one saved by an older version is still there', () async {
      SharedPreferences.setMockInitialValues({
        'host': 'nas', 'folder': 'M', 'user': 'me', 'password': 'locked pw', //
        'progress': '{"M/a.mkv":[40,100,1]}',
      });
      final store = await Store.open();
      final c = (await store.server())!;
      expect((c.host, c.folder, c.user, c.password), ('nas', 'M', 'me', 'pw'));
      await store.saveServer(const ServerConfig(host: 'two', password: 'pw2'));
      final again = await Store.open();
      expect([for (final s in again.servers) s.host], ['nas', 'two']);
      expect((await again.server())!.host, 'two');
      expect((await again.server(0))!.password, 'pw');
      expect(again.progress.keys, ['M/a.mkv']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('host'), isNull);
      expect(prefs.getString('servers'), contains('locked pw2'));
    });

    test('are edited, typed again and removed', () async {
      final store = await Store.open();
      expect(await store.server(), isNull);
      for (final host in ['a', 'b', 'c']) {
        await store.saveServer(ServerConfig(host: host));
      }
      await store.saveServer(const ServerConfig(host: 'b2'), at: 1);
      await store.saveServer(const ServerConfig(host: 'a', password: 'new'));
      expect([for (final s in store.servers) s.host], ['a', 'b2', 'c']);
      expect((await store.server())!.password, 'new');
      await store.setActive(2);
      await store.removeServer(0);
      expect((await store.server())!.host, 'c');
      await store.removeServer(1); // The shown one
      expect((await store.server())!.host, 'b2');
      await store.removeServer(0);
      expect(await (await Store.open()).server(), isNull);
    });

    testWidgets('are listed, with the shown one chosen', (tester) async {
      final store = await Store.open();
      await store.saveServer(const ServerConfig(host: 'one'));
      await store.saveServer(const ServerConfig(host: 'two', folder: 'M'));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => serverMenu(context, store),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.pump();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.select);
      expect(find.text('two  ·  M'), findsOneWidget);
      expect(find.text('Add a server'), findsOneWidget);
      await press(LogicalKeyboardKey.select);
      expect(find.text('Use this server'), findsNothing); // It is the shown one
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await press(LogicalKeyboardKey.select);
      await press(LogicalKeyboardKey.arrowUp);
      await press(LogicalKeyboardKey.select);
      expect(find.text('Use this server'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.select);
      expect(tester.widget<SetupScreen>(find.byType(SetupScreen)).at, 0);
    });
  });

  test('only videos that came after the first scan are news', () async {
    final store = await Store.open();
    expect(store.noteVideos('x', ['a', 'b']), isEmpty);
    expect(store.noteVideos('x', ['a', 'b', 'c']).keys, ['c']);
    expect(store.noteVideos('x', ['c']).keys, ['c']);
    // Away for a while is not new
    expect((await Store.open()).noteVideos('x', ['a', 'b', 'c']).keys, ['c']);
    expect(store.noteVideos('y', ['a']), isEmpty);
  });

  test('a gauge keeps its last value for a few missed answers', () {
    final reader = StatusReader(_Fake([]));
    addTearDown(reader.dispose);
    expect(reader.keep('mem', null), isNull);
    expect(reader.keep('mem', {'percent': 80}), {'percent': 80});
    for (var i = 0; i < 3; i++) {
      expect(reader.keep('mem', null), {'percent': 80});
    }
    expect(reader.keep('mem', null), isNull); // Really gone
    expect(reader.keep('sensors', []), isNull);
  });

  group('search', () {
    late Library library;
    setUp(() async {
      library = await scan(
        _Fake([
          'M/Movies/The Lighthouse (2019).mkv', 'M/Movies/House.mkv', "M/Movies/Bob's House.mkv", //
          'M/Movies/Show A/Show.A.S01E01.Pilot.mkv', 'M/Movies/Show A/Show.A.S01E02.The.House.mkv',
          'M/Photos/House party/1.jpg',
        ]),
        'M',
      );
    });

    test('finds titles, episodes and albums, the closest first', () {
      final f = search(library, ' house ', (_) => null);
      expect([for (final t in f.titles) t.name], ['House', "Bob's House", 'The Lighthouse']);
      expect([for (final (_, v) in f.episodes) v.title], ['Show.A.S01E02.The.House']);
      expect(f.albums.single.name, 'House party');
      expect(search(library, 'bobs', (_) => null).titles, hasLength(1));
      expect(search(library, 'show a', (_) => null).episodes, isEmpty);
      expect(search(library, '!', (_) => null).titles, isEmpty);
    });

    test('knows the names of the catalogue', () {
      final info = TitleInfo({
        'id': 'x', 'name': 'Другой', //
        'videos': [
          {'season': 1, 'episode': 1, 'name': 'First steps'},
        ],
      });
      TitleInfo? of(MediaTitle t) => t.isSeries ? info : null;
      expect(search(library, 'другой', of).titles.single.name, 'Show A');
      expect(search(library, 'steps', of).episodes.single.$2.title, contains('E01'));
    });
  });

  test('a video on a pendrive finds its series without reading everything', () async {
    final stick = _Stick([
      '/usb/Lighthouse/Season 1/S01E01.mkv', '/usb/Lighthouse/Season 2/S02E01.mkv', //
      '/usb/Other/film.mkv', '/usb/Loose (2020).mkv',
    ]);
    final t = (await titleAround(stick, '/usb/Lighthouse/Season 1/S01E01.mkv'))!;
    expect((t.name, t.videos.length), ('Lighthouse', 2));
    expect(stick.opened, isNot(contains('/usb/Other')));
    expect((await titleAround(stick, '/usb/Loose (2020).mkv'))!.name, 'Loose');
    expect((await titleAround(stick, '/usb/Other/film.mkv'))!.name, 'Other');
    expect(await titleAround(stick, '/usb/Other/gone.mkv'), isNull);
  });

  test('details chosen by hand win over saved ones, and can be hidden', () async {
    final folder = Directory.systemTemp.createTempSync();
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/titles.json').writeAsStringSync(
      jsonEncode({
        'movie|Film|': {
          'at': 9999999999,
          'info': {'id': 'tt1', 'name': 'Wrong Film'},
        },
      }),
    );
    const film = MediaTitle(name: 'Film');
    final store = await Store.open();
    final catalog = Catalog(store: store, folder: folder);
    expect(catalog.of(film)!.name, 'Wrong Film');
    await catalog.choose(film, '');
    expect(catalog.of(film), isNull);
    // Not forgotten when the cache is cleaned
    folder.listSync().forEach((f) => f.deleteSync());
    expect(Catalog(store: await Store.open(), folder: folder).chosen(film), '');
  });

  group('the home screen', () {
    const files = ['M/Movies/Film A.mkv', 'M/Movies/Film C.mkv', 'M/Movies/Film D.mkv'];

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await settle(tester);
      }
    }

    Future<Store> open(WidgetTester tester, _Fake server) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      HomeScreen.rest = Duration.zero;
      addTearDown(() => HomeScreen.rest = const Duration(minutes: 5));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.aerofiles.tv/system'),
        (c) async => c.method == 'volumes' ? [] : null,
      );
      final store = await Store.open();
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, server: server),
        ),
      );
      await settle(tester);
      return store;
    }

    Future<void> comeBack(WidgetTester tester) async {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
    }

    List<String> tiles(WidgetTester tester) => [
      for (final t in tester.widgetList<Tile>(find.byType(Tile))) t.title,
    ];
    T? focused<T extends Widget>() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>();

    testWidgets('finds a new film by itself, and the focus stays on its film', (tester) async {
      final server = _Fake([...files]);
      await open(tester, server);
      expect(find.text('Recently added'), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused<Tile>()!.title, 'Film C');

      server.files = [...files, 'M/Movies/Film B.mkv'];
      await comeBack(tester);
      expect(find.text('Recently added'), findsOneWidget);
      expect(tiles(tester).where((t) => t == 'Film B'), hasLength(2));
      expect(focused<Tile>()!.title, 'Film C');

      // A folder that does not answer takes nothing away
      server.closed = 'M/Movies';
      await comeBack(tester);
      expect(tiles(tester), contains('Film B'));

      // The film with the focus is deleted: the remote still works
      server
        ..closed = ''
        ..files = ['M/Movies/Film A.mkv'];
      await comeBack(tester);
      expect(tiles(tester), isNot(contains('Film C')));
      await press(tester, LogicalKeyboardKey.arrowUp, 3);
      expect(focused<Pill>(), isNotNull);
    });

    testWidgets('shows what the server says is new at the first start', (tester) async {
      final server = _Fake([...files]);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      server.added.addAll({
        files[0]: now - 90 * 86400, files[1]: now - 5 * 86400, files[2]: now - 86400, //
      });
      await open(tester, server);
      expect(tiles(tester).take(2), ['Film D', 'Film C']);
    });

    testWidgets('does not read again when nobody is there or soon after', (tester) async {
      final server = _Fake([...files]);
      await open(tester, server);
      HomeScreen.rest = const Duration(minutes: 5);
      final reads = server.reads;
      await comeBack(tester);
      expect(server.reads, reads);
    });

    testWidgets('searches from its tab', (tester) async {
      await open(tester, _Fake([...files, 'M/Movies/Other.mkv']));
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight, 6);
      expect(find.textContaining('Press OK to search'), findsOneWidget);
      Future<void> ask(String text) async {
        await press(tester, LogicalKeyboardKey.select);
        await tester.enterText(find.byType(TextField), text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester);
      }

      await ask('nothing');
      expect(find.textContaining('Nothing is called'), findsOneWidget);
      expect(focused<Pill>()!.label, 'Search');
      await ask('other');
      expect(tiles(tester), ['Other']);
      expect(focused<Tile>()!.title, 'Other');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(DetailsScreen), findsOneWidget);
      expect(find.text('Fix details'), findsOneWidget);
    });

    testWidgets('the remote reaches Refresh', (tester) async {
      final server = _Fake([...files]);
      await open(tester, server);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight, 7);
      expect(focused<Pill>()!.label, 'Refresh');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused<Pill>()!.label, 'Settings');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused<Pill>()!.label, 'Refresh');
      final reads = server.reads;
      await press(tester, LogicalKeyboardKey.select);
      expect(server.reads, greaterThan(reads));
      expect(tiles(tester), hasLength(3));

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused<Pill>()!.label, 'Home');
    });

    testWidgets('an unfinished film on a pendrive goes on from here, while it is plugged in', (
      tester,
    ) async {
      final usb = Directory.systemTemp.createTempSync();
      addTearDown(() => usb.deleteSync(recursive: true));
      File('${usb.path}/Stick Film (2020).mkv').writeAsStringSync('x');
      await open(tester, _Fake([...files]));
      expect(find.text('Continue watching'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      var plugged = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.aerofiles.tv/system'),
        (c) async => switch (c.method) {
          'volumes' => [
            if (plugged)
              {'name': 'Stick', 'path': usb.path, 'removable': true, 'free': 1, 'total': 2},
          ],
          'storageAllowed' => true,
          _ => null,
        },
      );
      final store = await Store.open();
      Future<void> real() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(store: store, server: _Fake([...files])),
        ),
      );
      await real();
      expect(find.text('Continue watching'), findsNothing);
      // Watched from the control room, while another tab is shown
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await store.saveProgress(
        '${usb.path}/Stick Film (2020).mkv',
        const Duration(minutes: 40),
        const Duration(minutes: 100),
      );
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await real();
      expect(find.text('Continue watching'), findsOneWidget);
      expect(tiles(tester), contains('Stick Film'));
      plugged = false;
      System.changes.value++;
      await real();
      expect(tiles(tester), isNot(contains('Stick Film')));
      expect(tester.widget<Showcase>(find.byType(Showcase)).name, isNot('Stick Film'));
      expect(find.text('Continue watching'), findsNothing);
    });
  });
}
