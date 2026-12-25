import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The TV's storage or a pendrive.
class Volume {
  const Volume(this.name, this.path, {this.removable = false, this.free = 0, this.total = 0});

  final String name;
  final String path;
  final bool removable;
  final int free;
  final int total;
}

/// What only Android can do.
abstract final class System {
  static const _channel = MethodChannel('com.aerofiles.tv/system');

  /// Counts up when a pendrive comes or goes.
  static final changes = ValueNotifier(0);

  static void listen() => _channel.setMethodCallHandler((call) async {
    if (call.method == 'changed') changes.value++;
  });

  static Future<List<Volume>> volumes() async => [
    for (final v in await _channel.invokeListMethod<Map>('volumes') ?? const [])
      Volume(v['name'], v['path'], removable: v['removable'], free: v['free'], total: v['total']),
  ];

  /// Name and number of this version.
  static Future<(String, int)> version() async {
    final v = await _channel.invokeMapMethod<String, Object>('version') ?? const {};
    return (v['name'] as String? ?? '', v['build'] as int? ?? 0);
  }

  static Future<int?> freeSpace(String path) async {
    try {
      return await _channel.invokeMethod<int>('freeSpace', path);
    } on Exception catch (_) {
      return null;
    }
  }

  static Future<bool> storageAllowed() async =>
      await _channel.invokeMethod<bool>('storageAllowed') ?? false;

  /// Shows Android's question. When Android no longer asks, opens the app's settings.
  static Future<bool> askStorage() async =>
      await _channel.invokeMethod<bool>('askStorage') ?? false;

  /// Saves a picture out of [video]. An empty file when there is none.
  static Future<void> still(String video, String to) =>
      _channel.invokeMethod('still', {'video': video, 'to': to});

  /// Android asks for a yes. Null when installed, otherwise what went wrong.
  static Future<String?> install(String path) => _channel.invokeMethod<String>('install', path);

  /// The TV must not go to sleep in the middle of a copy.
  static Future<void> stayAwake(bool on) async {
    try {
      await _channel.invokeMethod('stayAwake', on);
    } on Exception catch (_) {}
  }
}
