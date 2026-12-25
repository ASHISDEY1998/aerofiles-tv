import 'package:aerofiles_tv/control.dart';
import 'package:aerofiles_tv/home.dart';
import 'package:aerofiles_tv/look.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/setup.dart';
import 'package:aerofiles_tv/status.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _files = [
  'M/Movies/First Film (2020).mkv', 'M/Movies/Second Film (2021).mkv', //
  'M/Movies/Film C.mkv', 'M/Movies/Film D.mkv', 'M/Movies/Film E.mkv', 'M/Movies/Film F.mkv',
  'M/Movies/Show A/Show.A.S01E01.mkv', 'M/Movies/Show A/Show.A.S01E02.mkv',
  'M/Photos/Trip/one.jpg', 'M/Photos/Trip/two.jpg',
];

class _Fake extends Server {
  _Fake() : super(const ServerConfig(host: 'x', folder: 'M'));

  @override
  Future<void> start() async {}
  @override
  Future<void> close() async {}
  @override
  Future<List<Disk>> space() async => const [Disk('Videos', 1000 << 30, 250 << 30)];
  @override
  String address(String path) => 'http://127.0.0.1:1/x';
  @override
  Future<List<Entry>> everything(String path) async {
    final found = <String, bool>{};
    for (final f in _files) {
      if (!f.startsWith('$path/')) continue;
      final rest = f.substring(path.length + 1).split('/');
      found[rest.first] = rest.length > 1;
    }
    return [
      for (final e in found.entries)
        Entry(path: '$path/${e.key}', name: e.key, isFolder: e.value, size: 1),
    ];
  }
}

