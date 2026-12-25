import 'dart:io';

import 'package:aerofiles_tv/browse.dart';
import 'package:aerofiles_tv/files.dart';
import 'package:aerofiles_tv/server.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/transfer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A place whose files break off or shrink on the way.
class Broken extends LocalFiles {
  Broken(super.name, super.root, {this.short = false});
  final bool short;

  @override
  Stream<Uint8List> read(String path) async* {
    yield Uint8List(10);
    if (!short) throw const FileSystemException('gone', '', OSError('', 5));
  }
}

/// Answers at once, for tests of the screen.
class Quick extends LocalFiles {
  Quick(super.name, super.root);

  @override
  Future<List<Entry>> everything(String path) async => [
    for (final e in Directory(path).listSync())
      Entry(path: e.path, name: e.path.split('/').last, isFolder: e is Directory, size: 1),
  ]..sort(compareEntries);
  @override
  Future<bool> exists(String path) async =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
  @override
  Future<void> deleteFile(String path) async => File(path).deleteSync();
  @override
  Future<void> rename(String from, String to) async => File(from).renameSync(to);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalFiles tv, stick;

  File file(LocalFiles f, String path) => File('${f.root}/$path');
  void put(LocalFiles f, String path, [String text = 'x']) => file(f, path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  Future<Entry> entry(LocalFiles f, String name) async =>
      (await f.everything(f.root)).firstWhere((e) => e.name == name);
  List<String> tree(LocalFiles f) => [
    for (final e in Directory(f.root).listSync(recursive: true))
      e.path.substring(f.root.length + 1),
  ]..sort();

  setUp(() {
    temp = Directory.systemTemp.createTempSync('aerofiles');
    tv = LocalFiles('TV', (Directory('${temp.path}/tv')..createSync()).path);
    stick = LocalFiles('Stick', (Directory('${temp.path}/stick')..createSync()).path);
    Picked.now.value = null;
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('a folder is copied with everything in it, hidden files too', () async {
    put(tv, 'a/b/film.mkv', 'film');
    put(tv, 'a/.hidden');
    Directory('${tv.root}/a/empty').createSync();
    await Transfer().run(Picked(tv, [await entry(tv, 'a')], move: false), stick, stick.root);
    expect(tree(stick), ['a', 'a/.hidden', 'a/b', 'a/b/film.mkv', 'a/empty']);
    expect(file(stick, 'a/b/film.mkv').readAsStringSync(), 'film');
    expect(tree(tv), tree(stick));
  });

  test('nothing is overwritten', () async {
    put(tv, 'film.mkv', 'new');
    put(stick, 'film.mkv', 'old');
    for (var i = 0; i < 2; i++) {
      await Transfer().run(
        Picked(tv, [await entry(tv, 'film.mkv')], move: false),
        stick,
        stick.root,
      );
    }
    expect(tree(stick), ['film (2).mkv', 'film (3).mkv', 'film.mkv']);
    expect(file(stick, 'film.mkv').readAsStringSync(), 'old');
  });

  test('a move to another place takes the original away', () async {
    put(tv, 'a/b/film.mkv', 'film');
    await Transfer().run(Picked(tv, [await entry(tv, 'a')], move: true), stick, stick.root);
    expect(tree(tv), isEmpty);
    expect(file(stick, 'a/b/film.mkv').readAsStringSync(), 'film');
  });

  test('a move in the same place, and to where it already is', () async {
    put(tv, 'film.mkv');
    put(tv, 'to/film.mkv', 'old');
    await Transfer().run(
      Picked(tv, [await entry(tv, 'film.mkv')], move: true),
      tv,
      '${tv.root}/to',
    );
    expect(tree(tv), ['to', 'to/film (2).mkv', 'to/film.mkv']);
    await Transfer().run(Picked(tv, [await entry(tv, 'to')], move: true), tv, tv.root);
    expect(tree(tv), ['to', 'to/film (2).mkv', 'to/film.mkv']);
  });

  for (final short in [false, true]) {
    test('a move that fails keeps the original (short: $short)', () async {
      put(tv, 'a/film.mkv', 'a film with more than ten letters');
      final from = Broken('TV', tv.root, short: short);
      await expectLater(
        Transfer().run(Picked(from, [await entry(tv, 'a')], move: true), stick, stick.root),
        throwsA(anything),
      );
      expect(tree(tv), ['a', 'a/film.mkv']);
      expect(tree(stick), ['a']); // No half film
    });
  }

  test('a cancelled move keeps the original', () async {
    put(tv, 'a/1.mkv');
    put(tv, 'a/2.mkv');
    final t = Transfer();
    t.addListener(() {
      if (t.current == '2.mkv') t.cancel();
    });
    await expectLater(
      t.run(Picked(tv, [await entry(tv, 'a')], move: true), stick, stick.root),
      throwsA(isA<Cancelled>()),
    );
    expect(tree(tv), ['a', 'a/1.mkv', 'a/2.mkv']);
    expect(tree(stick), ['a', 'a/1.mkv']);
  });

  test('a folder does not go into itself', () async {
    put(tv, 'a/b/film.mkv');
    for (final move in [true, false]) {
      await expectLater(
        Transfer().run(Picked(tv, [await entry(tv, 'a')], move: move), tv, '${tv.root}/a/b'),
        throwsA(isA<Problem>()),
      );
    }
    expect(tree(tv), ['a', 'a/b', 'a/b/film.mkv']);
  });

  test('only the chosen folder is deleted', () async {
    put(tv, 'a/b/film.mkv');
    put(tv, 'ab/film.mkv');
    await Transfer().delete(tv, [await entry(tv, 'a')]);
    expect(tree(tv), ['ab', 'ab/film.mkv']);
  });

  test('a pendrive that can only be read says so', () {
    FileSystemException refused(String path) =>
        FileSystemException('Creation failed', path, const OSError('Permission denied', 13));
    expect(explain(refused('/storage/C04E/a'), changing: true), contains('NTFS'));
    expect(explain(refused('/storage/C04E/a')), isNot(contains('NTFS')));
    expect(explain(refused('/storage/emulated/0/a'), changing: true), isNot(contains('NTFS')));
  });

  test('names that a pendrive cannot hold', () {
    expect(badName('My film (2).mkv'), isNull);
    for (final bad in ['', '..', 'a/b', 'a:b', 'what?', 'end.']) {
      expect(badName(bad), isNotNull, reason: bad);
    }
  });

  testWidgets('delete with the remote asks first, and Cancel has the focus', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    put(tv, 'a.txt');
    put(tv, 'b.txt');
    final store = await Store.open();
    await tester.pumpWidget(
      MaterialApp(
        home: BrowseScreen(store: store, files: Quick('TV', tv.root), path: tv.root),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
    }

    Future<void> askDelete() async {
      await press(LogicalKeyboardKey.arrowRight);
      expect(find.text('Rename'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowDown, 4);
      await press(LogicalKeyboardKey.select);
    }

    await press(LogicalKeyboardKey.arrowDown);
    await askDelete();
    expect(find.text('Delete "b.txt"?'), findsOneWidget);
    expect(find.textContaining('From TV.'), findsOneWidget);
    await press(LogicalKeyboardKey.select); // Cancel
    expect(tree(tv), ['a.txt', 'b.txt']);

    await askDelete();
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    expect(tree(tv), ['a.txt']);
    expect(find.text('b.txt'), findsNothing);

    // The rows are new, and the remote still works on them
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    expect(find.text('Copy 1 item here'), findsOneWidget);
  });

  testWidgets('a long folder scrolls along with the focus', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    for (var i = 1; i <= 40; i++) {
      put(tv, 'file $i.txt');
    }
    final store = await Store.open();
    await tester.pumpWidget(
      MaterialApp(
        home: BrowseScreen(store: store, files: Quick('TV', tv.root), path: tv.root),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byType(ListView));
    Future<void> go(LogicalKeyboardKey key, int times) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final row = FocusManager.instance.primaryFocus!.rect;
        expect(row.top >= list.top - 1 && row.bottom <= list.bottom + 1, isTrue, reason: '$i $row');
      }
    }

    await go(LogicalKeyboardKey.arrowDown, 39);
    expect(find.text('file 40.txt').hitTestable(), findsOneWidget);
    await go(LogicalKeyboardKey.arrowUp, 39);
    expect(find.text('file 1.txt').hitTestable(), findsOneWidget);

    // Held down, the scrolling keeps up
    for (final (key, last) in [
      (LogicalKeyboardKey.arrowDown, 'file 40.txt'),
      (LogicalKeyboardKey.arrowUp, 'file 1.txt'),
    ]) {
      for (var i = 0; i < 39; i++) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final row = FocusManager.instance.primaryFocus!.rect;
        expect(
          row.top > list.top - 110 && row.bottom < list.bottom + 110,
          isTrue,
          reason: '$i $row',
        );
      }
      await tester.pumpAndSettle();
      expect(find.text(last).hitTestable(), findsOneWidget);
    }
  });
}
