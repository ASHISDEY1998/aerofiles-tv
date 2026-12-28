import 'package:flutter/material.dart';

import 'browse.dart';
import 'dialogs.dart';
import 'files.dart';
import 'home.dart';
import 'home_assistant.dart';
import 'home_panel.dart';
import 'install.dart';
import 'main.dart';
import 'motion.dart';
import 'server.dart';
import 'setup.dart';
import 'status.dart';
import 'store.dart';
import 'system.dart';
import 'transfer.dart';

/// The TV's storage, pendrives, the server and what belongs to them.
///
/// Always there, so that a pendrive is noticed on every tab, but only drawn when [visible].
class ControlRoom extends StatefulWidget {
  const ControlRoom({super.key, required this.store, this.server, required this.visible});

  final Store store;
  final Server? server;
  final bool visible;

  @override
  State<ControlRoom> createState() => _ControlRoomState();
}

class _ControlRoomState extends State<ControlRoom> with WidgetsBindingObserver {
  List<Volume>? _volumes;
  HomeLink? _home;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    System.changes.addListener(_load);
    widget.store.homeChanges.addListener(_loadHome);
    _load();
    _loadHome();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    System.changes.removeListener(_load);
    widget.store.homeChanges.removeListener(_loadHome);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _loadHome() async {
    final home = await widget.store.home();
    if (mounted) setState(() => _home = home);
  }

  Future<void> _load() async {
    final before = _volumes;
    final volumes = await System.volumes();
    if (!mounted) return;
    setState(() => _volumes = volumes);
    if (before == null || ModalRoute.of(context)?.isCurrent != true) return;
    final known = {for (final v in before) v.path};
    for (final v in volumes) {
      if (v.removable && !known.contains(v.path)) return _plugged(v);
    }
  }

  Future<void> _plugged(Volume v) async {
    final open = await choose<Future<void> Function()>(context, '${v.name} is connected', [
      (Icons.photo_library, 'Movies, series and photos', () => _gallery(v)),
      (Icons.folder_open, 'All files', () => _browse(v)),
      (Icons.download, 'Install apps from it', () => _install([v])),
    ], text: '${sizeText(v.free)} free of ${sizeText(v.total)}');
    if (open != null && mounted) await open();
  }

  Future<void> _go(Widget screen) async {
    await Navigator.push(context, page(screen));
    if (mounted) await _load(); // The free space may be different now
  }

  Future<bool> _allowed() async {
    if (await System.storageAllowed() || await System.askStorage()) return true;
    if (mounted) {
      await tell(
        context,
        'Storage is not allowed',
        'To show files on the TV and pendrives, allow AeroFiles TV to use storage. In its '
            'settings page, open Permissions.',
      );
    }
    return false;
  }

  static LocalFiles _files(Volume v) => LocalFiles(v.removable ? v.name : 'TV storage', v.path);

  Future<void> _browse(Volume v, [String inside = '']) async {
    if (!await _allowed() || !mounted) return;
    final files = _files(v);
    await _go(
      BrowseScreen(
        store: widget.store,
        files: files,
        path: inside.isEmpty ? files.root : join(files.root, inside),
      ),
    );
  }

  /// The films, series and photos of a pendrive, with its files on the last tab.
  Future<void> _gallery(Volume v) async {
    if (!await _allowed() || !mounted) return;
    await _go(HomeScreen(store: widget.store, drive: _files(v)));
  }

  Future<void> _install(List<Volume> volumes) async {
    if (!await _allowed() || !mounted) return;
    await _go(ApkScreen(places: volumes.map(_files).toList()));
  }

  @override
  Widget build(BuildContext context) {
    final volumes = _volumes;
    final server = widget.server;
    if (volumes == null || !widget.visible) return const SizedBox();
    void connect() => _go(SetupScreen(store: widget.store));
    final own = volumes.where((v) => !v.removable).firstOrNull;
    final rows = <(String, List<Widget>)>[
      (
        'Files',
        [
          for (final v in volumes)
            _Card(
              key: ValueKey(v.path),
              icon: v.removable ? Icons.usb : Icons.tv,
              name: v.removable ? v.name : 'TV storage',
              detail: '${sizeText(v.free)} free of ${sizeText(v.total)}',
              used: v.total == 0 ? null : 1 - v.free / v.total,
              onPressed: () => v.removable ? _gallery(v) : _browse(v),
            ),
          if (own != null)
            _Card(
              icon: Icons.download,
              name: 'Downloads',
              detail: 'On this TV',
              onPressed: () => _browse(own, 'Download'),
            ),
          _Card(
            icon: Icons.dns,
            name: server == null ? 'Connect a server' : 'Server',
            detail: server?.config.host ?? 'Files from your home server',
            onPressed: server == null
                ? connect
                : () => _go(BrowseScreen(store: widget.store, files: server, path: server.root)),
          ),
        ],
      ),
      (
        'Tools',
        [
          _Card(
            icon: Icons.install_desktop,
            name: 'Install apps',
            detail: 'From APK files',
            // Pendrives first: that is where new apps come from
            onPressed: () => _install([
              ...volumes.where((v) => v.removable),
              ...volumes.where((v) => !v.removable),
            ]),
          ),
          if (server != null)
            _Card(
              icon: Icons.settings,
              name: 'Server settings',
              detail: 'Switch, add, edit or delete',
              onPressed: () => serverMenu(context, widget.store),
            ),
          _Card(
            icon: Icons.videocam,
            name: 'Cameras and solar',
            detail: _home == null ? 'Connect Home Assistant' : 'Home Assistant settings',
            onPressed: () => homeMenu(context, widget.store),
          ),
        ],
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(44, 64, 44, 0),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 27),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (server != null) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 16, 0, 8),
                child: Text(
                  'Server status',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              StatusPanel(server: server),
            ],
            if (_home case final home?)
              HomePanel(key: ObjectKey(home), store: widget.store, link: home),
            for (final (name, cards) in rows) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 20, 0, 8),
                child: Text(
                  name,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              SizedBox(
                height: 144,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(children: cards),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Card extends StatefulWidget {
  const _Card({
    super.key,
    required this.icon,
    required this.name,
    required this.detail,
    required this.onPressed,
    this.used,
  });

  final IconData icon;
  final String name;
  final String detail;
  final double? used;
  final VoidCallback onPressed;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        focusColor: Colors.transparent,
        onFocusChange: (on) => setState(() => _focused = on),
        onTap: widget.onPressed,
        child: Lit(on: _focused, builder: _face),
      ),
    );
  }

  Widget _face(BuildContext context, double light) {
    final ink = inkOn(light);
    return Transform.scale(
      scale: 1 + 0.03 * light,
      child: Container(
        width: 208,
        height: 144,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Color.lerp(const Color(0xFF1A1F27), Colors.white, light),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(widget.icon, size: 34, color: accent),
            const Spacer(),
            Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 3),
            Text(
              widget.detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 4,
              child: widget.used == null
                  ? null
                  : LinearProgressIndicator(
                      value: widget.used,
                      color: accent,
                      backgroundColor: ink.withValues(alpha: 0.2),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
