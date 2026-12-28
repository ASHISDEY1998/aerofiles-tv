import 'dart:async';

import 'package:aerofiles_tv/motion.dart';
import 'package:aerofiles_tv/player.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// mpv, as far as the player screen talks to it.
class _Native implements PlatformPlayer {
  final set = <String, String>{}, has = <String, String>{'vo-configured': 'yes'};
  @override
  Future<void> get waitForPlayerInitialization async {}
  Future<void> setProperty(String k, String v, {bool waitForInitialization = true}) async =>
      set[k] = v;
  Future<String> getProperty(String k, {bool waitForInitialization = true}) async => has[k] ?? '0';
  Future<void> command(List<String> c) async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Player extends Fake implements Player {
  final playing = StreamController<bool>.broadcast(), ended = StreamController<bool>.broadcast();
  final opened = <String>[];
  Completer<void>? slow; // The next video stays in the middle of opening

  final native = _Native();
  final length = StreamController<Duration>.broadcast(),
      moved = StreamController<Duration>.broadcast();
  final sought = <int>[];
  int pauses = 0;
  double? rate;

  @override
  PlatformPlayer? get platform => native;
  @override
  Future<void> seek(Duration to) async => sought.add(to.inSeconds);
  @override
  Future<void> pause() async => pauses++;
  @override
  Future<void> setRate(double to) async => rate = to;
  @override
  PlayerState state = const PlayerState();
  @override
  late final PlayerStream stream = PlayerStream(
    const Stream.empty(),
    playing.stream,
    ended.stream,
    moved.stream,
    length.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
  );

  void at(int position, int length) => state = PlayerState(
    playing: true,
    position: Duration(seconds: position),
    duration: Duration(seconds: length),
  );

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add((playable as Media).uri);
    await slow?.future;
    state = const PlayerState();
  }

  @override
  Future<void> dispose() async {}
}

class _Files extends Server {
  _Files() : super(const ServerConfig(host: 'x', folder: 'M'));
  @override
  Future<void> start() async {}
  @override
  String address(String path) => path;
  @override
  Future<List<Entry>> list(String path) async => [];
}

const _videos = [
  Entry(path: 'M/1.mkv', name: '1.mkv', isFolder: false),
  Entry(path: 'M/2.mkv', name: '2.mkv', isFolder: false),
  Entry(path: 'M/3.mkv', name: '3.mkv', isFolder: false),
];

