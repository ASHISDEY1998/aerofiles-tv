import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_smb2/dart_smb2.dart';

import 'package:flutter/painting.dart';

import 'byte_range.dart';
import 'files.dart';
import 'loopback_secret.dart';
import 'transfer.dart';
import 'status.dart';

class ServerConfig {
  const ServerConfig({required this.host, this.folder = '', this.user = '', this.password = ''});

  final String host;

  /// Share, then folders inside it: `Storage Drive HDD/Media_Library`. Empty: all shares.
  final String folder;
  final String user;
  final String password;
}

class Entry {
  const Entry({
    required this.path,
    required this.name,
    required this.isFolder,
    this.size = 0,
    this.added = 0,
  });

  /// Starts with the share.
  final String path;
  final String name;
  final bool isFolder;
  final int size;

  /// When it was put there, in seconds. 0 when unknown.
  final int added;

  String get title => isFolder ? name : name.replaceFirst(RegExp(r'\.[^.]+$'), '');
}

const _videoTypes = {
  'mp4', 'm4v', 'mkv', 'webm', 'avi', 'mov', 'wmv', 'flv', 'ts', 'm2ts', 'mts', 'vob', '3gp', //
  'ogv', 'mpg', 'mpeg', 'divx', 'rm', 'rmvb', 'asf', 'f4v',
};
const _imageTypes = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif'};
const _subtitleTypes = {'srt', 'ass', 'ssa', 'vtt'};

