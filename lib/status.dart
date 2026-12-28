import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'server.dart';
import 'store.dart';
import 'transfer.dart';

/// The server that the app is connected to. Its state can be shown over a video from anywhere.
Server? homeServer;

/// When the gauges are shown over a video.
enum GaugeMode {
  off('Off'),
  server('Server videos only'),
  always('All the time');

  const GaugeMode(this.label);
  final String label;
}

enum Gauge {
  temperature('Temperature', 'TEMP', Icons.thermostat),
  cpu('CPU use', 'CPU', Icons.memory),
  memory('RAM use', 'RAM', Icons.developer_board),
  storage('Storage space', 'DISK', Icons.storage);

  const Gauge(this.label, this.short, this.icon);
  final String label, short;
  final IconData icon;
}

class Disk {
  const Disk(this.name, this.total, this.free);

  final String name;
  final int total, free;

  double get used => total == 0 ? 0 : 1 - free / total;
}

/// What the server says about itself. Null is what it does not say.
class ServerStatus {
  const ServerStatus({
    this.temperature,
    this.hot = 75,
    this.cpu,
    this.memory,
    this.memoryTotal = 0,
    this.disks = const [],
  });

  /// In °C, and from where that is a lot.
  final double? temperature;
  final double hot;

  /// Shares, 0 to 1.
  final double? cpu, memory;
  final int memoryTotal;
  final List<Disk> disks;

  /// The one with the videos comes first.
  double? get storage => disks.firstOrNull?.used;

  bool get isEmpty => temperature == null && cpu == null && memory == null;

  String text(Gauge g) {
    String share(double? v) => v == null ? '–' : '${(v * 100).round()}%';
    return switch (g) {
      Gauge.temperature => temperature == null ? '–' : '${temperature!.round()}°',
      Gauge.cpu => share(cpu),
      Gauge.memory => share(memory),
      Gauge.storage => share(storage),
    };
  }

  /// How full its ring is.
  double fill(Gauge g) => switch (g) {
    Gauge.temperature => (((temperature ?? 0) - 20) / 80).clamp(0, 1).toDouble(),
    Gauge.cpu => cpu ?? 0,
    Gauge.memory => memory ?? 0,
    Gauge.storage => storage ?? 0,
  };

  Color color(Gauge g) {
    final (value, high) = switch (g) {
      Gauge.temperature => ((temperature ?? 0) / 100, hot / 100),
      Gauge.cpu => (cpu ?? 0, 0.8),
      Gauge.memory => (memory ?? 0, 0.85),
      Gauge.storage => (storage ?? 0, 0.85),
    };
    return value >= high + 0.1
        ? const Color(0xFFFF6B5E)
        : value >= high
        ? const Color(0xFFFFB84D)
        : const Color(0xFF5CD68A);
  }
}

/// Reads the answers of Glances. Anything unexpected is left out.
ServerStatus readStatus(Object? cpu, Object? memory, Object? sensors, List<Disk> disks) {
  double? number(Object? of, String key) => of is Map && of[key] is num ? of[key].toDouble() : null;
  final heat = [
    if (sensors is List)
      for (final s in sensors)
        if (s is Map && s['unit'] == 'C' && s['value'] is num && s['value'] > 0) s,
  ];
  // The processor's own sensor, otherwise the hottest
  final chip = RegExp('k10temp|coretemp|cpu|package|tctl|tdie', caseSensitive: false);
  final own = heat.where((s) => chip.hasMatch('${s['label']}')).toList();
  final from = own.isEmpty ? heat : own;
  final hottest = from.isEmpty
      ? null
      : from.reduce((a, b) => (b['value'] as num) > (a['value'] as num) ? b : a);
  final total = number(cpu, 'total'), used = number(memory, 'percent');
  return ServerStatus(
    temperature: number(hottest, 'value'),
    hot: math.max(number(hottest, 'warning') ?? 75, 60),
    cpu: total == null ? null : (total / 100).clamp(0, 1).toDouble(),
    memory: used == null ? null : (used / 100).clamp(0, 1).toDouble(),
    memoryTotal: number(memory, 'total')?.round() ?? 0,
    disks: disks,
  );
}

/// The server's own drive from Glances, without the many names it has inside containers.
Disk? systemDisk(Object? fs) {
  Disk? largest;
  if (fs is! List) return null;
  for (final f in fs) {
    if (f is! Map || f['size'] is! int || f['free'] is! int || f['fs_type'] == 'squashfs') continue;
    if (largest == null || f['size'] > largest.total) {
      largest = Disk('System drive', f['size'], f['free']);
    }
  }
  return largest;
}

