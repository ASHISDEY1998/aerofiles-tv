import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'files.dart';
import 'server.dart';
import 'transfer.dart';

/// Where Home Assistant is, and the key it gave this TV. The password is never kept.
class HomeLink {
  const HomeLink(this.address, this.key);

  final Uri address;
  final String key;
}

/// `192.168.1.10` is enough: Home Assistant's own port is added. Null when it is no address.
Uri? homeAddress(String typed) {
  var text = typed.trim();
  if (text.isEmpty) return null;
  final bare = !text.contains('://');
  final own = RegExp(r':\d+(/|$)').hasMatch(text); // Uri does not tell a typed 80 from none
  if (bare) text = 'http://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || !{'http', 'https'}.contains(uri.scheme)) return null;
  return Uri(scheme: uri.scheme, host: uri.host, port: bare && !own ? 8123 : uri.port);
}

/// What Home Assistant knows about one thing.
class Thing {
  const Thing(this.id, this.name, this.state, [this.unit = '']);

  final String id, name, state, unit;

  double? get number => double.tryParse(state);

  static Thing? read(Object? json) {
    if (json is! Map || json['entity_id'] is! String) return null;
    final id = json['entity_id'] as String;
    final more = json['attributes'];
    final about = more is Map ? more : const {};
    return Thing(
      id,
      '${about['friendly_name'] ?? id}',
      '${json['state'] ?? ''}',
      '${about['unit_of_measurement'] ?? ''}',
    );
  }
}

/// The solar readings that are shown.
enum Solar {
  power('Power now', {'W', 'kW'}),
  today('Today', {'Wh', 'kWh', 'MWh'}),
  month('This month', {'Wh', 'kWh', 'MWh'});

  const Solar(this.label, this.units);
  final String label;
  final Set<String> units;

  bool fits(Thing t) => t.id.startsWith('sensor.') && units.contains(t.unit);
}

/// Which sensors belong to the solar panels, by their names. [chosen] by hand counts more.
Map<Solar, String> findSolar(List<Thing> things, [Map<String, String> chosen = const {}]) {
  final solar = RegExp(r'solar|photovolt|inverter|(^|[ ._])pv([ ._]|$)', caseSensitive: false);
  final other = RegExp(
    r'forecast|estimat|tomorrow|yesterday|remaining|export|import|bill|grid|consum|batter|peak|'
    r'capacity|saving',
    caseSensitive: false,
  );
  final words = {
    Solar.power: RegExp('power|current|now', caseSensitive: false),
    Solar.today: RegExp('daily|today', caseSensitive: false),
    Solar.month: RegExp('month', caseSensitive: false),
  };
  String family(String id) => id.split('.').last.split('_').first;
  final readings = <Solar, String>{};
  String? home;
  for (final role in Solar.values) {
    final own = chosen[role.name];
    final fitting = [
      for (final t in things)
        if (role.fits(t) &&
            solar.hasMatch('${t.id} ${t.name}') &&
            !other.hasMatch('${t.id} ${t.name}') &&
            words[role]!.hasMatch('${t.id} ${t.name}'))
          t.id,
    ];
    // Those of one inverter have the same beginning
    final id = own != null && things.any((t) => t.id == own)
        ? own
        : fitting.where((id) => family(id) == home).firstOrNull ?? fitting.firstOrNull;
    if (id == null) continue;
    readings[role] = id;
    home ??= family(id);
  }
  return readings;
}

/// Longer than any night: then the inverter is silent, and its 0 means nothing.
bool isSilent(DateTime? made, DateTime now) =>
    made != null && now.difference(made) > const Duration(hours: 16);

/// Talks to Home Assistant. It only reads: nothing at home is switched or changed.
class HomeAssistant {
  HomeAssistant(this.link);

  final HomeLink link;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  String? _token;
  DateTime _until = DateTime(0);
  Future<String>? _asking;

  @visibleForTesting
  static Duration patience = const Duration(seconds: 15);

