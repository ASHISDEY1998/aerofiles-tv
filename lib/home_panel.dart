import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'home_assistant.dart';
import 'main.dart';
import 'motion.dart';
import 'player.dart';
import 'server.dart';
import 'store.dart';

/// Pictures of the cameras and the solar readings, asked for while somebody looks.
///
/// The server makes every picture new, so they are fetched one by one and not all at once.
class HomeReader extends ChangeNotifier {
  HomeReader(this.home, this.chosen) {
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
  }

  final HomeAssistant home;

  /// Solar sensors chosen by hand.
  final Map<String, String> chosen;

  late final Timer _timer;
  bool _busy = false, _gone = false;
  int _turn = 0;
  DateTime? _solarAt;

  /// Set while nobody can see it.
  bool resting = false;

  /// Null until Home Assistant has answered.
  List<Thing>? cameras;
  final pictures = <String, Uint8List>{};

  /// Cameras that did not answer the last time.
  final silent = <String>{};
  Map<Solar, String> _sensors = const {};
  Map<Solar, Thing> solar = const {};

  /// When the panels last made something. Null when that is not known.
  DateTime? made;

  /// For longer than Home Assistant remembers.
  bool longSilent = false;
  double? _counted;
  String problem = '';

  bool get hasSolar => _sensors.isNotEmpty;

  /// Reads the solar values again now.
  void refresh() {
    _solarAt = null;
    _tick();
  }

  Future<void> _tick() async {
    if (_busy || _gone || resting) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
    _busy = true;
    try {
      if (cameras == null) {
        await _start();
      } else {
        await _readSolar();
        // Each picture costs the server some work: one every 10 seconds is enough
        final turn = _turn++;
        if (cameras!.isNotEmpty && turn.isEven) await _look(cameras![turn ~/ 2 % cameras!.length]);
      }
      problem = '';
    } catch (e) {
      problem = explain(e);
    } finally {
      _busy = false;
    }
    _tell();
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  Future<void> _start() async {
    final things = await home.things();
    if (_gone) return;
    _sensors = findSolar(things, chosen);
    _take(things);
    await _readHistory();
    if (_gone) return;
    cameras = [
      for (final t in things)
        if (t.id.startsWith('camera.')) t,
    ]..sort((a, b) => compareNames(a.name, b.name));
    _tell();
    for (final c in cameras!) {
      if (_gone || resting) return;
      await _look(c);
    }
  }

  void _take(List<Thing> things) {
    final by = {for (final t in things) t.id: t};
    solar = {for (final e in _sensors.entries) e.key: ?by[e.value]};
    // The month does not depend on which day somebody looks at in Home Assistant
    final count = solar[_counter]?.number;
    if (count != null && _counted != null && count > _counted!) {
      made = DateTime.now();
      longSilent = false;
    }
    _counted = count ?? _counted;
    _solarAt = DateTime.now();
  }

  Solar? get _counter =>
      const [Solar.month, Solar.today, Solar.power].where(_sensors.containsKey).firstOrNull;

  Future<void> _readHistory() async {
    final id = _sensors[_counter];
    if (id == null) return;
    try {
      final last = await home.lastRise(id);
      made = last?.time;
      longSilent = last != null && last.time == null;
    } catch (_) {} // Without a history nothing is said about it
  }

  Future<void> _readSolar() async {
    final last = _solarAt;
    if (!hasSolar || last != null && DateTime.now().difference(last).inSeconds < 30) return;
    final things = <Thing>[];
    for (final id in _sensors.values.toSet()) {
      final thing = await home.thing(id);
      if (thing != null) things.add(thing);
    }
    _take(things);
  }

  Future<void> _look(Thing camera) async {
    try {
      final picture = await home.picture(camera.id);
      if (_gone) return;
      if (picture.isEmpty) throw const FormatException();
      pictures[camera.id] = picture;
      silent.remove(camera.id);
    } catch (_) {
      silent.add(camera.id); // One camera that is off does not stop the others
    }
    _tell();
  }

  @override
  void dispose() {
    _gone = true;
    _timer.cancel();
    home.close();
    super.dispose();
  }
}

/// `Front camera Live view` is only the front camera.
String cameraName(String name) {
  final short = name.replaceFirst(
    RegExp(r'\s+(live\s+view|(live|main|sub)\s*stream)$', caseSensitive: false),
    '',
  );
  return short.isEmpty ? name : short;
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', //
  'October', 'November', 'December',
];

String dayAndTime(DateTime at, DateTime now) {
  final time = '${at.hour}:${'${at.minute}'.padLeft(2, '0')}';
  final today = at.year == now.year && at.month == now.month && at.day == now.day;
  return today ? time : '${at.day} ${_months[at.month - 1]}, $time';
}

/// The value of a sensor, short enough to read from the sofa.
String solarText(Thing? thing) {
  final n = thing?.number;
  if (n == null || !n.isFinite) return '–';
  final digits = thing!.unit == 'W' || thing.unit == 'Wh' || n.abs() >= 100
      ? 0
      : (n.abs() < 10 ? 2 : 1);
  return '${n.toStringAsFixed(digits)} ${thing.unit}';
}

/// The cameras and the solar panels, in the control room.
class HomePanel extends StatefulWidget {
  const HomePanel({super.key, required this.store, required this.link});