/// The middle value, or the average of the two in the middle.
double middle(List<num> values) {
  final v = [...values]..sort();
  return (v[(v.length - 1) ~/ 2] + v[v.length ~/ 2]) / 2;
}

/// Asks the server every few seconds, while somebody looks.
class StatusReader extends ValueNotifier<ServerStatus?> {
  StatusReader(this.server, {this.withStorage = true}) : super(null) {
    read();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => read());
  }

  static const port = 61208;

  final Server server;
  final bool withStorage;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  late final Timer _timer;
  List<Disk> _disks = const [];
  DateTime? _disksAt;
  bool _busy = false, _gone = false;

  /// Set while nobody can see it.
  bool resting = false;

  @visibleForTesting
  static Duration patience = const Duration(seconds: 4);

  Future<Object?> _get(String what) async {
    HttpClientRequest? request;
    try {
      final uri = Uri(scheme: 'http', host: server.config.host, port: port, path: '/api/4/$what');
      request = await _client.getUrl(uri);
      final response = await request.close().timeout(patience);
      final text = await utf8.decodeStream(response).timeout(patience);
      return response.statusCode == 200 ? jsonDecode(text) : null;
    } catch (_) {
      request?.abort();
      return null; // Not running, or busy: the next try may work
    }
  }

  final _kept = <String, (Object, int)>{};

  /// One missed answer is normal while the server is busy: the last one counts a little longer.
  @visibleForTesting
  Object? keep(String what, Object? answer) {
    if (answer is Map && answer.isNotEmpty || answer is List && answer.isNotEmpty) {
      _kept[what] = (answer!, 0);
      return answer;
    }
    final (last, missed) = _kept[what] ?? (null, 9);
    if (last == null || missed >= 3) return null;
    _kept[what] = (last, missed + 1);
    return last;
  }

  final _loads = <num>[];

  /// The middle one of the last three, so that a single wrong 0% or 100% does not show.
  Object? _steady(Object? cpu) {
    if (cpu is! Map || cpu['total'] is! num) return cpu;
    _loads.add(cpu['total']);
    if (_loads.length > 3) _loads.removeAt(0);
    return {'total': middle(_loads)};
  }

  Future<void> _readDisks() async {
    final last = _disksAt;
    if (!withStorage || last != null && DateTime.now().difference(last).inSeconds < 60) return;
    _disksAt = DateTime.now();
    final shares = await server.space();
    final system = systemDisk(await _get('fs'));
    _disks = [
      ...shares,
      // Not twice, when it is a shared drive too
      if (system != null && !shares.any((d) => (d.total - system.total).abs() < system.total / 100))
        system,
    ];
  }

  Future<void> read() async {
    if (_busy || _gone || resting) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
    _busy = true;
    try {
      // One by one: asked at the same moment, Glances can measure the CPU over no time at all
      final cpu = keep('cpu', _steady(await _get('cpu')));
      final memory = keep('mem', await _get('mem'));
      final sensors = keep('sensors', await _get('sensors'));
      if (_gone) return;
      value = readStatus(cpu, memory, sensors, _disks);
      await _readDisks();
      if (!_gone) value = readStatus(cpu, memory, sensors, _disks);
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _gone = true;
    _timer.cancel();
    _client.close(force: true);
    super.dispose();
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.fill, this.color, this.width);

  final double fill, width;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final area = (Offset.zero & size).deflate(width / 2);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    // Open below, like a speedometer
    const from = math.pi * 0.75, all = math.pi * 1.5;
    canvas.drawArc(area, from, all, false, line..color = Colors.white24);
    if (fill > 0) canvas.drawArc(area, from, all * fill, false, line..color = color);
  }

  @override
  bool shouldRepaint(_Ring old) => old.fill != fill || old.color != color;
}

/// A ring with the number in it.
class GaugeRing extends StatelessWidget {
  const GaugeRing(this.gauge, this.status, {super.key, required this.size});