String _extension(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';
bool isVideo(String name) => _videoTypes.contains(_extension(name));
bool isImage(String name) => _imageTypes.contains(_extension(name));
bool isSubtitle(String name) => _subtitleTypes.contains(_extension(name));

/// `/a//b/` and `a\b` are both `a/b`.
String cleanPath(String path) =>
    path.split(RegExp(r'[/\\]')).map((s) => s.trim()).where((s) => s.isNotEmpty).join('/');

(String share, String inside) splitShare(String path) {
  final cut = path.indexOf('/');
  return cut < 0 ? (path, '') : (path.substring(0, cut), path.substring(cut + 1));
}

/// "Episode 2" before "Episode 10".
int compareNames(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final x = parts.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = parts.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final m = BigInt.tryParse(x[i]), n = BigInt.tryParse(y[i]);
    final c = m != null && n != null ? m.compareTo(n) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// The login works, or the server took it for a guest, but there is nothing to open.
class NothingShared implements Exception {}

/// What went wrong, in words that say what to do about it.
/// [changing]: files were to be written, renamed or deleted, not only read.
String explain(Object error, {bool changing = false}) {
  if (error is Problem) return error.text;
  if (error is FileSystemException) {
    final path = error.path ?? '';
    final pendrive = path.startsWith('/storage/') && !path.startsWith('/storage/emulated');
    return switch (error.osError?.errorCode) {
      // TCL's Android mounts NTFS for writing, and then forbids it
      1 || 13 when changing && pendrive =>
        'This TV can read this pendrive but not change it. That is usual for the NTFS format. '
            'A pendrive with exFAT or FAT32 can be changed.',
      1 || 13 => 'Android does not allow this here.',
      2 => 'It is no longer there. Was the pendrive removed?',
      5 || 6 || 19 => 'The pendrive cannot be read. Was it removed?',
      27 => 'This pendrive cannot hold files over 4 GB. Format it as exFAT on a computer first.',
      28 => 'There is not enough space.',
      30 => 'The pendrive is write-protected.',
      _ => 'Something went wrong: ${error.osError?.message ?? error.message}',
    };
  }
  if (error is NothingShared) {
    return 'The server shares no folders with this login. On the server, share the folder with '
        'this user, and check that the username is spelled the same there.';
  }
  if (error is Smb2Exception) {
    // A failed connection arrives wrapped, with its real type only in the text
    final type = Smb2ErrorType.values.firstWhere(
      (t) => error.message.contains('Smb2ErrorType.${t.name},'),
      orElse: () => error.type,
    );
    if (error.message.contains('BAD_NETWORK_NAME')) {
      return 'The server does not share this folder with this login. Leave Folder empty to see '
          'what is shared.';
    }
    if (error.message.contains('LOGON_FAILURE')) {
      return 'The server did not accept the username or password.';
    }
    switch (type) {
      case Smb2ErrorType.auth:
        return 'The server did not accept the username or password.';
      case Smb2ErrorType.accessDenied when changing:
        return 'The server does not let this login change files here. To allow it, give the user '
            'write access to the folder on the server.';
      case Smb2ErrorType.accessDenied:
        return 'This user is not allowed to open the folder. Check the username and password, '
            'and that the user has read access on the server.';
      case Smb2ErrorType.fileNotFound:
      case Smb2ErrorType.notADirectory:
        return 'The folder was not found. Check its name, including spaces and capital letters.';
      case Smb2ErrorType.connection:
      case Smb2ErrorType.timeout:
        return 'The server cannot be reached. Check that it is on and that the address is right.';
      default:
        return 'The server answered with an error: ${error.message}';
    }
  }
  if (error is TimeoutException || error is SocketException) {
    return 'The server cannot be reached. Check that it is on and that the address is right.';
  }
  return 'Something went wrong: $error';
}

/// An SMB server. Videos reach the player through a small web server that
/// only this TV can use, as in AeroFiles.
class Server extends Files {
  Server(this.config);

  final ServerConfig config;
  final _pools = <String, Future<Smb2Pool>>{};
  final _secret = LoopbackSecret();
  HttpServer? _bridge;

  @override
  String get name => 'Server';
  @override
  String get root => cleanPath(config.folder);
  String? get _user => config.user.isEmpty ? null : config.user;
  String? get _password => config.password.isEmpty ? null : config.password;

  Future<Smb2Pool> _pool(String share) => _pools[share] ??= _connect(share);

  Future<Smb2Pool> _connect(String share) async {
    try {
      return await Smb2Pool.connect(
        host: config.host,
        share: share,
        user: _user,
        password: _password,
        workers: 2,
        timeoutSeconds: 10,
      );
    } catch (_) {
      _pools.remove(share); // The next try connects again
      rethrow;
    }
  }

  @override
  Future<List<Entry>> list(String path) async => [
    for (final e in await everything(path))
      if (path.isEmpty ||
          !e.name.startsWith('.') &&
              !e.name.startsWith('@') &&
              (e.isFolder || isVideo(e.name) || isImage(e.name) || isSubtitle(e.name)))
        e,
  ];

  @override
  Future<List<Entry>> everything(String path) async {
    if (path.isEmpty) {
      final shares = await Smb2Pool.listSharesOn(
        host: config.host,
        user: _user,
        password: _password,
        timeoutSeconds: 10,
      );
      final found = [
        for (final s in shares)
          if (!s.name.endsWith(r'$')) Entry(path: s.name, name: s.name, isFolder: true),
      ]..sort((a, b) => compareNames(a.name, b.name));
      if (found.isEmpty) throw NothingShared();
      return found;
    }
    final (share, inside) = splitShare(path);
    final items = await (await _pool(share)).listDirectory(inside);
    return [
      for (final i in items)
        Entry(
          path: '$path/${i.name}',
          name: i.name,
          isFolder: i.isDirectory,
          size: i.stat.size,
          added: _seconds(i.stat.created) ?? _seconds(i.stat.modified) ?? 0,
        ),
    ]..sort(compareEntries);
  }

  /// Null for the zero dates of servers that do not know.
  static int? _seconds(DateTime t) => t.year < 1990 ? null : t.millisecondsSinceEpoch ~/ 1000;

  /// How full the shared drives are. Two shares on one drive count once.
  Future<List<Disk>> space() async {
    final found = <Disk>[];
    try {
      final shares = root.isEmpty
          ? [for (final e in await everything('')) e.name]
          : [splitShare(root).$1];
      for (final share in shares.take(4)) {
        try {
          final s = await (await _pool(share)).statvfs('');
          final disk = Disk(share, s.totalSize, s.availableSize);
          if (disk.total > 0 && !found.any((d) => d.total == disk.total)) found.add(disk);
        } catch (_) {} // Not allowed there
      }
    } catch (_) {}
    return found;
  }

  Future<T> _on<T>(String path, Future<T> Function(Smb2Pool pool, String inside) job) async {
    final (share, inside) = splitShare(path);
    if (inside.isEmpty) throw const Problem('A shared folder itself cannot be changed here.');
    return job(await _pool(share), inside);
  }

  @override
  String volume(String path) => splitShare(path).$1;
  @override
  Future<bool> exists(String path) => _on(path, (p, f) => p.exists(f));
  @override
  Future<int> size(String path) => _on(path, (p, f) => p.fileSize(f));
  @override
  Stream<Uint8List> read(String path) async* {
    final (share, inside) = splitShare(path);
    yield* (await _pool(share)).streamFile(inside);
  }

  @override
  Future<void> write(String path, Stream<Uint8List> data) =>
      _on(path, (p, f) => p.streamWrite(f, data));
  @override
  Future<void> makeFolder(String path) => _on(path, (p, f) => p.mkdir(f));
  @override
  Future<void> rename(String from, String to) =>
      _on(from, (p, f) => p.rename(f, splitShare(to).$2));
  @override
  Future<void> deleteFile(String path) => _on(path, (p, f) => p.deleteFile(f));
  @override
  Future<void> deleteFolder(String path) => _on(path, (p, f) => p.rmdir(f));

  @override
  Future<void> start() async {
    if (_bridge != null) return;
    final bridge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _bridge = bridge..listen(_serve);
  }

  @override
  ImageProvider picture(String path) => NetworkImage(address(path));

  @override
  String address(String path) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _bridge!.port,
    pathSegments: [_secret.value, path.split('/').last],
    queryParameters: {'path': path},
  ).toString();

  Future<void> _serve(HttpRequest request) async {
    if (!await _secret.admit(request)) return;
    final response = request.response;
    var clientGone = false;
    unawaited(response.done.then((_) {}, onError: (_) => clientGone = true));
    Smb2Pool? pool;
    Smb2PoolHandle? file;
    Future<List<int>>? next;
    try {
      final (share, inside) = splitShare(request.uri.queryParameters['path'] ?? '');
      pool = await _pool(share);
      final (opened, size) = await pool.openFileWithSize(inside);
      file = opened;
      final range = ByteRange.parse(request.headers.value(HttpHeaders.rangeHeader), size);
      response.headers
        ..contentType = ContentType.binary
        ..set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (range != null && range.isUnsatisfiable) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        return;
      }
      var at = range?.start ?? 0;
      final end = (range?.end ?? size - 1) + 1;
      if (range != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $at-${end - 1}/$size');
      }
      response.headers.contentLength = end - at;
      if (request.method == 'HEAD' || at >= end) return;

      // A small first piece makes seeking quick, bigger ones after it keep 4K fed. The next piece
      // is read while this one goes to the player.
      Future<List<int>> read(int piece) =>
          pool!.readFromHandle(opened, offset: at, length: end - at < piece ? end - at : piece);
      next = read(128 * 1024);
      while (!clientGone) {
        final bytes = await next!;
        next = null;
        if (bytes.isEmpty) break;
        at += bytes.length;
        if (at < end) next = read(512 * 1024);
        response.add(bytes);
        await response.flush();
        if (next == null) break;
      }
    } catch (_) {
      // Too late for a status once data has gone out; the player then sees a short answer.
      try {
        response.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    } finally {
      await next?.then((_) {}, onError: (_) {}); // Never close a file that is being read
      if (file != null) await pool!.closeHandle(file).catchError((_) {});
      await response.close().then((_) {}, onError: (_) {});
    }
  }

  Future<void> close() async {
    await _bridge?.close(force: true);
    for (final pool in _pools.values.toList()) {
      await pool.then((p) => p.disconnect()).catchError((_) {});
    }
    _pools.clear();
  }
}
