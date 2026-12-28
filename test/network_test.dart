import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aerofiles_tv/info.dart';
import 'package:aerofiles_tv/library.dart';
import 'package:aerofiles_tv/photos.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/status.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/transfer.dart';
import 'package:aerofiles_tv/update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One point.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _Files extends Server {
  _Files() : super(const ServerConfig(host: 'x', folder: 'M'));
  @override
  ImageProvider picture(String path) => MemoryImage(_png);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null); // Really over the network, but only on this computer

  Future<HttpServer> serve(void Function(HttpRequest) answer) async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen(answer);
    return server;
  }

  Future<bool> shows(ImageProvider picture) {
    final done = Completer<bool>();
    final stream = picture.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void end(bool good) {
      if (!done.isCompleted) done.complete(good);
      stream.removeListener(listener);
    }

    listener = ImageStreamListener((_, _) => end(true), onError: (_, _) => end(false));
    stream.addListener(listener);
    return done.future.timeout(const Duration(seconds: 5));
  }

  test('a poster that failed is tried again', () async {
    final waits = SavedPicture.waits;
    addTearDown(() => SavedPicture.waits = waits);
    SavedPicture.waits = [Duration.zero, Duration.zero];
    final answers = [503, 200, 404, 200];
    final web = await serve((r) async {
      r.response.statusCode = answers.removeAt(0);
      if (r.response.statusCode == 200) r.response.add(_png);
      await r.response.close();
    });
    final url = 'http://127.0.0.1:${web.port}/${DateTime.now().microsecondsSinceEpoch}';
    addTearDown(() async {
      await for (final f in Directory.systemTemp.list()) {
        if (f is File && f.path.contains('_127_0_0_1_${web.port}_')) await f.delete();
      }
    });
    expect(await shows(SavedPicture('$url/a')), isTrue); // By itself
    expect(await shows(SavedPicture('$url/b')), isFalse); // Not there: not asked again at once
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await shows(SavedPicture('$url/b')), isTrue); // But the next time it is shown
  });

  test('gauges go on when the server takes a question and never answers', () async {
    final patience = StatusReader.patience;
    addTearDown(() => StatusReader.patience = patience);
    StatusReader.patience = const Duration(milliseconds: 50);
    var asked = 0;
    final glances = await HttpServer.bind('127.0.0.1', StatusReader.port);
    addTearDown(() => glances.close(force: true));
    glances.listen((_) => asked++);
    final reader = StatusReader(_Local(), withStorage: false);
    addTearDown(reader.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(asked, 3);
    await reader.read().timeout(const Duration(seconds: 2));
    expect(asked, 6);
    expect(reader.value!.isEmpty, isTrue);
  });

  test('the update check gives up, and does not blame the server', () async {
    final web = await serve((_) {}); // Never answers
    await expectLater(
      findUpdate(
        '1.0.0',
        beta: false,
        feed: 'http://127.0.0.1:${web.port}/',
        patience: const Duration(milliseconds: 50),
      ),
      throwsA(isA<Problem>().having((p) => p.text, 'text', contains('internet'))),
    );
  });

  test('two galleries keep each other\'s film details', () async {
    final folder = Directory.systemTemp.createTempSync();
    addTearDown(() => folder.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final home = Catalog(store: store, folder: folder);
    final drive = Catalog(store: store, folder: folder);
    // Without details, as this needs no internet
    await Future.wait([
      home.choose(const MediaTitle(name: 'A'), ''),
      drive.choose(const MediaTitle(name: 'B'), ''),
    ]);
    final saved = jsonDecode(File('${folder.path}/titles.json').readAsStringSync()) as Map;
    expect(saved.keys, unorderedEquals(['movie|A|', 'movie|B|']));
  });

  testWidgets('a slideshow keeps the TV awake, and only while it runs', (tester) async {
    final awake = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.aerofiles.tv/system'),
      (call) async {
        if (call.method == 'stayAwake') awake.add(call.arguments);
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoScreen(
          files: _Files(),
          photos: const [Entry(path: 'M/1.png', name: '1.png', isFolder: false)],
          first: 0,
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
    }
    expect(awake, [true, false, true]);
    await tester.pumpWidget(const SizedBox());
    expect(awake, [true, false, true, false]);
  });
}

class _Local extends Server {
  _Local() : super(const ServerConfig(host: '127.0.0.1'));
}