  final Store store;
  final HomeLink link;

  @override
  State<HomePanel> createState() => _HomePanelState();
}

class _HomePanelState extends State<HomePanel> {
  late final _reader = HomeReader(HomeAssistant(widget.link), widget.store.solarSensors);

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

  void _watch(Thing camera) {
    final all = [
      for (final c in _reader.cameras!) Entry(path: c.id, name: cameraName(c.name), isFolder: true),
    ];
    Navigator.push(
      context,
      curtain<void>(
        PlayerScreen(
          store: widget.store,
          files: Cameras(_reader.home),
          videos: all,
          first: all[_reader.cameras!.indexOf(camera)],
          live: true,
        ),
      ),
    );
  }

  static Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 0, 8),
    child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _reader,
    builder: (_, _) {
      final r = _reader;
      final cameras = r.cameras;
      if (cameras == null || cameras.isEmpty && !r.hasSolar) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading('Cameras and solar'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                r.problem.isNotEmpty
                    ? r.problem
                    : cameras == null
                    ? 'Reading…'
                    : 'Home Assistant has no cameras or solar sensors for this login.',
                style: const TextStyle(fontSize: 14, color: Colors.white70),
              ),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cameras.isNotEmpty) ...[
            _heading('Cameras'),
            SizedBox(
              height: 144,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  children: [
                    for (final c in cameras)
                      _CameraCard(
                        key: ValueKey(c.id),
                        name: cameraName(c.name),
                        picture: r.pictures[c.id],
                        silent: r.silent.contains(c.id),
                        onPressed: () => _watch(c),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (r.hasSolar) ...[
            _heading('Solar'),
            SolarPanel(
              readings: r.solar,
              made: r.made,
              longSilent: r.longSilent,
              problem: r.problem,
              onPressed: r.refresh,
            ),
          ],
        ],
      );
    },
  );
}

class _CameraCard extends StatefulWidget {
  const _CameraCard({
    super.key,
    required this.name,
    required this.picture,
    required this.silent,
    required this.onPressed,
  });

  final String name;
  final Uint8List? picture;
  final bool silent;
  final VoidCallback onPressed;

  @override
  State<_CameraCard> createState() => _CameraCardState();
}

class _CameraCardState extends State<_CameraCard> {
  bool _focused = false;
  late ImageProvider? _image = _small(widget.picture);

  /// Cameras send large pictures: only as much of them as the card shows is kept.
  static ImageProvider? _small(Uint8List? data) =>
      data == null ? null : ResizeImage(MemoryImage(data), width: 416);

  @override
  void didUpdateWidget(_CameraCard old) {
    super.didUpdateWidget(old);
    if (identical(old.picture, widget.picture)) return;
    _image?.evict(); // Never shown again
    _image = _small(widget.picture);
  }

