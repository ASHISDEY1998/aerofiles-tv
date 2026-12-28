import 'package:flutter/material.dart';

import 'controls.dart';
import 'dialogs.dart';
import 'main.dart';
import 'store.dart';
import 'tuning.dart';

/// How videos are played, for all of them.
class PlayerSettingsScreen extends StatefulWidget {
  const PlayerSettingsScreen(this.store, {super.key});

  final Store store;

  @override
  State<PlayerSettingsScreen> createState() => _PlayerSettingsScreenState();
}

class _PlayerSettingsScreenState extends State<PlayerSettingsScreen> {
  Store get _store => widget.store;

  Future<T?> _pick<T>(String title, List<(String, T)> all, T now, [String text = '']) => choose<T>(
    context,
    title,
    [
      for (final (name, value) in all)
        (value == now ? Icons.radio_button_checked : Icons.radio_button_off, name, value),
    ],
    text: text,
    focus: all.indexWhere((e) => e.$2 == now).clamp(0, all.length),
  );

  Widget _tune(Tune t, {bool autofocus = false}) => TvRow(
    icon: t.icon,
    title: t.title,
    detail: t.names[_store.tune(t)],
    autofocus: autofocus,
    onPressed: () async {
      final now = _store.tune(t);
      final chosen = t.names.length == 2 && t.hint.isEmpty
          ? 1 - now
          : await _pick(t.title, [for (final (i, n) in t.names.indexed) (n, i)], now, t.hint);
      if (chosen == null) return;
      await _store.setTune(t, chosen);
      if (mounted) setState(() {});
    },
  );

  static const _asInVideo = 'As in the video';

  Widget _language(
    String title,
    IconData icon,
    String now,
    Future<void> Function(String name) save, {
    bool off = false,
  }) => TvRow(
    icon: icon,
    title: title,
    detail: switch (now) {
      '' => _asInVideo,
      'off' => 'Off',
      _ => now,
    },
    onPressed: () async {
      final chosen = await _pick(
        title,
        [(_asInVideo, ''), if (off) ('Off', 'off'), for (final name in languageNames) (name, name)],
        now,
        'Used where a video has it. A choice in the player changes this too.',
      );
      if (chosen == null) return;
      await save(chosen);
      if (mounted) setState(() {});
    },
  );

  Future<void> _delay() async {
    final chosen = await _pick(
      'Sound delay',
      [for (var ms = -maxDelay; ms <= maxDelay; ms += delayStep) (delayText(ms), ms)],
      _store.audioDelay,
      'If lips move after the sound, choose +. If they move before it, choose -.',
    );
    if (chosen == null) return;
    await _store.setAudioDelay(chosen);
    if (mounted) setState(() {});
  }

  static Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
    child: Text(text, style: const TextStyle(fontSize: 14, color: Colors.white70)),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: const EdgeInsets.fromLTRB(48, 27, 48, 27),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Player', style: TextStyle(fontSize: 24)),
          Expanded(
            child: ListView(
              children: [
                _heading('Picture'),
                _tune(Tune.shape, autofocus: true),
                _tune(Tune.refresh),
                _tune(Tune.decoder),
                _heading('Sound'),
                _language(
                  'Sound language',
                  Icons.record_voice_over,
                  _store.soundLanguage,
                  _store.setSoundLanguage,
                ),
                TvRow(
                  icon: Icons.timer,
                  title: 'Sound delay',
                  detail: delayText(_store.audioDelay),
                  onPressed: _delay,
                ),
                _tune(Tune.boost),
                _tune(Tune.passthrough),
                _heading('Subtitles'),
                _language(
                  'Subtitle language',
                  Icons.subtitles,
                  _store.subtitleLanguage,
                  _store.setSubtitleLanguage,
                  off: true,
                ),
                _tune(Tune.subtitleSize),
                _tune(Tune.subtitleColor),
                _tune(Tune.subtitleBack),
                _tune(Tune.subtitlePlace),
                _heading('Playback'),
                _tune(Tune.intros),
                _tune(Tune.jump),
                _tune(Tune.speed),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
