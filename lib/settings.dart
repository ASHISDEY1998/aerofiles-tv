import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cache.dart';
import 'dialogs.dart';
import 'home_panel.dart';
import 'main.dart';
import 'motion.dart';
import 'player_settings.dart';
import 'server.dart';
import 'setup.dart';
import 'status.dart';
import 'store.dart';
import 'system.dart';
import 'transfer.dart';
import 'update.dart';

/// The settings of the app itself, as a tab of the home page.
class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, required this.store, this.server});

  final Store store;
  final Server? server;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final _cache = AppCache();
  String _version = '';
  int? _size;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final size = await _cache.size();
    final (version, build) = await System.version();
    if (!mounted) return;
    setState(() {
      _size = size;
      // Flutter puts 1000 or 2000 on top for each kind of TV chip
      _version = version.isEmpty ? '' : '$version (build ${build % 1000})';
    });
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    Update? update;
    var problem = '';
    try {
      final version = (await System.version()).$1;
      update = await findUpdate(version, beta: widget.store.beta);
    } catch (e) {
      problem = explain(e);
    }
    if (!mounted) return;
    setState(() => _checking = false);
    if (update != null) return offerUpdate(context, widget.store, update);
    await tell(context, problem.isEmpty ? 'You have the newest version' : 'No update', problem);
  }

  Future<void> _beta() async {
    if (!widget.store.beta) {
      final yes = await choose<bool>(context, 'Get beta versions?', [
        (Icons.close, 'Cancel', false),
        (Icons.science, 'Turn on', true),
      ], text: 'They bring new features earlier, and may have faults.');
      if (yes != true) return;
    }
    await widget.store.setBeta(!widget.store.beta);
    if (mounted) setState(() {});
  }

  Future<void> _gauges() async {
    final now = widget.store.gauges;
    final mode = await choose<GaugeMode>(
      context,
      'Server status in the player',
      [
        for (final m in GaugeMode.values)
          (m == now ? Icons.radio_button_checked : Icons.radio_button_off, m.label, m),
      ],
      text: 'Small gauges in the corner of the video.',
      focus: now.index,
    );
    if (mode == null) return;
    await widget.store.setGauges(mode);
    if (mounted) setState(() {});
  }

  Future<void> _gauge(Gauge g) async {
    await widget.store.setShows(g, !widget.store.shows(g));
    if (mounted) setState(() {});
  }

  Future<void> _clean() async {
    final yes = await choose<bool>(
      context,
      'Clean the cache?',
      [(Icons.cleaning_services, 'Clean', true), (Icons.close, 'Cancel', false)],
      text:
          'Removes saved posters and title details. They are downloaded again when needed. '
          'Your files, server login and watch progress stay.',
    );
    if (yes != true) return;
    final before = _size ?? 0;
    await _cache.clean();
    await _read();
    if (mounted) await tell(context, 'The cache is clean', '${sizeText(before)} freed.');
  }

  Future<void> _home() async {
    await homeMenu(context, widget.store);
    if (mounted) setState(() {});
  }

  Future<void> _go(Widget screen) => Navigator.push(context, page(screen));

  Future<void> _text(String title, String asset) async {
    final text = await rootBundle.loadString(asset);
    if (mounted) await _go(TextScreen(title: title, text: plain(text)));
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(48, 74, 48, 27),
    children: [
      TvRow(
        icon: Icons.dns,
        title: 'Server',
        detail: switch (widget.store.servers.length) {
          > 1 && final n => '${widget.server?.config.host ?? ''}  ·  $n saved',
          _ => widget.server?.config.host ?? 'Not connected',
        },
        onPressed: () => serverMenu(context, widget.store),
      ),
      TvRow(
        icon: Icons.play_circle,
        title: 'Player',
        detail: 'Picture, sound, subtitles',
        onPressed: () => _go(PlayerSettingsScreen(widget.store)),
      ),
      if (widget.server != null) ...[
        TvRow(
          icon: Icons.speed,
          title: 'Server status in the player',
          detail: widget.store.gauges.label,
          onPressed: _gauges,
        ),
        if (widget.store.gauges != GaugeMode.off)
          for (final g in Gauge.values)
            Arrive(
              key: ValueKey(g),
              from: const Offset(0, -12),
              child: Padding(
                padding: const EdgeInsets.only(left: 36),
                child: TvRow(
                  icon: g.icon,
                  title: g.label,
                  detail: widget.store.shows(g) ? 'On' : 'Off',
                  onPressed: () => _gauge(g),
                ),
              ),
            ),
      ],
      TvRow(
        icon: Icons.videocam,
        title: 'Cameras and solar',
        detail: switch (widget.store.homeAddress) {
          final address? => Uri.parse(address).host,
          _ => 'Not connected',
        },
        onPressed: _home,
      ),
      TvRow(
        icon: Icons.system_update,
        title: _checking ? 'Checking…' : 'Check for updates',
        detail: _version,
        onPressed: _check,
      ),
      TvRow(
        icon: Icons.science,
        title: 'Beta versions',
        detail: widget.store.beta ? 'On' : 'Off',
        onPressed: _beta,
      ),
      TvRow(
        icon: Icons.cleaning_services,
        title: 'Clean cache',
        detail: _size == null ? '' : sizeText(_size!),
        onPressed: _clean,
      ),
      TvRow(
        icon: Icons.privacy_tip,
        title: 'Privacy policy',
        onPressed: () => _text('Privacy policy', 'PRIVACY.md'),
      ),
      TvRow(
        icon: Icons.gavel,
        title: 'Terms of use',
        onPressed: () => _text('Terms of use', 'TERMS.md'),
      ),
      TvRow(icon: Icons.article, title: 'Licences', onPressed: () => _go(const LicencesScreen())),
    ],
  );
}

