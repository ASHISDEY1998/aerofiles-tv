import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'transfer.dart';
import 'system.dart';

/// The next time [key] is shown it is loaded again: Flutter would keep a failed picture as failed.
void forgetPicture(Object key) =>
    scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));

/// A picture out of a video on the TV or a pendrive. Kept until the cache is cleaned.
///
/// Made one after the other, and never beside the player: the TV has few video decoders.
class VideoStill extends ImageProvider<VideoStill> {
  const VideoStill(this.path);

  final String path;

  static final _jobs = <Future<void> Function()>[];
  static Future<void>? _running;
  static bool _held = false;

  /// For the player. Waits, but not for long, until the video chip is free.
  static Future<void> pause() async {
    _held = true;
    await _running?.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  static void resume() {
    _held = false;
    _next();
  }

  @visibleForTesting
  static Future<void> inLine(Future<void> Function() job) {
    final done = Completer<void>();
    _jobs.add(() async {
      try {
        await job();
        done.complete();
      } catch (e, s) {
        done.completeError(e, s);
      }
    });
    _next();
    return done.future;
  }

  static void _next() {
    if (_held || _running != null || _jobs.isEmpty) return;
    // The newest first: that is what the screen shows now
    _running = _jobs.removeLast()().whenComplete(() {
      _running = null;
      _next();
    });
  }

  @override
  Future<VideoStill> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(VideoStill key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1)
        ..addEphemeralErrorListener((_, _) => forgetPicture(key));

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final video = await File(path).stat();
    final name = '$path ${video.size} ${video.modified.millisecondsSinceEpoch}'.replaceAll(
      RegExp('[^A-Za-z0-9]+'),
      '_',
    );
    final file = File(
      '${Directory.systemTemp.path}/still_${name.substring(math.max(0, name.length - 120))}',
    );
    if (!await file.exists()) await inLine(() => System.still(path, file.path));
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw const Problem('This video has no picture.');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is VideoStill && other.path == path;

  @override
  int get hashCode => path.hashCode;
}
