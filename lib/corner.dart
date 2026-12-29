import 'dart:async';

import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'home_assistant.dart';
import 'home_panel.dart';
import 'server.dart';
import 'store.dart';
import 'system.dart';

enum _Do { show, camera, button }

/// The camera window over other apps, and the button of the remote that opens it.
Future<void> cornerMenu(BuildContext context, Store store) async {
  if (!await System.cornerAllowed()) {
    if (!context.mounted) return;
    return _ask(
      context,
      'Turn on AeroFiles TV under "Display over other apps", then come back here.',
      System.askCorner,
    );
  }
  final link = await store.home();
  if (link == null) return;
  final home = HomeAssistant(link);
  try {
    final cameras = [
      for (final t in await home.things())
        if (t.id.startsWith('camera.')) t,
    ]..sort((a, b) => compareNames(a.name, b.name));
    if (!context.mounted) return;
    if (cameras.isEmpty) return tell(context, 'Home Assistant has no camera');
    while (true) {
      final now = await System.cornerSettings();
      if (!context.mounted) return;
      final camera = cameras.where((c) => c.id == now.camera).firstOrNull ?? cameras.first;
      if (camera.id != now.camera) await System.setCornerCamera(camera.id);
      if (!context.mounted) return;
      final what = await choose<_Do>(
        context,
        'Camera window and button',
        [
          (Icons.play_arrow, 'Show it now', _Do.show),
          (Icons.videocam, 'Camera: ${cameraName(camera.name)}', _Do.camera),
          (
            Icons.settings_remote,
            'Button: ${now.button == null
                ? 'none'
                : now.on
                ? now.button
                : '${now.button}, not allowed'}',
            _Do.button,
          ),
        ],
        text:
            'Shows the camera in the corner for a minute, in every app. '
            'Pressing the button again closes it.',
      );
      if (what == null || !context.mounted) return;
      switch (what) {
        case _Do.show:
          return System.showCorner(camera.id);
        case _Do.camera:
          final id = await choose<String>(context, 'Which camera?', [
            for (final c in cameras) (Icons.videocam, cameraName(c.name), c.id),
          ], focus: cameras.indexOf(camera));
          if (id != null) await System.setCornerCamera(id);
        case _Do.button:
          if (!now.on) {
            return _ask(
              context,
              'Turn on "AeroFiles TV camera button" under Accessibility, then come back here. '
              'It sees which buttons are pressed, only to recognise yours. It cannot read the '
              'screen, keeps no record and sends nothing.',
              System.askButton,
            );
          }
          await learnButton(context);
      }
      if (!context.mounted) return;
    }
  } catch (e) {
    if (context.mounted) await tell(context, 'It did not work', explain(e));
  } finally {
    home.close();
  }
}

Future<void> _ask(BuildContext context, String text, Future<void> Function() open) async {
  final go = await choose<bool>(context, 'Allow it on the TV first', [
    (Icons.settings, 'Open the TV settings', true),
    (Icons.close, 'Cancel', false),
  ], text: text);
  if (go == true) await open();
}

/// Asks for a press of the button that shall show the camera.
Future<void> learnButton(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var waiting = true;
  String? name;
  unawaited(
    System.learnButton().then((n) {
      if (!waiting || n == null) return;
      name = n;
      navigator.pop();
    }),
  );
  await choose<void>(
    context,
    'Press the button now',
    [(Icons.close, 'Cancel', null)],
    text:
        'Choose one you do not need: it will only show the camera from then on. '
        'Arrows, OK, Back, Home, numbers, play and volume cannot be used.',
  );
  waiting = false;
  await System.stopLearning();
  if (name != null && context.mounted) {
    await tell(
      context,
      'Saved: button $name',
      'Press it in any app to see the camera for a minute.',
    );
  }
}
