import 'dart:io';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'server.dart';

class Cancelled implements Exception {}

/// A reason the user can act on, already in words.
class Problem implements Exception {
  const Problem(this.text);
  final String text;
}

/// What was chosen with Copy or Move, until it is put somewhere.
class Picked {
  const Picked(this.files, this.items, {required this.move});

  final Files files;
  final List<Entry> items;
  final bool move;

  static final now = ValueNotifier<Picked?>(null);
}

String join(String folder, String name) => folder.endsWith('/') ? '$folder$name' : '$folder/$name';
String parent(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? '' : path.substring(0, cut);
}

/// Why this cannot be a file name, or null. The strictest place decides: a pendrive or Windows.
String? badName(String name) {
  if (name.isEmpty || name == '.' || name == '..') return 'Enter a name.';
  if (name.contains(RegExp(r'[/\\:*?"<>|\x00-\x1f]'))) {
    return r'A name cannot contain / \ : * ? " < > |';
  }
  if (name.endsWith('.')) return 'A name cannot end with a dot.';
  return null;
}

/// `Film.mkv`, or `Film (2).mkv` when that is taken. Nothing is ever overwritten.
Future<String> freeName(Files files, String folder, Entry item) async {
  final dot = item.isFolder ? -1 : item.name.lastIndexOf('.');
  final base = dot > 0 ? item.name.substring(0, dot) : item.name;
  final type = dot > 0 ? item.name.substring(dot) : '';
  var path = join(folder, item.name);
  for (var n = 2; await files.exists(path); n++) {
    path = join(folder, '$base ($n)$type');
  }
  return path;
}

/// Copies, moves or deletes, and tells how far it is.
class Transfer extends ChangeNotifier {
  String current = '';
  int doneBytes = 0;
  int totalBytes = 0;
  bool _cancelled = false;

  double? get fraction => totalBytes == 0 ? null : (doneBytes / totalBytes).clamp(0, 1).toDouble();
  void cancel() => _cancelled = true;

  void _check() {
    if (_cancelled) throw Cancelled();
  }

  void _at(String name) {
    current = name;
    notifyListeners();
  }

  Future<int> _measure(Files files, Entry item) async {
    _check();
    if (!item.isFolder) return item.size;
    var sum = 0;
    for (final e in await files.everything(item.path)) {
      sum += await _measure(files, e);
    }
    return sum;
  }

  Future<void> run(Picked picked, Files to, String folder) async {
    final from = picked.files;
    final same = identical(from, to) || (from is LocalFiles && to is LocalFiles);
    for (final item in picked.items) {
      if (same && item.isFolder && '$folder/'.startsWith('${item.path}/')) {
        throw Problem('"${item.name}" cannot be put into itself.');
      }
    }
    if (picked.move && same && from.volume(picked.items.first.path) == to.volume(folder)) {
      for (final item in picked.items) {
        _check();
        if (parent(item.path) == folder) continue; // Already here
        _at(item.name);
        await from.rename(item.path, await freeName(to, folder, item));
      }
      return;
    }
    _at('Counting…');
    var sum = 0;
    for (final item in picked.items) {
      sum += await _measure(from, item);
    }
    totalBytes = sum;
    final free = await to.freeSpace(folder);
    if (free != null && sum > free) {
      throw Problem('Not enough space: ${sizeText(sum)} needed, ${sizeText(free)} free.');
    }
    for (final item in picked.items) {
      await _copy(from, item, to, await freeName(to, folder, item));
      // The original goes only after everything in it has arrived
      if (picked.move) await _delete(from, item, onlyCopied: true);
    }
  }

  /// One file to an exact place.
  Future<void> fetch(Files from, Entry item, Files to, String path) {
    totalBytes = item.size;
    return _copy(from, item, to, path);
  }

  /// A download.
  Future<void> save(String name, int size, Stream<List<int>> data, File to) async {
    totalBytes = size;
    _at(name);
    final out = await to.open(mode: FileMode.writeOnly);
    try {
      await for (final bytes in _counted(data.map(Uint8List.fromList))) {
        await out.writeFrom(bytes);
      }
    } finally {
      await out.close();
    }
  }

  /// What was copied, so that a move never deletes a file that appeared meanwhile.
  final _copied = <String>{};

  Future<void> _copy(Files from, Entry item, Files to, String path) async {
    _check();
    if (item.isFolder) {
      final items = await from.everything(item.path); // Before the copy may be inside it
      await to.makeFolder(path);
      for (final e in items) {
        await _copy(from, e, to, join(path, e.name));
      }
      _copied.add(item.path);
      return;
    }
    _at(item.name);
    final size = await from.size(item.path);
    final part = '$path.part'; // A copy that broke off never looks like a finished file
    if (await to.exists(part)) throw Problem('Delete the unfinished file "$part" first.');
    try {
      await to.write(part, _counted(from.read(item.path)));
      if (await to.size(part) != size) throw const Problem('The copy was not complete.');
      _check();
      await to.rename(part, path);
    } catch (_) {
      try {
        await to.deleteFile(part);
      } catch (_) {} // The pendrive may be gone
      rethrow;
    }
    _copied.add(item.path);
  }

  Stream<Uint8List> _counted(Stream<Uint8List> data) async* {
    var told = DateTime(0);
    await for (final bytes in data) {
      _check();
      yield bytes;
      doneBytes += bytes.length;
      final now = DateTime.now();
      if (now.difference(told).inMilliseconds < 250) continue;
      told = now;
      notifyListeners();
    }
  }

  Future<void> delete(Files files, List<Entry> items) async {
    for (final item in items) {
      await _delete(files, item);
    }
  }

  Future<void> _delete(Files files, Entry item, {bool onlyCopied = false}) async {
    _check();
    if (onlyCopied && !_copied.contains(item.path)) return;
    if (!item.isFolder) {
      _at(item.name);
      return files.deleteFile(item.path);
    }
    for (final e in await files.everything(item.path)) {
      await _delete(files, e, onlyCopied: onlyCopied);
    }
    if (onlyCopied && (await files.everything(item.path)).isNotEmpty) return;
    await files.deleteFolder(item.path);
  }
}

String sizeText(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : bytes >= 1 << 20
    ? '${(bytes / (1 << 20)).round()} MB'
    : '${(bytes / 1024).ceil()} KB';
