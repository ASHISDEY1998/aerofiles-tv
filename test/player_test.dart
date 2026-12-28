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
  @override
  Future<void> get waitForPlayerInitialization async {}
  Future<void> setProperty(String k, String v, {bool waitForInitialization = true}) async {}
  Future<String> getProperty(String k, {bool waitForInitialization = true}) async =>
      k == 'vo-configured' ? 'yes' : '0';
  Future<void> command(List<String> c) async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Player extends Fake implements Player {
  final playing = StreamController<bool>.broadcast(), ended = StreamController<bool>.broadcast();
  final opened = <String>[];
  Completer<void>? slow; // The next video stays in the middle of opening

  @override
  PlatformPlayer? get platform => _Native();
  @override
  PlayerState state = const PlayerState();
  @override
  late final PlayerStream stream = PlayerStream(
    const Stream.empty(),
    playing.stream,
    ended.stream,
    const Stream.empty(), //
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

  Future<void> start(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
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
      calls.add(call.arguments is bool ? '${call.method} ${call.arguments}' : call.method);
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
