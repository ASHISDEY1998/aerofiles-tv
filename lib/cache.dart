import 'dart:io';

import 'package:flutter/painting.dart';

/// Posters, title details and downloads that were not finished. All of it comes back by itself
/// when it is needed. Logins, watch progress and the user's own files are kept elsewhere.
class AppCache {
  AppCache([Directory? folder]) : _folder = folder ?? Directory.systemTemp;

  final Directory _folder;

  Future<List<File>> _files() async => [
    await for (final e in _folder.list(followLinks: false))
      if (e is File) e,
  ];

  Future<int> size() async {
    var sum = 0;
    for (final f in await _files()) {
      try {
        sum += await f.length();
      } on FileSystemException catch (_) {}
    }
    return sum;
  }

  Future<void> clean() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    for (final f in await _files()) {
      try {
        await f.delete();
      } on FileSystemException catch (_) {} // In use right now
    }
  }
}
