import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'home.dart';
import 'main.dart';
import 'motion.dart';
import 'server.dart';
import 'store.dart';

/// Edit or delete the saved server.
Future<void> serverMenu(BuildContext context, Store store, ServerConfig config) async {
  final edit = await choose<bool>(
    context,
    'Server ${config.host}',
    [(Icons.edit, 'Edit', true), (Icons.delete, 'Delete', false)],
    text: 'Saved on this TV. The app connects by itself when it opens.',
  );
  if (edit == null || !context.mounted) return;
  if (edit) {
    await Navigator.push(context, page(SetupScreen(store: store, config: config)));
    return;
  }
  final yes = await confirm(
    context,
    'Delete the server ${config.host}?',
    'This TV forgets the address, username and password. '
        'The files on the server and your watch progress stay.',
    'Delete',
  );
  if (!yes) return;
  await store.removeServer();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(page(HomeScreen(store: store)), (_) => false);
}

/// Address and login of the server. Each line opens its own box, so the arrows never get caught
/// inside a text field.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.store, this.config});

  final Store store;
  final ServerConfig? config;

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
      await widget.store.saveServer(server.config);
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
