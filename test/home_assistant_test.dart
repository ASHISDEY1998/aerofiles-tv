import 'dart:convert';
import 'dart:io';

import 'package:aerofiles_tv/home_assistant.dart';
import 'package:aerofiles_tv/home_panel.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:aerofiles_tv/transfer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _things = [
  Thing('sensor.energy_production_today', 'Solar production forecast', '13', 'kWh'),
  Thing('sensor.meter_solar_export_kwh', 'Solar export today', '5', 'kWh'),
  Thing('sensor.washer_power', 'Washer power', '400', 'W'),
  Thing('sensor.roof_capacity', 'Home Solar Capacity', '3.4', 'kW'),
  Thing('sensor.roof_yearly_production', 'Home Solar Yearly Production', '1900', 'kWh'),
  Thing('sensor.roof_monthly_production', 'Home Solar Monthly Production', '310.52', 'kWh'),
  Thing('sensor.roof_daily_production', 'Home Solar Daily Production', '11.4', 'kWh'),
  Thing('sensor.roof_current_power', 'Home Solar Current Power', '1.4213', 'kW'),
];

/// As much of Home Assistant as the app asks for.
class _Home {
  late final HttpServer web;
  final asked = <String>[];
  int renewed = 0;
  bool revoked = false, forgets = false;
  late final address = Uri.parse('http://127.0.0.1:${web.port}');

  Future<void> start() async {
    web = await HttpServer.bind('127.0.0.1', 0);
    web.listen(_answer);
  }

  Future<void> _answer(HttpRequest r) async {
    final path = r.uri.path;
    if (path == '/api/websocket') return _socket(await WebSocketTransformer.upgrade(r));
    final body = await utf8.decodeStream(r);
    asked.add('${r.method} $path');
    void send(Object? json, [int code = 200]) {
      r.response
        ..statusCode = code
        ..write(jsonEncode(json))
        ..close();
    }

    if (path == '/auth/login_flow') return send({'type': 'form', 'flow_id': 'f1', 'errors': {}});
    if (path == '/auth/login_flow/f1') {
      final m = jsonDecode(body) as Map;
      if (m['code'] == '123' || m['username'] == 'tv' && m['password'] == 'right') {
        return send({'type': 'create_entry', 'result': 'c1'});
      }
      if (m['username'] == 'two') return send({'type': 'form', 'step_id': 'mfa', 'errors': {}});
      return send({
        'type': 'form',
        'step_id': m['code'] == null ? 'init' : 'mfa',
        'errors': {'base': 'invalid_auth'},
      });
    }
    if (path == '/auth/token') {
      final form = Uri.splitQueryString(body);
      if (form['grant_type'] == 'authorization_code') {
        return send({'access_token': 'a0', 'refresh_token': 'key', 'expires_in': 1800});
      }
      if (revoked || form['refresh_token'] != 'key') return send({'error': 'invalid_grant'}, 400);
      return send({'access_token': 'a${++renewed}', 'expires_in': 1800});
    }
    final good = r.headers.value('Authorization') == 'Bearer a$renewed';
    if (!good || forgets) {
      forgets = false;
      return send('', 401);
    }
    if (path == '/api/states') {
      return send([
        {
          'entity_id': 'camera.front',
          'state': 'idle',
          'attributes': {'friendly_name': 'Front camera Live view'},
        },
        {'entity_id': 5},
      ]);
    }
    if (path.startsWith('/api/history/period/')) {
      final id = r.uri.queryParameters['filter_entity_id'];
      final from = DateTime.parse(path.split('/').last);
      final to = DateTime.parse(r.uri.queryParameters['end_time']!); // Else only one day
      if (id == 'sensor.none' || to.difference(from).inDays != 10) return send([]);
      Object row(String state, int hour) => {
        'state': state,
        'last_changed': '2026-12-26T${'$hour'.padLeft(2, '0')}:00:00+00:00',
      };
      return send([
        [
          row('359', 1),
          if (id != 'sensor.flat') row('359.4', 11),
          row('unavailable', 12),
          row(id == 'sensor.flat' ? '359' : '359.4', 13),
          row('0', 19),
        ],
      ]);
    }
    return send('', 503);
  }