  @override
  void dispose() {
    _image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: InkWell(
      focusColor: Colors.transparent,
      onFocusChange: (on) => setState(() => _focused = on),
      onTap: widget.onPressed,
      child: Lit(
        on: _focused,
        builder: (_, light) => Transform.scale(
          scale: 1 + 0.03 * light,
          child: Container(
            width: 256,
            height: 144,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1F27),
              borderRadius: BorderRadius.circular(10),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: light), width: 3),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_image case final image?)
                  Opacity(
                    opacity: widget.silent ? 0.35 : 1,
                    child: Image(
                      image: image,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  )
                else
                  const Center(child: Icon(Icons.videocam, size: 34, color: accent)),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0xCC000000)],
                      ),
                    ),
                    child: Text(
                      widget.silent ? '${widget.name}  ·  No picture' : widget.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// What the solar panels make. OK reads it again.
class SolarPanel extends StatefulWidget {
  const SolarPanel({
    super.key,
    required this.readings,
    required this.made,
    this.longSilent = false,
    required this.onPressed,
    this.problem = '',
    this.now,
  });

  final Map<Solar, Thing> readings;
  final DateTime? made;
  final bool longSilent;
  final String problem;
  final VoidCallback onPressed;

  /// For tests.
  final DateTime? now;

  @override
  State<SolarPanel> createState() => _SolarPanelState();
}

class _SolarPanelState extends State<SolarPanel> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    final made = widget.made;
    final silent = widget.longSilent || isSilent(made, now);
    final note = widget.problem.isNotEmpty
        ? widget.problem
        : silent
        ? '${made == null ? 'No data for days' : 'No data since ${dayAndTime(made, now)}'}. The panels may still be working: check the '
              'inverter.'
        : made == null
        ? ''
        : 'Updated ${dayAndTime(made, now)}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        focusColor: Colors.transparent,
        onFocusChange: (on) => setState(() => _focused = on),
        onTap: widget.onPressed,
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
            child: Row(
              children: [
                Icon(
                  silent ? Icons.cloud_off : Icons.solar_power,
                  size: 40,
                  color: silent ? problemColor : const Color(0xFFFFB84D),
                ),
                const SizedBox(width: 20),
                for (final s in Solar.values)
                  if (widget.readings.containsKey(s))
                    SizedBox(
                      width: 140,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            // A 0 from an inverter that is silent is no measurement
                            silent && s != Solar.month ? '–' : solarText(widget.readings[s]),
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.label,
                            style: const TextStyle(fontSize: 13, color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                Expanded(
                  child: Text(
                    note,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: silent || widget.problem.isNotEmpty ? problemColor : Colors.white70,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _Do { edit, sensors, delete }

/// Connect Home Assistant, or change what is saved.
Future<void> homeMenu(BuildContext context, Store store) async {
  final address = store.homeAddress;
  Future<void> connect() => Navigator.push(context, page<void>(HomeSetupScreen(store: store)));
  if (address == null) return connect();
  final what = await choose<_Do>(
    context,
    'Home Assistant ${Uri.parse(address).host}',
    [
      (Icons.edit, 'Sign in again', _Do.edit),
      (Icons.solar_power, 'Choose solar sensors', _Do.sensors),
      (Icons.delete, 'Delete', _Do.delete),
    ],
    text:
        'Cameras and solar are shown in the control room. The app only reads, and switches nothing.',
  );
  if (what == null || !context.mounted) return;
  switch (what) {
    case _Do.edit:
      return connect();
    case _Do.sensors:
      return _chooseSensors(context, store);
    case _Do.delete:
      final yes = await confirm(
        context,
        'Delete the connection to Home Assistant?',
        'This TV forgets the address and its key. Nothing changes in Home Assistant.',
        'Delete',
      );
      if (!yes) return;
      final link = await store.home();
      await store.setHome(null);
      if (link == null) return;
      final home = HomeAssistant(link);
      await home.signOut();
      home.close();
  }
}

Future<void> _chooseSensors(BuildContext context, Store store) async {
  final link = await store.home();
  if (link == null) return;
  final home = HomeAssistant(link);
  try {
    final things = await home.things();
    final chosen = {...store.solarSensors};
    while (true) {
      if (!context.mounted) return;
      final now = findSolar(things, chosen);
      String name(String? id) => things.where((t) => t.id == id).firstOrNull?.name ?? 'Not found';
      final role = await choose<Solar>(
        context,
        'Solar sensors',
        [for (final s in Solar.values) (Icons.solar_power, '${s.label}: ${name(now[s])}', s)],
        text: 'The app finds them by their names. Choose another one if it is wrong.',
      );
      if (role == null || !context.mounted) return;
      final fitting = things.where(role.fits).toList()
        ..sort((a, b) => compareNames(a.name, b.name));
      final id = await choose<String>(context, role.label, [
        (Icons.auto_awesome, 'Find it automatically', ''),
        for (final t in fitting) (Icons.sensors, '${t.name}  ·  ${solarText(t)}', t.id),
      ]);
      if (id == null) continue;
      id.isEmpty ? chosen.remove(role.name) : chosen[role.name] = id;
      await store.setSolarSensors(chosen);
    }
  } catch (e) {
    if (context.mounted) await tell(context, 'It did not work', explain(e));
  } finally {
    home.close();
  }
}

/// Address and login of Home Assistant.
class HomeSetupScreen extends StatefulWidget {
  const HomeSetupScreen({super.key, required this.store});

  final Store store;

  @override
  State<HomeSetupScreen> createState() => _HomeSetupScreenState();
}

class _HomeSetupScreenState extends State<HomeSetupScreen> {
  // Often the same computer as the files
  late String _address =
      widget.store.homeAddress ??
      (widget.store.servers.isEmpty ? '' : widget.store.servers[widget.store.active].host);
  String _user = '', _password = '', _problem = '';
  bool _busy = false;

  Future<void> _edit(
    String label,
    String now,
    ValueChanged<String> set, {
    bool secret = false,
  }) async {
    final text = await askText(context, label, now, secret: secret);
    if (text != null && mounted) setState(() => set(secret ? text : text.trim()));
  }

  Future<void> _connect() async {
    if (_busy) return;
    final address = homeAddress(_address);
    if (address == null) return setState(() => _problem = 'The address is not right.');
    if (_user.isEmpty || _password.isEmpty) {
      return setState(() => _problem = 'Enter the username and password first.');
    }
    setState(() {
      _busy = true;
      _problem = '';
    });
    try {
      final link = await HomeAssistant.signIn(
        address,
        _user,
        _password,
        () async => mounted ? await askText(context, 'Code from your authenticator app', '') : null,
      );
      await widget.store.setHome(link);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = explain(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: screenEdge,
      child: ListView(
        children: [
          const Text('Connect to Home Assistant', style: TextStyle(fontSize: 24)),
          const SizedBox(height: 8),
          const Text(
            'Shows your cameras and solar panels in the control room. Your password is not saved, '
            'only a key for this TV. Everyone who uses this TV can see the cameras.',
            style: TextStyle(fontSize: 14, height: 1.35, color: Colors.white70),
          ),
          const SizedBox(height: 14),
          TvRow(
            icon: Icons.home,
            title: 'Address',
            detail: _address.isEmpty ? 'for example 192.168.1.10' : _address,
            autofocus: true,
            onPressed: () => _edit('Address', _address, (v) => _address = v),
          ),
          TvRow(
            icon: Icons.person,
            title: 'Username',
            detail: _user.isEmpty ? 'not set' : _user,
            onPressed: () => _edit('Username', _user, (v) => _user = v),
          ),
          TvRow(
            icon: Icons.key,
            title: 'Password',
            detail: _password.isEmpty ? 'not set' : '••••••',
            onPressed: () => _edit('Password', _password, (v) => _password = v, secret: true),
          ),
          const SizedBox(height: 10),
          TvRow(icon: Icons.login, title: _busy ? 'Connecting…' : 'Connect', onPressed: _connect),
          const SizedBox(height: 14),
          Text(_problem, style: const TextStyle(fontSize: 16, color: problemColor)),
        ],
      ),
    ),
  );
}
