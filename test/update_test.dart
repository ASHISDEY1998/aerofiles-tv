import 'dart:io';

import 'package:aerofiles_tv/cache.dart';
import 'package:aerofiles_tv/settings.dart';
import 'package:aerofiles_tv/transfer.dart';
import 'package:aerofiles_tv/update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _place = 'https://github.com/ASHISDEY1998/aerofiles-tv/releases/download/';

Map<String, dynamic> _release(
  String tag, {
  bool beta = false,
  bool draft = false,
  String url = _place,
  String? digest = 'sha256:AB12',
}) => {
  'tag_name': tag,
  'prerelease': beta,
  'draft': draft,
  'body': '## New\n- **Faster**',
  'assets': [
    for (final abi in ['armv7', 'arm64-v8a'])
      {
        'name': 'AeroFilesTV-$abi.apk',
        'browser_download_url': '$url$tag/AeroFilesTV-$abi.apk',
        'size': 5,
        'digest': digest,
      },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('versions in order', () {
    const order = [
      '0.9.9',
      '1.0.0-beta.1',
      'v1.0.0-beta.2',
      '1.0.0-beta.10',
      '1.0.0',
      '1.0.1',
      '1.2.0-beta.1',
      '1.10.0',
    ];
    for (var i = 0; i < order.length; i++) {
      for (var j = 0; j < order.length; j++) {
        expect(compareVersions(order[i], order[j]).sign, (i - j).sign, reason: '$i $j');
      }
    }
    expect(compareVersions('1.0.0+5', '1.0.0+9'), 0);
  });

  test('the newest version for this TV', () {
    final all = [
      _release('v1.0.1'),
      _release('v1.3.0-beta.1', beta: true),
      _release('v1.2.0'),
      _release('v2.0.0', draft: true),
    ];
    final update = newest(all, '1.0.0', abi: 'armv7')!;
    expect(update.version, '1.2.0');
    expect(update.url, endsWith('v1.2.0/AeroFilesTV-armv7.apk'));
    expect(update.sha256, 'ab12');
    expect(update.notes, 'New\n- Faster');
    expect(newest(all, '1.0.0', abi: 'arm64-v8a', beta: true)!.version, '1.3.0-beta.1');
    expect(newest(all, '1.2.0', abi: 'armv7'), isNull);
    expect(newest(all, '1.3.0-beta.1', abi: 'armv7'), isNull); // Never back to an older one
  });

  test('a download that cannot be trusted is not offered', () {
    expect(newest([_release('v2.0.0', digest: null)], '1.0.0', abi: 'armv7'), isNull);
    expect(
      newest([_release('v2.0.0', url: 'https://evil.example/')], '1.0.0', abi: 'armv7'),
      isNull,
    );
    expect(
      newest(
        [
          {'tag_name': 'v2.0.0'},
        ],
        '1.0.0',
        abi: 'armv7',
      ),
      isNull,
    );
  });

  test('cleaning the cache leaves folders alone', () async {
    final folder = Directory.systemTemp.createTempSync('cache');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/poster').writeAsBytesSync(List.filled(300, 0));
    File('${folder.path}/engine/keep').createSync(recursive: true);
    final cache = AppCache(folder);
    expect(await cache.size(), 300);
    await cache.clean();
    expect(await cache.size(), 0);
    expect(File('${folder.path}/engine/keep').existsSync(), isTrue);
  });

  test('a download is written whole, and stops on Cancel', () async {
    final folder = Directory.systemTemp.createTempSync('save');
    addTearDown(() => folder.deleteSync(recursive: true));
    final to = File('${folder.path}/a');
    final t = Transfer();
    await t.save(
      'a',
      4,
      Stream.fromIterable([
        [1, 2],
        [3, 4],
      ]),
      to,
    );
    expect(to.readAsBytesSync(), [1, 2, 3, 4]);
    t.cancel();
    await expectLater(t.save('a', 1, Stream.value([1]), to), throwsA(isA<Cancelled>()));
  });

  test('the documents of the app are in it, without Markdown signs', () async {
    for (final f in ['PRIVACY.md', 'TERMS.md', 'THIRD_PARTY_NOTICES.md']) {
      final text = plain(await rootBundle.loadString(f));
      expect(text, isNot(contains('#')), reason: f);
      expect(text.length, greaterThan(500));
    }
    for (final f in [
      'LICENSE',
      'licenses/LGPLv2.1.txt',
      'licenses/LGPLv3.txt',
      'licenses/GPLv3.txt',
    ]) {
      expect(await rootBundle.loadString(f), isNotEmpty);
    }
    expect(plain('# T\n\n## A\n\none\ntwo\n\n- x\n  y\n- z'), 'A\n\none two\n\n• x y\n• z');
  });

  testWidgets('a long text scrolls with the remote', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TextScreen(title: 'T', text: 'line\n' * 200),
      ),
    );
    await tester.pump();
    final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(scroll.controller!.offset, 160);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(scroll.controller!.offset, 0);
  });
}