  void _socket(WebSocket s) {
    s.add(jsonEncode({'type': 'auth_required'}));
    s.listen((text) {
      final m = jsonDecode(text as String) as Map;
      if (m['type'] == 'auth') return s.add(jsonEncode({'type': 'auth_ok'}));
      asked.add('${m['type']} ${m['entity_id']}');
      final good = m['entity_id'] == 'camera.front';
      s.add(
        jsonEncode({
          'id': m['id'],
          'type': 'result',
          'success': good,
          'result': good ? {'url': '/api/hls/k/master_playlist.m3u8'} : null,
        }),
      );
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an address needs only the number', () {
    expect('${homeAddress('192.168.1.10')}', 'http://192.168.1.10:8123');
    expect('${homeAddress(' 192.168.1.10:80 ')}', 'http://192.168.1.10');
    expect('${homeAddress('https://home.example/lovelace')}', 'https://home.example');
    expect(homeAddress(''), isNull);
    expect(homeAddress('ftp://x'), isNull);
  });

  test('finds the solar sensors, and not the forecast or the bill', () {
    final found = findSolar(_things);
    expect(found, {
      Solar.power: 'sensor.roof_current_power',
      Solar.today: 'sensor.roof_daily_production',
      Solar.month: 'sensor.roof_monthly_production',
    });
    expect(
      findSolar(_things, {'power': 'sensor.washer_power'})[Solar.power],
      'sensor.washer_power',
    );
    expect(findSolar(const []), isEmpty);
  });

  test('a night is not silence, a missing day is', () {
    final last = DateTime(2026, 12, 26, 17, 4);
    expect(isSilent(last, DateTime(2026, 12, 27, 7)), isFalse);
    expect(isSilent(last, DateTime(2026, 12, 28, 9, 30)), isTrue);
    expect(isSilent(null, DateTime(2026)), isFalse);
  });

  group('over the network', () {
    late _Home fake;
    setUp(() async {
      HttpOverrides.global = null; // Only on this computer
      fake = _Home();
      await fake.start();
    });
    tearDown(() => fake.web.close(force: true));

    Future<String?> noCode() async => null;
    Matcher says(String text) =>
        throwsA(isA<Problem>().having((p) => p.text, 'text', contains(text)));

    test('signs in, with a code where one is asked for', () async {
      final link = await HomeAssistant.signIn(fake.address, 'tv', 'right', noCode);
      expect((link.key, link.address), ('key', fake.address));
      expect((await HomeAssistant.signIn(fake.address, 'two', 'x', () async => '123')).key, 'key');
      await expectLater(
        HomeAssistant.signIn(fake.address, 'tv', 'wrong', noCode),
        says('username or password'),
      );
      await expectLater(
        HomeAssistant.signIn(fake.address, 'two', 'x', () async => '9'),
        says('code is not right'),
      );
    });

    test('reads with a short key, and renews it when it is refused', () async {
      final home = HomeAssistant(HomeLink(fake.address, 'key'));
      addTearDown(home.close);
      final all = await Future.wait([home.things(), home.things()]);
      expect(all.first.single.id, 'camera.front');
      expect(fake.renewed, 1); // Not once for each
      fake.forgets = true;
      expect(await home.things(), hasLength(1));
      expect(fake.renewed, 2);
      expect(await home.live('camera.front'), '${fake.address}/api/hls/k/master_playlist.m3u8');
      await expectLater(home.live('camera.off'), says('no live video'));
      expect(fake.asked.where((a) => a.startsWith('POST /api')), isEmpty); // Only reads
    });

    test('knows when a counter last went up', () async {
      final home = HomeAssistant(HomeLink(fake.address, 'key'));
      addTearDown(home.close);
      expect((await home.lastRise('sensor.month'))!.time!.toUtc(), DateTime.utc(2026, 12, 26, 11));
      final flat = await home.lastRise('sensor.flat');
      expect((flat != null, flat?.time), (true, null));
      expect(await home.lastRise('sensor.none'), isNull);
    });

    test('says what is wrong', () async {
      fake.revoked = true;
      final home = HomeAssistant(HomeLink(fake.address, 'key'));
      addTearDown(home.close);
      await expectLater(home.things(), says('Sign in again'));
      await fake.web.close(force: true);
      final other = HomeAssistant(HomeLink(fake.address, 'key'));
      addTearDown(other.close);
      await expectLater(other.things(), says('cannot be reached'));
    });
  });

  testWidgets('the key is saved encrypted, and forgotten', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'protect' ? 'x${c.arguments}' : '${c.arguments}'.substring(1),
    );
    final store = await Store.open();
    expect(await store.home(), isNull);
    await store.setHome(HomeLink(Uri.parse('http://h:8123'), 'key'));
    expect((await SharedPreferences.getInstance()).getString('homeKey'), 'xkey');
    final link = (await store.home())!;
    expect(('${link.address}', link.key), ('http://h:8123', 'key'));
    await store.setSolarSensors({'power': 'a'});
    await store.setHome(null);
    expect(await store.home(), isNull);
    expect(store.solarSensors, isEmpty);
    expect(store.homeChanges.value, 3);
  });

  testWidgets('a silent inverter shows no 0', (tester) async {
    Future<void> show(String power, DateTime? made, {bool long = false}) => tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SolarPanel(
            readings: {
              Solar.power: Thing('a', 'a', power, 'kW'),
              Solar.today: const Thing('b', 'b', '0', 'kWh'),
              Solar.month: const Thing('c', 'c', '310.52', 'kWh'),
            },
            made: made,
            longSilent: long,
            now: DateTime(2026, 12, 28, 9, 30),
            onPressed: () {},
          ),
        ),
      ),
    );
    await show('0', DateTime(2026, 12, 26, 17, 4));
    expect(find.text('–'), findsNWidgets(2));
    expect(find.text('311 kWh'), findsOneWidget);
    expect(find.textContaining('No data since 26 December, 17:04'), findsOneWidget);
    await show('1.4213', DateTime(2026, 12, 28, 9, 25));
    expect(find.text('1.42 kW'), findsOneWidget);
    expect(find.text('Updated 9:25'), findsOneWidget);
    await show('0', null, long: true);
    expect(find.textContaining('No data for days'), findsOneWidget);
  });

  test('camera names lose what every camera says', () {
    expect(cameraName('Front camera Live view'), 'Front camera');
    expect(cameraName('Garden'), 'Garden');
    expect(cameraName('Live view'), 'Live view');
  });
}
