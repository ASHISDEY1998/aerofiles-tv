import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dialogs.dart';
import 'files.dart';
import 'look.dart';
import 'main.dart';
import 'motion.dart';
import 'photos.dart';
import 'player.dart';
import 'server.dart';
import 'store.dart';
import 'system.dart';
import 'transfer.dart';

bool isApp(String name) => name.toLowerCase().endsWith('.apk');

/// Installs an APK file. One on the server is first copied to the TV.
Future<void> installApk(BuildContext context, Files files, Entry apk) async {
  var path = apk.path;
  File? copy;
  if (files is! LocalFiles) {
    final to = copy = File('${Directory.systemTemp.path}/install.apk');
    path = to.path;
    final done = await runTransfer(context, 'Getting ${apk.name}', (t) async {
      if (await to.exists()) await to.delete(); // Left from the last time
      await t.fetch(files, apk, LocalFiles('', to.parent.path), to.path);
    });
    if (!done || !context.mounted) return;
  }
  await installFile(context, path, apk.title);
  copy?.delete().ignore();
}

Future<void> installFile(BuildContext context, String path, String name) async {
  final navigator = Navigator.of(context);
  var open = true;
  final shown = showDialog<void>(
    context: context,
    builder: (_) => const AlertDialog(content: Text('Installing… Android asks you to confirm.')),
  ).whenComplete(() => open = false);
  String? problem;
  try {
    problem = await System.install(path);
  } on PlatformException catch (e) {
    problem = e.message ?? 'Android refused it.';
  }
  if (open) navigator.pop();
  await shown;
  if (!context.mounted) return;
  await tell(context, problem == null ? '$name is installed' : 'Not installed', problem ?? '');
}

enum _Do { open, copy, move, rename, delete, select, newFolder }

