import 'package:flutter/material.dart';

import 'browse.dart';
import 'files.dart';
import 'main.dart';
import 'server.dart';
import 'transfer.dart';

/// Every APK file on the TV and on pendrives.
class ApkScreen extends StatefulWidget {
  const ApkScreen({super.key, required this.places});

  final List<LocalFiles> places;

  @override
  State<ApkScreen> createState() => _ApkScreenState();
}

class _ApkScreenState extends State<ApkScreen> {
  final _found = <(LocalFiles, Entry)>[];
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    for (final place in widget.places) {
      await _look(place, place.root, 0);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _look(LocalFiles place, String path, int depth) async {
    if (!mounted || depth > 6 || path == '${place.root}/Android') return;
    final List<Entry> items;
    try {
      items = await place.everything(path);
    } catch (_) {
      return; // Protected
    }
    for (final e in items) {
      if (e.name.startsWith('.')) continue;
      if (e.isFolder) {
        await _look(place, e.path, depth + 1);
      } else if (isApp(e.name) && !e.name.endsWith('.tmp.apk') && mounted) {
        // Those are left over from the TV's own updates
        setState(() => _found.add((place, e)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: screenEdge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Install apps', style: TextStyle(fontSize: 24)),
          const SizedBox(height: 10),
          if (_busy)
            const LinearProgressIndicator()
          else if (_found.isEmpty)
            const Text(
              'No APK files were found. Copy them to a pendrive and plug it into the TV.',
              style: TextStyle(fontSize: 16),
            ),
          Expanded(
            child: ListView.builder(
              itemExtent: 54,
              itemCount: _found.length,
              itemBuilder: (context, i) {
                final (place, apk) = _found[i];
                return TvRow(
                  icon: Icons.android,
                  title: apk.name,
                  detail: '${place.name}  ·  ${sizeText(apk.size)}',
                  autofocus: i == 0,
                  onPressed: () => installApk(context, place, apk),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