void main() {
  late List<String> exits;

  Future<void> open(WidgetTester tester, {Server? server}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    exits = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.aerofiles.tv/system'), (c) async {
      if (c.method != 'volumes') return null;
      return [
        {'name': 'x', 'path': '/tv', 'removable': false, 'free': 5 << 30, 'total': 9 << 30},
        {'name': 'Stick', 'path': '/usb', 'removable': true, 'free': 1 << 30, 'total': 2 << 30},
      ];
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'SystemNavigator.pop') exits.add(c.method);
      return null;
    });
    final store = await Store.open();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: store, server: server),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  List<String> tiles(WidgetTester tester) => [
    for (final t in tester.widgetList<Tile>(find.byType(Tile))) t.title,
  ];
  T? focused<T extends Widget>() =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>();

  testWidgets('tabs switch without OK, and show only their own', (tester) async {
    await open(tester, server: _Fake());
    expect(focused<Tile>(), isNotNull); // Opens on the films, ready to choose
    expect(tiles(tester), containsAll(['First Film', 'Show A']));

    final room = tester.state(find.byType(ControlRoom));
    final tab = tester.state(find.widgetWithText(Pill, 'Control room'));
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused<Pill>()!.label, 'Home');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(tiles(tester), hasLength(6));
    expect(tiles(tester), isNot(contains('Show A')));
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(tiles(tester), ['Show A']);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(tiles(tester), ['one', 'two']);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Movies'), findsNWidgets(2)); // The tab, and the folder
    expect(focused<Pill>()!.label, 'Folders');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('TV storage'), findsOneWidget);
    expect(find.text('Stick'), findsOneWidget);
    expect(find.text('Install apps'), findsOneWidget);
    expect(focused<Pill>()!.label, 'Control room');
    // Not new ones: they would forget the pendrives and the highlight
    expect(tester.state(find.byType(ControlRoom)), same(room));
    expect(tester.state(find.widgetWithText(Pill, 'Control room')), same(tab));
  });

  testWidgets('the control room shows the server, and the settings choose the gauges', (
    tester,
  ) async {
    await open(tester, server: _Fake());
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight, 5);
    expect(find.text('Server status'), findsOneWidget);
    expect(find.text('Videos'), findsOneWidget);
    expect(find.text('250.0 GB free of 1000.0 GB'), findsOneWidget);
    expect(find.textContaining('Glances'), findsOneWidget); // It does not answer here
    await press(tester, LogicalKeyboardKey.arrowDown, 3); // The panel, the files, the tools
    expect(tester.getRect(find.text('Install apps')).bottom, lessThan(540));
    await press(tester, LogicalKeyboardKey.arrowUp, 2);
    await tester.pump(const Duration(milliseconds: 300)); // It starts a frame later
    expect(tester.getRect(find.text('Server status')).top, greaterThan(64));
    await press(tester, LogicalKeyboardKey.arrowUp);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.byType(StatusPanel), findsNothing); // And it stops asking
    expect(find.text('CPU use'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Server videos only'), findsOneWidget);
    for (final g in Gauge.values) {
      expect(find.text(g.label), findsOneWidget);
    }
    final store = await Store.open();
    expect(Gauge.values.where(store.shows), [Gauge.temperature, Gauge.cpu]);
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    await press(tester, LogicalKeyboardKey.select);
    expect(Gauge.values.where(store.shows), [Gauge.temperature]);

    expect(PlayerGauges.of(store, fromServer: true), isNotNull);
    expect(PlayerGauges.of(store, fromServer: false), isNull);
    await store.setGauges(GaugeMode.always);
    expect(PlayerGauges.of(store, fromServer: false), isNotNull);
    await store.setShows(Gauge.temperature, false);
    expect(PlayerGauges.of(store, fromServer: true), isNull); // Nothing left to show

    // Off again: the others go away
    await press(tester, LogicalKeyboardKey.arrowUp, 2);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowUp, 3);
    await press(tester, LogicalKeyboardKey.select);
    expect(store.gauges, GaugeMode.off);
    expect(find.text('CPU use'), findsNothing);
  });

  testWidgets('up from the last film comes back to its own tab', (tester) async {
    await open(tester, server: _Fake());
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight, 3);
    await press(tester, LogicalKeyboardKey.arrowDown); // The second row
    expect(focused<Tile>()!.title, isNot(isEmpty));
    await press(tester, LogicalKeyboardKey.arrowUp, 2);
    expect(focused<Pill>()!.label, 'Movies');
  });

  testWidgets('Back goes to the tab, then Home, then out', (tester) async {
    await open(tester, server: _Fake());
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight, 2);
    await press(tester, LogicalKeyboardKey.arrowDown);
    for (final where in ['Series', 'Home']) {
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(focused<Pill>()!.label, where);
      expect(exits, isEmpty);
    }
    await tester.binding.handlePopRoute();
    expect(exits, hasLength(1));
  });

  testWidgets('without a server the control room opens', (tester) async {
    await open(tester);
    expect(find.text('Connect a server'), findsOneWidget);
    expect(find.text('Movies'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused<Pill>(), isNull);
  });

  testWidgets('the saved server can be edited and deleted', (tester) async {
    SharedPreferences.setMockInitialValues({'host': 'nas', 'user': 'me', 'beta': true});
    final store = await Store.open();
    final config = (await store.server())!;
    Future<void> menu() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => serverMenu(context, store, config),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.pump();
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Server nas'), findsOneWidget);
    }

    await menu();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SetupScreen), findsOneWidget);
    expect(find.text('me'), findsOneWidget);

    // Delete asks first, with Cancel selected
    await menu();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.select);
    expect(await store.server(), isNotNull);

    await menu();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(await store.server(), isNull);
    expect(store.beta, isTrue);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('details typed for a new server survive leaving the screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    const saved = ServerConfig(host: 'nas', folder: '', user: '', password: '');
    Future<void> show([ServerConfig? config]) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: SetupScreen(store: store, config: config),
        ),
      );
      await tester.pump();
    }

    Future<void> type(String text) async {
      await press(tester, LogicalKeyboardKey.select);
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await show();
    await type('10.0.0.5');
    await show();
    expect(find.text('10.0.0.5'), findsOneWidget);
    // Editing a saved server always starts from what is saved
    await show(saved);
    expect(find.text('nas'), findsOneWidget);
    await type('other');
    await show(saved);
    expect(find.text('nas'), findsOneWidget);
  });
}