/// One folder on the TV, a pendrive or the server.
///
/// OK opens, right shows what else can be done.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({
    super.key,
    required this.store,
    required this.files,
    required this.path,
    this.tabs,
  });

  final Store store;
  final Files files;
  final String path;

  /// Moves the focus when this is one of the tabs of the home page, below them.
  final RowByRow? tabs;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  static const double _rowHeight = 54;

  List<Entry>? _entries;
  String _problem = '';
  final _chosen = <String>{};
  bool _choosing = false;
  int _at = 0; // The row that had the focus last
  int _round = 0; // New rows after each reading, so that one of them takes the focus
  ScrollController _scroll = ScrollController();

  Files get _files => widget.files;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({String? focus}) async {
    List<Entry> entries = const [];
    var problem = '';
    try {
      await _files.start();
      entries = [
        for (final e in await _files.everything(widget.path))
          if (!e.name.startsWith('.') && !e.name.startsWith('@')) e,
      ];
    } catch (e) {
      problem = explain(e);
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _problem = problem;
      _chosen.clear();
      _choosing = false;
      _round++;
      final i = entries.indexWhere((e) => e.path == focus);
      _at = i >= 0 ? i : _at.clamp(0, math.max(0, entries.length - 1));
      _scroll.dispose();
      _scroll = ScrollController(initialScrollOffset: math.max(0, _at - 3) * _rowHeight);
    });
  }

  Future<void> _go(Widget screen, {bool video = false}) async {
    await Navigator.push(context, video ? curtain<void>(screen) : page<void>(screen));
    if (mounted) setState(() {});
  }

  Future<void> _open(Entry e) async {
    if (_choosing) {
      return setState(() => _chosen.remove(e.path) || _chosen.add(e.path));
    }
    if (e.isFolder) {
      return _go(BrowseScreen(store: widget.store, files: _files, path: e.path));
    }
    List<Entry> like(bool Function(String) kind) => [
      for (final x in _entries!)
        if (!x.isFolder && kind(x.name)) x,
    ];
    if (isVideo(e.name)) {
      return _go(
        video: true,
        PlayerScreen(store: widget.store, files: _files, videos: like(isVideo), first: e),
      );
    }
    if (isImage(e.name)) {
      final photos = like(isImage);
      return _go(PhotoScreen(files: _files, photos: photos, first: photos.indexOf(e)));
    }
    if (isApp(e.name)) return installApk(context, _files, e);
    await tell(
      context,
      e.name,
      'AeroFiles TV opens videos, photos and APK files. You can still copy, move, rename or '
      'delete this one.',
    );
  }

  Future<void> _menu(Entry e) async {
    if (!_files.canHold(widget.path)) return; // The list of shares
    final items = _choosing && _chosen.isNotEmpty
        ? [
            for (final x in _entries!)
              if (_chosen.contains(x.path)) x,
          ]
        : [e];
    final one = items.length == 1;
    final what = await choose<_Do>(
      context,
      one ? items.first.name : '${items.length} items',
      [
        if (one && !_choosing)
          isApp(e.name)
              ? (Icons.download, 'Install', _Do.open)
              : (Icons.open_in_new, 'Open', _Do.open),
        (Icons.copy, 'Copy', _Do.copy),
        (Icons.drive_file_move, 'Move', _Do.move),
        if (one) (Icons.edit, 'Rename', _Do.rename),
        (Icons.delete, 'Delete', _Do.delete),
        if (!_choosing) (Icons.checklist, 'Select several', _Do.select),
        (Icons.create_new_folder, 'New folder here', _Do.newFolder),
      ],
      text: one && !items.first.isFolder ? sizeText(items.first.size) : '',
    );
    if (what == null || !mounted) return;
    switch (what) {
      case _Do.open:
        await _open(items.first);
      case _Do.copy || _Do.move:
        Picked.now.value = Picked(_files, items, move: what == _Do.move);
        setState(() {
          _choosing = false;
          _chosen.clear();
        });
      case _Do.rename:
        await _rename(items.first);
      case _Do.delete:
        await _delete(items);
      case _Do.select:
        setState(() {
          _choosing = true;
          _chosen.add(e.path);
        });
      case _Do.newFolder:
        await _newFolder();
    }
  }

  Future<void> _delete(List<Entry> items) async {
    final one = items.length == 1;
    final name = one ? '"${items.first.name}"' : '${items.length} items';
    final inside = items.any((i) => i.isFolder) ? ' Everything inside is deleted too.' : '';
    // What and where, so that nobody deletes on the server what was meant for the pendrive
    final names = items.take(3).map((i) => i.name).join(', ');
    final more = items.length > 3 ? ' and ${items.length - 3} more' : '';
    final folder = widget.path == _files.root ? '' : ' › ${widget.path.split('/').last}';
    final text =
        'From ${_files.name}$folder${one ? '' : ': $names$more'}.\n'
        'This cannot be undone.$inside';
    if (!await confirm(context, 'Delete $name?', text, 'Delete')) return;
    if (!mounted) return;
    // They could no longer be copied
    final picked = Picked.now.value;
    if (picked != null && identical(picked.files, _files)) Picked.now.value = null;
    await runTransfer(context, 'Deleting $name', (t) => t.delete(_files, items));
    await _load();
  }

  /// A valid name from the user, or null.
  Future<String?> _name(String label, String now) async {
    final text = (await askText(context, label, now))?.trim();
    if (text == null || text == now || !mounted) return null;
    final bad = badName(text);
    if (bad == null) return text;
    await tell(context, 'This name does not work', bad);
    return null;
  }

  Future<void> _change(String path, Future<void> Function() job, {String? old}) async {
    try {
      // "film" to "Film" is the same file for the TV and for pendrives
      final same = old?.toLowerCase() == path.toLowerCase();
      if (!same && await _files.exists(path)) throw const Problem('This name is already taken.');
      await job();
    } catch (e) {
      if (mounted) await tell(context, 'It did not work', explain(e, changing: true));
      return;
    }
    await _load(focus: path);
  }

  Future<void> _rename(Entry e) async {
    final name = await _name('New name', e.name);
    if (name == null) return;
    final to = join(widget.path, name);
    await _change(to, () => _files.rename(e.path, to), old: e.path);
  }

  Future<void> _newFolder() async {
    final name = await _name('Name of the new folder', '');
    if (name == null) return;
    final path = join(widget.path, name);
    await _change(path, () => _files.makeFolder(path));
  }

  Future<void> _put(Picked picked) async {
    final done = await runTransfer(
      context,
      picked.move ? 'Moving' : 'Copying',
      (t) => t.run(picked, _files, widget.path),
    );
    if (done) Picked.now.value = null;
    await _load();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final entries = _entries ?? const [];
    final right = event.logicalKey == LogicalKeyboardKey.arrowRight;
    if (event is! KeyDownEvent || _at >= entries.length) return KeyEventResult.ignored;
    if (!right && event.logicalKey != LogicalKeyboardKey.contextMenu) return KeyEventResult.ignored;
    _menu(entries[_at]);
    return KeyEventResult.handled;
  }

  static IconData _icon(Entry e) => e.isFolder
      ? Icons.folder
      : isVideo(e.name)
      ? Icons.movie
      : isImage(e.name)
      ? Icons.image
      : isApp(e.name)
      ? Icons.android
      : Icons.insert_drive_file;

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final holds = _files.canHold(widget.path);
    final top = widget.path == _files.root;
    return PopScope(
      canPop: !_choosing,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        setState(() {
          _choosing = false;
          _chosen.clear();
        });
      },
      child: Scaffold(
        body: Padding(
          padding: widget.tabs == null ? screenEdge : const EdgeInsets.fromLTRB(48, 74, 48, 27),
          child: FocusTraversalGroup(
            policy: widget.tabs ?? RowByRow(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _choosing
                            ? '${_chosen.length} selected'
                            : top
                            ? _files.name
                            : widget.path.split('/').last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 24),
                      ),
                    ),
                    if (entries != null && _problem.isEmpty && holds)
                      ValueListenableBuilder(
                        valueListenable: Picked.now,
                        builder: (_, picked, _) => Row(
                          children: [
                            if (picked != null) ...[
                              Pill(
                                key: ValueKey('put $_round'),
                                icon: Icons.content_paste,
                                label:
                                    '${picked.move ? 'Move' : 'Copy'} '
                                    '${picked.items.length == 1 ? '1 item' : '${picked.items.length} items'}'
                                    ' here',
                                autofocus: entries.isEmpty,
                                onPressed: () => _put(picked),
                              ),
                              Pill(
                                icon: Icons.close,
                                label: 'Cancel',
                                onPressed: () => Picked.now.value = null,
                              ),
                            ],
                            Pill(
                              key: ValueKey('new $_round'),
                              icon: Icons.create_new_folder,
                              label: 'New folder',
                              autofocus: entries.isEmpty && picked == null,
                              onPressed: _newFolder,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_problem.isNotEmpty) ...[
                  Text(_problem, style: const TextStyle(fontSize: 16, color: problemColor)),
                  const SizedBox(height: 10),
                  TvRow(
                    key: ValueKey('again $_round'),
                    icon: Icons.refresh,
                    title: 'Try again',
                    autofocus: true,
                    onPressed: _load,
                  ),
                ] else if (entries == null)
                  const LinearProgressIndicator()
                else if (entries.isEmpty)
                  const Text('This folder is empty.', style: TextStyle(fontSize: 16)),
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _key,
                    child: ListView.builder(
                      key: ValueKey(_round),
                      controller: _scroll,
                      itemExtent: _rowHeight,
                      itemCount: entries?.length ?? 0,
                      itemBuilder: (_, i) {
                        final e = entries![i];
                        return TvRow(
                          autofocus: i == _at,
                          onFocused: () => _at = i,
                          icon: !_choosing
                              ? _icon(e)
                              : _chosen.contains(e.path)
                              ? Icons.check_box
                              : Icons.check_box_outline_blank,
                          title: e.name,
                          detail: e.isFolder ? '' : sizeText(e.size),
                          progress: widget.store.progress[e.path]?.fraction,
                          onPressed: () => _open(e),
                        );
                      },
                    ),
                  ),
                ),
                if (holds && entries != null && entries.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _choosing
                          ? 'OK: select    Right: copy, move or delete the selected    Back: stop'
                          : 'OK: open    Right: copy, move, rename, delete',
                      style: const TextStyle(fontSize: 13, color: Colors.white60),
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
