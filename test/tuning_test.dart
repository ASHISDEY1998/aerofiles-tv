import 'package:aerofiles_tv/controls.dart';
import 'package:aerofiles_tv/player_settings.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/tuning.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('every picture shape', () {
    const screen = Size(1920, 1080), film = Size(1280, 536), old = Size(640, 480);
    expect(placeVideo(screen, film, 0), [0, 138, 1920, 804]);
    expect(placeVideo(screen, film, 1), [-330, 0, 2579, 1080]);
    expect(placeVideo(screen, film, 2), [0, 0, 1920, 1080]);
    expect(placeVideo(screen, old, 3), [0, 0, 1920, 1080]);
    expect(placeVideo(screen, film, 4), [240, 0, 1440, 1080]);
    expect(placeVideo(screen, old, 6), [640, 300, 640, 480]);
    // Larger than the screen: as large as fits
    expect(placeVideo(screen, const Size(3840, 2160), 6), [0, 0, 1920, 1080]);
    expect(mpvShape(0)['video-aspect-override'], '-1');
  });

  test('the refresh rate that fits a video', () {
    ScreenMode mode(int id, double rate, [int width = 3840]) => ScreenMode(id, width, 2160, rate);
    final all = [
      mode(1, 60.000004), mode(2, 59.94006), mode(3, 50), mode(4, 48.000004), //
      mode(5, 120.00001), mode(6, 119.88013), mode(7, 100), mode(8, 23.976, 1920),
    ];
    int? id(double fps, [int now = 0]) => modeFor(fps, all[now], all)?.id;
    expect(id(24), 4);
    expect(id(23.976), 6);
    expect(id(25), 3);
    expect(id(29.97), 2);
    expect(id(30), isNull); // 60 is right already
    expect(id(24, 4), isNull); // So is 120
    expect(id(0), isNull);
    expect(id(double.nan), isNull);
    expect(modeFor(24, all.first, [all.first]), isNull); // A TV with 60 only
  });

  test('video information', () {
    final facts = Map.fromEntries([
      for (final (name, value) in videoFacts({
        'video-params/w': '3840', 'video-params/h': '2160', 'video-params/gamma': 'pq', //
        'video-format': 'hevc', 'hwdec-current': 'mediacodec', 'container-fps': '23.976024',
        'audio-codec-name': 'eac3', 'audio-params/channel-count': '6',
        'audio-params/samplerate': '48000', 'video-bitrate': '',
      }))
        MapEntry(name, value),
    ]);
    expect(facts, {
      'Resolution': '3840 × 2160',
      'Video format': 'HEVC',
      'HDR': 'HDR10',
      'Decoder': 'Video chip',
      'Frames per second': '23.976',
      'Sound': 'EAC3 · 5.1 · 48 kHz',
    });
    expect(videoFacts(const {}), isEmpty);
  });

  test('choices are kept, and nonsense does no harm', () async {
    SharedPreferences.setMockInitialValues({'subtitleSize': 2, 'jump': 99, 'audioDelay': 9000});
    final store = await Store.open();
    expect(store.tune(Tune.subtitleSize), 2); // As 1.4 saved it
    expect(store.tune(Tune.jump), 3);
    expect(store.audioDelay, 500);
    expect(store.tune(Tune.speed), 2);
    await store.setTune(Tune.speed, 4);
    expect((await Store.open()).tune(Tune.speed), 4);
    expect(speeds.length, Tune.speed.names.length);
    expect(jumps.length, Tune.jump.names.length);
    expect(volumes.length, Tune.boost.names.length);
    expect(speeds[Tune.speed.first], 1);
    expect(seekStep(0, jumps[Tune.jump.first]), 10);
    expect([0, 8, 20].map((n) => seekStep(n, 30)), [30, 90, 180]);
    expect((delayText(0), delayText(150), delayText(-50)), ('None', '+0.15 s', '-0.05 s'));
  });

  testWidgets('the remote reaches and changes every player setting', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'subtitles': 'Urdu'});
    final store = await Store.open();
    await tester.pumpWidget(MaterialApp(home: PlayerSettingsScreen(store)));
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    const ok = LogicalKeyboardKey.select, down = LogicalKeyboardKey.arrowDown;
    await press(ok); // Picture shape
    await press(down);
    await press(ok);
    expect(store.tune(Tune.shape), 1);
    for (var i = 0; i < 4; i++) {
      await press(down);
    }
    await press(ok); // Sound delay
    await press(down);
    await press(ok);
    expect(store.audioDelay, 50);
    for (var i = 0; i < 3; i++) {
      await press(down);
    }
    await press(ok); // Subtitle language: the chosen one is far down the list, and has the focus
    await press(LogicalKeyboardKey.arrowUp);
    await press(ok);
    expect(store.subtitleLanguage, 'Telugu');
    for (var i = 0; i < 5; i++) {
      await press(down);
    }
    await press(ok); // Intros
    expect(store.tune(Tune.intros), 1);
    await press(down);
    await press(down);
    await press(ok);
    await press(down);
    await press(ok);
    expect(store.tune(Tune.speed), 3);
  });
}
