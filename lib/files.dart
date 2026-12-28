import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'server.dart';
import 'stills.dart';
import 'system.dart';

/// A place with files: the TV, a pendrive or the server. All of them work the same way.
abstract class Files {
  String get name;

  /// The top folder. Nothing above it is shown.
  String get root;

  /// Needed once before [address].
  Future<void> start() async {}

  /// Folders, videos, pictures and subtitles.
  Future<List<Entry>> list(String path);

  /// Everything, hidden files too.
  Future<List<Entry>> everything(String path);

  /// Where the player finds a file.
  String address(String path);

  /// The same, once it is ready to be played.
  Future<String> open(String path) async {
    await start();
    return address(path);
  }

  ImageProvider picture(String path);

  /// What a tile shows for a photo or video. Null when that would take too long.
  ImageProvider? look(Entry e) => isImage(e.name) ? picture(e.path) : null;

  /// Files move inside one volume without being copied.
  String volume(String path);

  /// Whether files can be put into this folder. The list of shares is not a folder.
  bool canHold(String path) => path.isNotEmpty;

  Future<int?> freeSpace(String path) async => null;
  Future<bool> exists(String path);
  Future<int> size(String path);
  Stream<Uint8List> read(String path);
  Future<void> write(String path, Stream<Uint8List> data);
  Future<void> makeFolder(String path);
  Future<void> rename(String from, String to);
  Future<void> deleteFile(String path);

  /// Only an empty one.
  Future<void> deleteFolder(String path);
}

/// Folders first, then by name.
int compareEntries(Entry a, Entry b) {
  if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
  return compareNames(a.name, b.name);
}

/// The TV's own storage or a pendrive.
class LocalFiles extends Files {
  LocalFiles(this.name, this.root);

  @override
  final String name;
  @override
  final String root;

  @override
  Future<List<Entry>> everything(String path) async {
    final found = <Entry>[];
    await for (final e in Directory(path).list(followLinks: false)) {
      if (e is Link) continue;
      final folder = e is Directory;
      var size = 0;
      if (!folder) {
        try {
          size = await File(e.path).length();
        } on FileSystemException catch (_) {} // Gone in the meantime, or protected
      }
      found.add(Entry(path: e.path, name: e.path.split('/').last, isFolder: folder, size: size));
    }
    return found..sort(compareEntries);
  }

  @override
  Future<List<Entry>> list(String path) async => [
    for (final e in await everything(path))
      if (!e.name.startsWith('.') &&
          (e.isFolder || isVideo(e.name) || isImage(e.name) || isSubtitle(e.name)))
        e,
  ];

  @override
  String address(String path) => Uri.file(path).toString();
  @override
  ImageProvider picture(String path) => FileImage(File(path));
  @override
  ImageProvider? look(Entry e) => super.look(e) ?? (isVideo(e.name) ? VideoStill(e.path) : null);
  @override
  String volume(String path) => root;
  @override
  Future<int?> freeSpace(String path) => System.freeSpace(path);

  @override
  Future<bool> exists(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound;
  @override
  Future<int> size(String path) => File(path).length();

  @override
  Stream<Uint8List> read(String path) async* {
    final file = await File(path).open();
    try {
      while (true) {
        final bytes = await file.read(1 << 20);
        if (bytes.isEmpty) return;
        yield bytes;
      }
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> write(String path, Stream<Uint8List> data) async {
    final file = await File(path).open(mode: FileMode.writeOnly);
    try {
      await for (final bytes in data) {
        await file.writeFrom(bytes);
      }
      await file.flush(); // On the pendrive, not only in memory, before it is called done
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> makeFolder(String path) => Directory(path).create();
  @override
  Future<void> rename(String from, String to) async {
    final folder = await FileSystemEntity.isDirectory(from);
    await (folder ? Directory(from).rename(to) : File(from).rename(to));
  }

  @override
  Future<void> deleteFile(String path) => File(path).delete();
  @override
  Future<void> deleteFolder(String path) => Directory(path).delete();
}
