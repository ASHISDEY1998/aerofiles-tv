import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'home.dart';
import 'main.dart';
import 'motion.dart';
import 'server.dart';
import 'store.dart';

/// What tells servers apart in a list.
String serverLabel(ServerConfig c) => c.folder.isEmpty ? c.host : '${c.host}  ·  ${c.folder}';

enum _Do { use, edit, delete, add }

/// Switch between the saved servers, edit or delete one, or add another.
Future<void> serverMenu(BuildContext context, Store store) async {
  final servers = store.servers;
  Future<void> add() => Navigator.push(context, page<void>(SetupScreen(store: store)));
  if (servers.isEmpty) return add();
  var at = store.active;
  if (servers.length > 1) {
    final picked = await choose<int>(
      context,
      'Servers',
      [
        for (final (i, s) in servers.indexed)
          (i == at ? Icons.radio_button_checked : Icons.radio_button_off, serverLabel(s), i),
        (Icons.add, 'Add a server', -1),
      ],
      text: 'One is shown at a time. The app connects to it by itself when it opens.',
      focus: at,
    );
    if (picked == null || !context.mounted) return;
    if (picked < 0) return add();
    at = picked;
  }
  final config = servers[at];
  final what = await choose<_Do>(
    context,
    'Server ${serverLabel(config)}',
    [
      if (at != store.active) (Icons.login, 'Use this server', _Do.use),
      (Icons.edit, 'Edit', _Do.edit),
      (Icons.delete, 'Delete', _Do.delete),
      if (servers.length == 1) (Icons.add, 'Add another server', _Do.add),
    ],
    text: servers.length > 1 ? '' : 'Saved on this TV. The app connects by itself when it opens.',
  );
  if (what == null || !context.mounted) return;
  switch (what) {
    case _Do.add:
      return add();
    case _Do.use:
      await store.setActive(at);
    case _Do.edit:
      final saved = await store.server(at);
      if (!context.mounted) return;
      await Navigator.push(context, page<void>(SetupScreen(store: store, config: saved, at: at)));
      return;
    case _Do.delete:
      final yes = await confirm(
        context,
        'Delete the server ${serverLabel(config)}?',
        'This TV forgets the address, username and password. '
            'The files on the server and your watch progress stay.',
        'Delete',
      );
      if (!yes) return;
      await store.removeServer(at);
  }
  final now = await store.server();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    page(HomeScreen(store: store, server: now == null ? null : Server(now))),
    (_) => false,
  );
}

/// Address and login of the server. Each line opens its own box, so the arrows never get caught
/// inside a text field.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.store, this.config, this.at});

  final Store store;
  final ServerConfig? config;

  /// Which saved server this is. A new one without it.
  final int? at;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late final _start = widget.config ?? widget.store.draft;
  late String _host = _start?.host ?? '';
  late String _folder = _start?.folder ?? '';
  late String _user = _start?.user ?? '';
  late String _password = _start?.password ?? '';
  bool _busy = false;
  String _problem = '';

  Future<void> _edit(
    String label,
    String now,
    ValueChanged<String> set, {
    bool secret = false,
  }) async {
    final text = await askText(context, label, now, secret: secret);
    if (text == null || !mounted) return;
    setState(() => set(secret ? text : text.trim()));
    if (widget.config == null) widget.store.draft = _typed;
  }

  ServerConfig get _typed =>
      ServerConfig(host: _host, folder: cleanPath(_folder), user: _user, password: _password);

  Future<void> _connect() async {
    if (_busy) return;
    if (_host.isEmpty) return setState(() => _problem = 'Enter the server address first.');
    setState(() {
      _busy = true;
      _problem = '';
    });
    final server = Server(_typed);
    try {
      await server.list(server.root);
      await widget.store.saveServer(server.config, at: widget.at);
      widget.store.draft = null;
      if (!mounted) return server.close().ignore();
      Navigator.of(
        context,
      ).pushAndRemoveUntil(page(HomeScreen(store: widget.store, server: server)), (_) => false);
    } catch (e) {
      server.close().ignore();
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = explain(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String shown(String value, String hint) => value.isEmpty ? hint : value;
    return Scaffold(
      body: Padding(
        padding: screenEdge,
        child: ListView(
          children: [
            const Text('Connect to your server', style: TextStyle(fontSize: 24)),
            const SizedBox(height: 14),
            TvRow(
              icon: Icons.dns,
              title: 'Address',
              detail: shown(_host, 'for example 192.168.1.10'),
              autofocus: true,
              onPressed: () => _edit('Address', _host, (v) => _host = v),
            ),
            TvRow(
              icon: Icons.folder,
              title: 'Folder',
              detail: shown(_folder, 'empty shows everything shared'),
              onPressed: () =>
                  _edit('Folder, for example Drive/Movies', _folder, (v) => _folder = v),
            ),
            TvRow(
              icon: Icons.person,
              title: 'Username',
              detail: shown(_user, 'empty for guest'),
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
}