/// Markdown without its signs, and with the lines of a paragraph joined.
String plain(String markdown) => markdown
    .replaceFirst(RegExp(r'^# .*\n+'), '')
    .replaceAll(RegExp(r'^#+ ', multiLine: true), '')
    .replaceAll(RegExp(r'^- ', multiLine: true), '• ')
    .replaceAll(RegExp(r'[*`]'), '')
    .replaceAll(RegExp(r'(?<=[^\n]) *\n *(?=[^\n•])'), ' ')
    .trim();

/// A long text. Up and down scroll it.
class TextScreen extends StatefulWidget {
  const TextScreen({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  State<TextScreen> createState() => _TextScreenState();
}

class _TextScreenState extends State<TextScreen> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 160.0,
      LogicalKeyboardKey.arrowUp => -160.0,
      _ => 0.0,
    };
    if (by == 0) return KeyEventResult.ignored;
    final to = (_scroll.offset + by).clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(to, duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(48, 27, 48, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 24)),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.only(bottom: 27),
                child: SizedBox(
                  width: double.infinity,
                  child: Text(widget.text, style: const TextStyle(fontSize: 15, height: 1.45)),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The app's own licence, and those of everything inside it.
class LicencesScreen extends StatefulWidget {
  const LicencesScreen({super.key});

  @override
  State<LicencesScreen> createState() => _LicencesScreenState();
}

class _LicencesScreenState extends State<LicencesScreen> {
  static const _own = [
    ('AeroFiles TV', 'LICENSE'),
    ('Video engine, server access and film details', 'THIRD_PARTY_NOTICES.md'),
    ('GNU LGPL 2.1', 'licenses/LGPLv2.1.txt'),
    ('GNU LGPL 3', 'licenses/LGPLv3.txt'),
    ('GNU GPL 3, which LGPL 3 builds on', 'licenses/GPLv3.txt'),
  ];

  Map<String, List<LicenseEntry>> _packages = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final found = <String, List<LicenseEntry>>{};
    await for (final e in LicenseRegistry.licenses) {
      for (final p in e.packages) {
        (found[p] ??= []).add(e);
      }
    }
    found.remove('aerofiles_tv');
    final names = found.keys.toList()..sort(compareNames);
    if (mounted) setState(() => _packages = {for (final n in names) n: found[n]!});
  }

  void _show(String title, String text) =>
      Navigator.push(context, page(TextScreen(title: title, text: text)));

  @override
  Widget build(BuildContext context) {
    final names = _packages.keys.toList();
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.fromLTRB(48, 27, 48, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Licences', style: TextStyle(fontSize: 24)),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.builder(
                itemExtent: 54,
                itemCount: _own.length + names.length,
                itemBuilder: (_, i) {
                  if (i < _own.length) {
                    final (title, asset) = _own[i];
                    return TvRow(
                      icon: Icons.article,
                      title: title,
                      autofocus: i == 0,
                      onPressed: () async {
                        final text = await rootBundle.loadString(asset);
                        _show(title, asset.endsWith('.md') ? plain(text) : text);
                      },
                    );
                  }
                  final name = names[i - _own.length];
                  return TvRow(
                    icon: Icons.code,
                    title: name,
                    onPressed: () => _show(
                      name,
                      [
                        for (final e in _packages[name]!)
                          e.paragraphs.map((p) => p.text).join('\n\n'),
                      ].join('\n\n———\n\n'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