  final Gauge gauge;
  final ServerStatus status;
  final double size;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: status.fill(gauge)),
    duration: motion(context, 400),
    curve: Curves.easeOutCubic,
    builder: (_, fill, child) =>
        CustomPaint(painter: _Ring(fill, status.color(gauge), size / 12), child: child),
    child: SizedBox.square(
      dimension: size,
      child: Center(
        child: Text(
          status.text(gauge),
          style: TextStyle(
            fontSize: size * 0.27,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

/// The small gauges in a corner of the video.
class PlayerGauges extends StatefulWidget {
  const PlayerGauges({super.key, required this.server, required this.shown});

  final Server server;
  final List<Gauge> shown;

  /// Null when the settings say no, or there is nothing to show.
  static Widget? of(Store store, {required bool fromServer}) {
    final server = homeServer;
    final shown = Gauge.values.where(store.shows).toList();
    final wanted = switch (store.gauges) {
      GaugeMode.off => false,
      GaugeMode.server => fromServer,
      GaugeMode.always => true,
    };
    if (server == null || !wanted || shown.isEmpty) return null;
    return PlayerGauges(server: server, shown: shown);
  }

  @override
  State<PlayerGauges> createState() => _PlayerGaugesState();
}

class _PlayerGaugesState extends State<PlayerGauges> {
  late final _reader = StatusReader(
    widget.server,
    withStorage: widget.shown.contains(Gauge.storage),
  );

  @override
  void initState() {
    super.initState();
    _reader; // Starts reading
  }

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ValueListenableBuilder(
        valueListenable: _reader,
        builder: (_, status, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final g in widget.shown)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GaugeRing(g, status ?? const ServerStatus(), size: 38),
                    Text(
                      g.short,
                      style: const TextStyle(
                        fontSize: 9,
                        height: 1.1,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// How the server is doing, in the control room. OK reads it again.
class StatusPanel extends StatefulWidget {
  const StatusPanel({super.key, required this.server});

  final Server server;

  @override
  State<StatusPanel> createState() => _StatusPanelState();
}

class _StatusPanelState extends State<StatusPanel> {
  late final _reader = StatusReader(widget.server);
  bool _focused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another page is over this one
    _reader.resting = ModalRoute.isCurrentOf(context) == false;
  }

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  String _detail(Gauge g, ServerStatus s) => switch (g) {
    Gauge.temperature =>
      s.temperature == null
          ? 'Not reported'
          : s.temperature! >= s.hot
          ? 'Hot'
          : 'Normal',
    Gauge.cpu => s.cpu == null ? 'Not reported' : 'In use now',
    Gauge.memory => s.memory == null ? 'Not reported' : 'of ${sizeText(s.memoryTotal)}',
    Gauge.storage => '',
  };

  Widget _gauge(Gauge g, ServerStatus s) => SizedBox(
    width: 176,
    child: Row(
      children: [
        GaugeRing(g, s, size: 64),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                g.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              Text(
                _detail(g, s),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _disk(Disk d) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                d.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '${sizeText(d.free)} free of ${sizeText(d.total)}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        const SizedBox(height: 5),
        LinearProgressIndicator(
          value: d.used,
          minHeight: 4,
          color: ServerStatus(disks: [d]).color(Gauge.storage),
          backgroundColor: Colors.white24,
        ),
      ],
    ),
  );

  Widget _content(ServerStatus? status) {
    if (status == null) {
      return const Align(alignment: Alignment.centerLeft, child: Text('Reading…'));
    }
    return Row(
      children: [
        if (status.isEmpty)
          const SizedBox(
            width: 440,
            child: Text(
              'Temperature, CPU and RAM need the free program Glances on the server, with its web '
              'page on port ${StatusReader.port}.',
              style: TextStyle(fontSize: 14, height: 1.35, color: Colors.white70),
            ),
          )
        else
          for (final g in const [Gauge.temperature, Gauge.cpu, Gauge.memory]) _gauge(g, status),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [for (final d in status.disks.take(2)) _disk(d)],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: InkWell(
      focusColor: Colors.transparent,
      onFocusChange: (on) {
        setState(() => _focused = on);
        if (!on) return;
        // Its heading is above it, and has no focus to scroll to
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Scrollable.maybeOf(context)?.position.animateTo(
            0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        });
      },
      onTap: _reader.read,
      child: Lit(
        on: _focused,
        builder: (_, light) => Container(
          height: 104,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1F27),
            borderRadius: BorderRadius.circular(10),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: light), width: 3),
          ),
          child: ValueListenableBuilder(
            valueListenable: _reader,
            builder: (_, status, _) => _content(status),
          ),
        ),
      ),
    ),
  );
}
