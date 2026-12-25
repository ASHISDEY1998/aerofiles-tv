import 'package:aerofiles_tv/status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the answers of Glances', () {
    final s = readStatus(
      {'total': 27.9},
      {'total': 3546783744, 'percent': 79.6},
      [
        {'label': 'edge', 'unit': 'C', 'value': 91, 'warning': 120},
        {'label': 'k10temp 0', 'unit': 'C', 'value': 63, 'warning': 70},
        {'label': 'fan', 'unit': 'R', 'value': 2000},
      ],
      const [Disk('Videos', 1000, 100)],
    );
    expect([for (final g in Gauge.values) s.text(g)], ['63°', '28%', '80%', '90%']);
    expect(s.hot, 70);
    expect(s.color(Gauge.storage), isNot(s.color(Gauge.cpu)));
    // No processor sensor: the hottest
    expect(
      readStatus(null, null, [
        {'label': 'a', 'unit': 'C', 'value': 40},
        {'label': 'b', 'unit': 'C', 'value': 50.4},
      ], const []).text(Gauge.temperature),
      '50°',
    );
  });

  test('strange answers are left out', () {
    for (final odd in [
      null,
      'x',
      3,
      <Object>[],
      <String, Object>{},
      {'total': 'x'},
      [null, 1],
    ]) {
      final s = readStatus(odd, odd, odd, const []);
      expect(s.isEmpty, isTrue);
      expect([for (final g in Gauge.values) s.text(g)], ['–', '–', '–', '–']);
      expect(systemDisk(odd), isNull);
    }
  });

  test('one wrong reading between good ones does not count', () {
    expect(middle([28]), 28);
    expect(middle([28, 30]), 29);
    expect(middle([28, 100, 30]), 30);
    expect(middle([0, 28, 30]), 28);
  });

  test('the system drive is the largest real one', () {
    final d = systemDisk([
      {'fs_type': 'squashfs', 'size': 900, 'free': 0},
      {'fs_type': 'vfat', 'size': 30, 'free': 20},
      {'fs_type': 'ext4', 'size': 200, 'free': 50},
      {'fs_type': 'ext4', 'size': 200, 'free': 50},
    ])!;
    expect((d.total, d.free, d.used), (200, 50, 0.75));
  });
}