  static const _signIn = 'Home Assistant no longer accepts this TV. Sign in again.';

  static String _me(Uri address) => address.replace(path: '/').toString();

  static Future<(int, Uint8List)> _send(
    HttpClient client,
    String method,
    Uri uri, {
    Object? json,
    Map<String, String>? form,
    String? token,
  }) async {
    HttpClientRequest? request;
    try {
      request = await client.openUrl(method, uri);
      if (token != null) request.headers.set('Authorization', 'Bearer $token');
      if (json != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(json)));
      } else if (form != null) {
        request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
        request.write(Uri(queryParameters: form).query);
      }
      final response = await request.close().timeout(patience);
      final data = BytesBuilder(copy: false);
      await response.forEach(data.add).timeout(patience);
      return (response.statusCode, data.takeBytes());
    } on Exception catch (_) {
      request?.abort();
      throw const Problem('Home Assistant cannot be reached. Is it on, and the address right?');
    }
  }

  static Map<String, dynamic> _map((int, Uint8List) answer) {
    try {
      return jsonDecode(utf8.decode(answer.$2)) as Map<String, dynamic>;
    } catch (_) {
      throw const Problem('This address does not answer like Home Assistant.');
    }
  }

  /// Exchanges name and password for a key. [askCode] is for logins with a second step.
  static Future<HomeLink> signIn(
    Uri address,
    String user,
    String password,
    Future<String?> Function() askCode,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final me = _me(address);
    Future<Map<String, dynamic>> post(String path, Map<String, Object?> json) async =>
        _map(await _send(client, 'POST', address.resolve(path), json: json));
    try {
      var step = await post('/auth/login_flow', {
        'client_id': me,
        'handler': ['homeassistant', null],
        'redirect_uri': '$me?auth_callback=1',
      });
      final flow = step['flow_id'];
      if (flow is! String) {
        throw const Problem('Home Assistant does not offer a login with a password here.');
      }
      var answer = <String, Object?>{'username': user, 'password': password};
      while (true) {
        step = await post('/auth/login_flow/$flow', {'client_id': me, ...answer});
        if (step['type'] == 'create_entry') break;
        final errors = step['errors'];
        if (step['type'] != 'form' || errors is Map && errors.isNotEmpty) {
          throw Problem(
            step['step_id'] == 'mfa'
                ? 'The code is not right.'
                : 'The username or password is not right.',
          );
        }
        if (step['step_id'] != 'mfa') {
          throw const Problem('This kind of login does not work on the TV.');
        }
        final code = await askCode();
        if (code == null || code.isEmpty) throw const Problem('The login needs the code.');
        answer = {'code': code};
      }
      final keys = _map(
        await _send(
          client,
          'POST',
          address.resolve('/auth/token'),
          form: {'grant_type': 'authorization_code', 'code': '${step['result']}', 'client_id': me},
        ),
      );
      final key = keys['refresh_token'];
      if (key is! String) throw const Problem('Home Assistant did not accept this login.');
      return HomeLink(address, key);
    } finally {
      client.close(force: true);
    }
  }

  /// A key that is valid for half an hour, from the one that is kept.
  Future<String> _access() {
    final now = _token;
    if (now != null && DateTime.now().isBefore(_until)) return Future.value(now);
    return _asking ??= _renew().whenComplete(() => _asking = null);
  }

  Future<String> _renew() async {
    final answer = await _send(
      _client,
      'POST',
      link.address.resolve('/auth/token'),
      form: {
        'grant_type': 'refresh_token',
        'refresh_token': link.key,
        'client_id': _me(link.address),
      },
    );
    if (answer.$1 == 400 || answer.$1 == 403) throw const Problem(_signIn);
    final keys = _map(answer);
    final token = keys['access_token'];
    if (token is! String) throw const Problem(_signIn);
    final seconds = keys['expires_in'] is int ? keys['expires_in'] as int : 1800;
    _until = DateTime.now().add(Duration(seconds: seconds - 60));
    return _token = token;
  }

  Future<Uint8List> _get(String path) async {
    final uri = link.address.resolve(path);
    var answer = await _send(_client, 'GET', uri, token: await _access());
    if (answer.$1 == 401) {
      _token = null; // Restarted in the meantime
      answer = await _send(_client, 'GET', uri, token: await _access());
    }
    if (answer.$1 == 401) throw const Problem(_signIn);
    if (answer.$1 != 200) throw const Problem('Not available');
    return answer.$2;
  }

  Future<List<Thing>> things() async {
    final all = jsonDecode(utf8.decode(await _get('/api/states')));
    return [if (all is List) ...all.map(Thing.read).nonNulls];
  }

  Future<Thing?> thing(String id) async =>
      Thing.read(jsonDecode(utf8.decode(await _get('/api/states/$id'))));

  /// When a counter last went up, as far as Home Assistant remembers: it keeps 10 days unless told
  /// otherwise. [time] is null when it did not; the whole answer when there is no history.
  Future<({DateTime? time})?> lastRise(String id) async {
    final now = DateTime.now().toUtc();
    final from = now.subtract(const Duration(days: 10)).toIso8601String();
    final all = jsonDecode(
      utf8.decode(
        await _get(
          // Without an end it is only the first day
          '/api/history/period/$from?end_time=${now.toIso8601String()}'
          '&filter_entity_id=$id&minimal_response&no_attributes'
          '&significant_changes_only=0',
        ),
      ),
    );
    if (all is! List || all.isEmpty || all.first is! List) return null;
    double? before;
    DateTime? time;
    for (final row in all.first as List) {
      final count = row is Map ? double.tryParse('${row['state']}') : null;
      if (count == null) continue; // Not available for a while
      if (before != null && count > before) {
        time =
            DateTime.tryParse('${row['last_changed'] ?? row['last_updated']}')?.toLocal() ?? time;
      }
      before = count;
    }
    return before == null ? null : (time: time);
  }

  /// What a camera sees now.
  Future<Uint8List> picture(String camera) => _get('/api/camera_proxy/$camera');

  /// The address of a camera's live video. It holds its own key, for a while.
  Future<String> live(String camera) async {
    final token = await _access();
    WebSocket? socket;
    try {
      final at = link.address;
      socket = await WebSocket.connect(
        at.replace(scheme: at.scheme == 'https' ? 'wss' : 'ws', path: '/api/websocket').toString(),
      ).timeout(patience);
      await for (final text in socket.timeout(patience * 2)) {
        final m = jsonDecode(text as String) as Map;
        switch (m['type']) {
          case 'auth_required':
            socket.add(jsonEncode({'type': 'auth', 'access_token': token}));
          case 'auth_invalid':
            throw const Problem(_signIn);
          case 'auth_ok':
            socket.add(
              jsonEncode({'id': 1, 'type': 'camera/stream', 'entity_id': camera, 'format': 'hls'}),
            );
          case 'result' when m['id'] == 1:
            final url = m['result'] is Map ? m['result']['url'] : null;
            if (m['success'] != true || url is! String) {
              throw const Problem('This camera sends no live video now.');
            }
            return at.resolve(url).toString();
        }
      }
    } on Problem {
      rethrow;
    } catch (_) {
    } finally {
      socket?.close().ignore();
    }
    throw const Problem('The camera does not answer.');
  }

  /// Home Assistant forgets the key, too.
  Future<void> signOut() async {
    try {
      final uri = link.address.resolve('/auth/revoke');
      await _send(_client, 'POST', uri, form: {'token': link.key});
    } on Problem catch (_) {} // Not reachable: this TV forgets it anyway
  }

  void close() => _client.close(force: true);
}

/// The cameras, as something the player can play.
class Cameras extends Files {
  Cameras(this.home);

  final HomeAssistant home;

  @override
  String get name => 'Cameras';
  @override
  String get root => '';
  @override
  Future<String> open(String path) => home.live(path);
  @override
  Future<List<Entry>> list(String path) async => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('Cameras have no files');
}
