import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import 'browse.dart';
import 'dialogs.dart';
import 'store.dart';
import 'system.dart';
import 'transfer.dart';

/// Where new versions are published, as for AeroFiles on the phone.
const _releases = 'https://github.com/ASHISDEY1998/aerofiles-tv/releases/download/';
const _feed = 'https://api.github.com/repos/ASHISDEY1998/aerofiles-tv/releases?per_page=15';

/// A version that is newer than this one.
class Update {
  const Update(this.version, this.notes, this.url, this.size, this.sha256, {required this.beta});

  final String version;
  final String notes;
  final String url;
  final int size;
  final String sha256;
  final bool beta;
}

/// Above zero when [a] is newer: 1.0.0-beta.2 < 1.0.0-beta.10 < 1.0.0 < 1.0.1.
int compareVersions(String a, String b) {
  (List<int>, List<String>) read(String v) {
    final clean = v.replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final cut = clean.indexOf('-');
    final core = cut < 0 ? clean : clean.substring(0, cut);
    return (
      [for (final n in core.split('.')) int.tryParse(n) ?? 0],
      cut < 0 ? const [] : clean.substring(cut + 1).split('.'),
    );
  }

  final (x, xBeta) = read(a);
  final (y, yBeta) = read(b);
  for (var i = 0; i < 3; i++) {
    final c = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (c != 0) return c;
  }
  if (xBeta.isEmpty || yBeta.isEmpty) return yBeta.length.sign - xBeta.length.sign;
  for (var i = 0; i < xBeta.length && i < yBeta.length; i++) {
    final m = int.tryParse(xBeta[i]), n = int.tryParse(yBeta[i]);
    final c = m != null && n != null ? m.compareTo(n) : xBeta[i].compareTo(yBeta[i]);
    if (c != 0) return c;
  }
  return xBeta.length.compareTo(yBeta.length);
}

/// The newest of GitHub's [releases] for this TV, or null when [current] is the newest.
Update? newest(List<dynamic> releases, String current, {required String abi, bool beta = false}) {
  Update? best;
  for (final r in releases.whereType<Map<String, dynamic>>()) {
    final version = r['tag_name'];
    if (version is! String || r['draft'] == true) continue;
    if (r['prerelease'] == true && !beta) continue;
    if (compareVersions(version, best?.version ?? current) <= 0) continue;
    for (final a in (r['assets'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final url = a['browser_download_url'], digest = a['digest'];
      // Only from the project itself, and only what can be checked after the download
      if (a['name'] != 'AeroFilesTV-$abi.apk') continue;
      if (url is! String || !url.startsWith(_releases)) continue;
      if (digest is! String || !digest.startsWith('sha256:')) continue;
      best = Update(
        version.replaceFirst(RegExp(r'^[vV]'), ''),
        (r['body'] as String? ?? '').replaceAll(RegExp(r'[#*`]'), '').trim(),
        url,
        a['size'] as int? ?? 0,
        digest.substring(7).toLowerCase(),
        beta: r['prerelease'] == true,
      );
    }
  }
  return best;
}

const _offline = Problem('The internet cannot be reached.');

Future<HttpClientResponse> _get(HttpClient client, String url, Duration patience) async {
  final request = await client.getUrl(Uri.parse(url));
  request.headers.set(HttpHeaders.userAgentHeader, 'AeroFiles-TV');
  return request.close().timeout(patience);
}

Future<Update?> findUpdate(
  String current, {
  required bool beta,
  @visibleForTesting String feed = _feed,
  @visibleForTesting Duration patience = const Duration(seconds: 20),
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final response = await _get(client, feed, patience);
    if (response.statusCode == 404) throw const Problem('No versions have been published yet.');
    if (response.statusCode != 200) throw const Problem('GitHub did not answer. Try again later.');
    final text = await utf8.decodeStream(response).timeout(patience);
    final abi = Abi.current() == Abi.androidArm64 ? 'arm64-v8a' : 'armv7';
    return newest(jsonDecode(text) as List, current, abi: abi, beta: beta);
  } on IOException {
    throw _offline;
  } on TimeoutException {
    throw _offline;
  } finally {
    client.close(force: true);
  }
}

/// Shows what is new, and downloads and installs it on a yes.
Future<void> offerUpdate(BuildContext context, Store store, Update update) async {
  final notes = update.notes.length > 500 ? '${update.notes.substring(0, 500)}…' : update.notes;
  final yes = await choose<bool>(
    context,
    'Version ${update.version} is available',
    [(Icons.download, 'Update now', true), (Icons.schedule, 'Later', false)],
    text: '${update.beta ? 'Beta version, for testing. ' : ''}${sizeText(update.size)}\n\n$notes',
  );
  if (yes != true) return store.setLater(update.version);
  if (!context.mounted) return;
  final apk = File('${Directory.systemTemp.path}/update.apk');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  final done = await runTransfer(context, 'Downloading version ${update.version}', (t) async {
    const patience = Duration(seconds: 30);
    try {
      final response = await _get(client, update.url, patience);
      if (response.statusCode != 200) throw const Problem('The download did not start.');
      await t.save(update.version, update.size, response.timeout(patience), apk);
    } on TimeoutException {
      throw _offline;
    } on SocketException {
      throw _offline;
    }
    final sum = await sha256.bind(apk.openRead()).first;
    if (sum.toString() != update.sha256) {
      throw const Problem('The download was damaged. Nothing was installed. Try again.');
    }
  });
  client.close(force: true);
  if (done && context.mounted) await installFile(context, apk.path, 'Version ${update.version}');
  apk.delete().ignore();
}

/// When the app opens: says nothing unless there is something new.
Future<void> checkQuietly(BuildContext context, Store store) async {
  try {
    final current = (await System.version()).$1;
    final update = await findUpdate(current, beta: store.beta);
    if (update == null || update.version == store.later || !context.mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return; // Not over a video
    await offerUpdate(context, store, update);
  } catch (_) {} // Without internet the app works all the same
}