void main() {
  late List<_Player> players;
  late List<String> calls;
  late Store store;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  void play(WidgetTester tester, Entry video) => Navigator.push(
    tester.element(find.text('home', skipOffstage: false)),
    curtain<void>(PlayerScreen(store: store, files: _Files(), videos: _videos, first: video)),
  );

  Future<void> start(WidgetTester tester, [Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    store = await Store.open();
    players = [];
    calls = [];
    final real = PlayerScreen.newPlayer;
    addTearDown(() => PlayerScreen.newPlayer = real);
    PlayerScreen.newPlayer = (_) {
      players.add(_Player());
      return players.last;
    };
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final value = call.arguments;
      calls.add(value is bool || value is int ? '${call.method} $value' : call.method);
      if (call.method == 'screenModes') {
        return [
          for (final (id, rate) in [(1, 60.0), (1, 60.0), (3, 50.0), (4, 48.0)])
            [id, 3840, 2160, rate],
        ];
      }
      if (call.method == 'videoOpen') {
        // Android answers a little later with the screen area
        Timer(const Duration(milliseconds: 20), () {
          messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(const MethodCall('videoSurface', 7)),
            (_) {},
          );
        });
      }
      return null;
    });
    await tester.pumpWidget(const MaterialApp(home: Text('home')));
    play(tester, _videos.first);
    await settle(tester);
    expect(players.single.opened, ['M/1.mkv']);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('another video can be opened right after Back', (tester) async {
    await start(tester);
    calls.clear();
    Navigator.pop(tester.element(find.byType(PlayerScreen)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60)); // Still fading out
    play(tester, _videos[1]);
    await settle(tester);
    expect(players[1].opened, ['M/2.mkv']);
    expect(find.textContaining('try again'), findsNothing);
    // The old one lets go of the screen before the new one takes it
    expect(calls.where((c) => c == 'videoOpen' || c == 'videoClose'), ['videoClose', 'videoOpen']);
    await leave(tester);
  });

  testWidgets('the position never goes to another video', (tester) async {
    await start(tester);
    final player = players.single..at(990, 1000);
    player.slow = Completer();
    player.ended.add(true);
    await settle(tester);
    expect(player.opened.last, 'M/2.mkv');
    expect(store.watched, {'M/1.mkv'});
    // Old numbers are still there: not the end of the second one, and not its position
    player.ended.add(true);
    await tester.pump(const Duration(seconds: 16));
    expect(player.opened, ['M/1.mkv', 'M/2.mkv']);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    player.slow!.complete();
    player.slow = null;
    await settle(tester);
    expect(player.opened.last, 'M/3.mkv');
    expect(store.watched, {'M/1.mkv'});
    expect(store.progress, isEmpty);
    player.at(100, 1000);
    Navigator.pop(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    expect(store.progress.keys, ['M/3.mkv']);
    await leave(tester);
  });

  testWidgets('the end of the last video closes the player and an open panel', (tester) async {
    await start(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    await settle(tester);
    final player = players.single..at(990, 1000);
    showDialog<void>(
      context: tester.element(find.byType(PlayerScreen)),
      builder: (_) => const Text('panel'),
    );
    await settle(tester);
    expect(find.text('panel'), findsOneWidget);
    player.ended.add(true);
    await settle(tester);
    expect(find.text('panel'), findsNothing);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a paused video lets the TV sleep', (tester) async {
    await start(tester);
    calls.clear();
    players.single.playing.add(false);
    await tester.pump();
    expect(calls, contains('videoAwake false'));
    players.single.playing.add(true);
    await tester.pump();
    expect(calls, contains('videoAwake true'));
    await leave(tester);
  });

  testWidgets('the saved settings reach the video engine', (tester) async {
    await start(tester, {
      'boost': 2, 'passthrough': 1, 'audioDelay': 150, 'speed': 3, 'jump': 3, //
      'decoder': 1, 'shape': 4,
    });
    final player = players.single, set = player.native.set;
    expect(set['volume'], '126');
    expect(set['audio-spdif'], 'ac3,eac3,dts');
    expect(set['audio-delay'], '0.15');
    expect((set['vo'], set['hwdec']), ('gpu', 'no'));
    expect(double.parse(set['video-aspect-override']!), closeTo(4 / 3, 0.001));
    expect(player.rate, 1.25);
    player.at(100, 1000);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(seconds: 1));
    expect(player.sought, [130]);
    await leave(tester);
  });

  testWidgets('without choices everything is as it was', (tester) async {
    await start(tester);
    final player = players.single, set = player.native.set;
    expect((set['volume'], set['audio-spdif'], set['audio-delay']), ('100', '', '0.0'));
    expect((set['vo'], set['hwdec']), ('mediacodec_embed', 'mediacodec'));
    expect((set['panscan'], set['keepaspect'], set['video-unscaled']), ('0', 'yes', 'no'));
    expect(player.rate, isNull);
    player.native.has['container-fps'] = '25';
    player.length.add(const Duration(seconds: 1000));
    await settle(tester);
    expect(calls.where((c) => c.startsWith('screenMode')), isEmpty);
    await leave(tester);
  });

  testWidgets('the refresh rate follows the video, and goes back at the end', (tester) async {
    await start(tester, {'refresh': 1});
    players.single.native.has['container-fps'] = '25.0';
    players.single.length.add(const Duration(seconds: 1000));
    await settle(tester);
    expect(calls, contains('screenMode 3'));
    // The TV still names 60, as a TCL does: the next video must not be left with 50
    players.single.native.has['container-fps'] = '30';
    players.single.length.add(const Duration(seconds: 900));
    await settle(tester);
    Navigator.pop(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    expect(calls.where((c) => c.startsWith('screenMode ')), [
      'screenMode 3',
      'screenMode 1',
      'screenMode 0',
    ]);
    await leave(tester);
  });

  testWidgets('an intro is skipped by itself, but only once', (tester) async {
    await start(tester, {'intros': 1});
    final player = players.single;
    player.native.has.addAll({
      'chapter-list/count': '2',
      'chapter-list/0/title': 'Opening',
      'chapter-list/0/time': '0',
      'chapter-list/1/title': 'Part 1',
      'chapter-list/1/time': '90',
    });
    player.at(1, 1500);
    player.length.add(const Duration(seconds: 1500));
    await settle(tester);
    player.moved.add(const Duration(seconds: 1));
    await settle(tester);
    expect(player.sought, [90]);
    player.at(5, 1500);
    player.moved.add(const Duration(seconds: 5)); // Went back to see it
    await settle(tester);
    expect(player.sought, [90]);
    expect(find.text('Skip intro'), findsOneWidget);
    await leave(tester);
  });

  Future<void> openMore(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    await tester.tap(find.byIcon(Icons.tune));
    await settle(tester);
  }

  testWidgets('repeat one, and repeat all', (tester) async {
    await start(tester);
    final player = players.single;
    await openMore(tester);
    await tester.tap(find.text('Repeat'));
    await settle(tester);
    expect(find.text('This video'), findsOneWidget);
    player.at(999, 1000);
    player.ended.add(true);
    await settle(tester);
    expect(player.opened, ['M/1.mkv', 'M/1.mkv']);
    await openMore(tester);
    await tester.tap(find.text('Repeat'));
    await settle(tester);
    expect(find.text('All videos here'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      player.at(999, 1000);
      player.ended.add(true);
      await settle(tester);
    }
    expect(player.opened.skip(2), ['M/2.mkv', 'M/3.mkv', 'M/1.mkv']);
    await leave(tester);
  });

  testWidgets('the sleep timer pauses, or stops after this video', (tester) async {
    await start(tester);
    final player = players.single..at(100, 5000);
    await openMore(tester);
    await tester.tap(find.text('Sleep timer'));
    await settle(tester);
    await tester.tap(find.text('15 minutes'));
    await settle(tester);
    expect(find.text('In 15 min'), findsOneWidget);
    await tester.pump(const Duration(minutes: 14));
    expect(player.pauses, 0);
    await tester.pump(const Duration(minutes: 2));
    expect(player.pauses, 1);
    expect(store.progress.keys, ['M/1.mkv']);
    await tester.tap(find.text('Sleep timer'));
    await settle(tester);
    await tester.tap(find.text('After this video'));
    await settle(tester);
    player.at(4990, 5000);
    player.ended.add(true);
    await settle(tester);
    expect(player.opened, ['M/1.mkv']);
    expect(find.byType(PlayerScreen), findsNothing);
    await leave(tester);
  });

  testWidgets('cameras: the arrows change the camera, and nothing is remembered', (tester) async {
    await start(tester);
    await leave(tester);
    players.clear();
    await tester.pumpWidget(const MaterialApp(home: Text('home')));
    Navigator.push(
      tester.element(find.text('home')),
      curtain<void>(
        PlayerScreen(
          store: store,
          files: _Files(),
          videos: _videos,
          first: _videos.first,
          live: true,
        ),
      ),
    );
    await settle(tester);
    final player = players.single..at(40, 60);
    expect(find.text('LIVE'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(player.opened, ['M/1.mkv', 'M/2.mkv']);
    player.at(59, 60);
    player.ended.add(true); // The connection was lost: stays, and OK opens it again
    await settle(tester);
    expect(find.textContaining('The live picture stopped'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(player.opened.last, 'M/2.mkv');
    expect(player.opened, hasLength(3));
    await tester.pump(const Duration(seconds: 16));
    expect(store.progress, isEmpty);
    expect(store.watched, isEmpty);
    await leave(tester);
  });
}
