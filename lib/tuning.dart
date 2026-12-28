import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'transfer.dart';

/// What can be set for the player. The place in [names] is saved: add new names only at the end.
enum Tune {
  shape('Picture shape', Icons.aspect_ratio, [
    'Whole picture',
    'Fill the screen',
    'Stretched',
    '16:9',
    '4:3',
    '2.39:1',
    'Original size',
  ]),
  refresh(
    'Match the refresh rate',
    Icons.sync,
    ['Off', 'On'],
    hint:
        'Films move more evenly when the TV shows each frame equally long. Many TVs do this by '
        'themselves: try it only if films stutter. The screen may go black for a moment.',
  ),
  decoder(
    'Video decoder',
    Icons.memory,
    ['Automatic', 'Software'],
    hint:
        'Automatic uses the TV\'s video chip, and software if the chip shows no picture. '
        'Software alone is slow: large videos may stutter.',
  ),
  boost('Louder sound', Icons.volume_up, [
    'Off',
    'A little',
    'Medium',
    'Strong',
  ], hint: 'For quiet videos. Loud parts may sound rough.'),
  passthrough(
    'Surround to the soundbar',
    Icons.speaker_group,
    ['Off', 'On'],
    hint:
        'Sends Dolby and DTS sound on as it is. Only for a soundbar or receiver that can play it: '
        'turn it off if there is no sound. Louder sound and speed do not work with it.',
  ),
  subtitleSize('Subtitle size', Icons.format_size, ['Small', 'Medium', 'Large'], first: 1),
  subtitleColor('Subtitle colour', Icons.palette, ['White', 'Yellow', 'Light blue', 'Grey']),
  subtitleBack('Behind subtitles', Icons.rectangle, ['Nothing', 'Shade', 'Black']),
  subtitlePlace('Subtitle position', Icons.vertical_align_bottom, ['Bottom', 'Higher', 'Top']),
  intros('Skip intros by itself', Icons.skip_next, ['Off', 'On']),
  jump('Jump with left and right', Icons.fast_forward, ['5 s', '10 s', '15 s', '30 s'], first: 1),
  speed('Usual speed', Icons.speed, ['0.5x', '0.75x', 'Normal', '1.25x', '1.5x', '2x'], first: 2);

  const Tune(this.title, this.icon, this.names, {this.first = 0, this.hint = ''});

  final String title, hint;
  final IconData icon;
  final List<String> names;

  /// Before anything is chosen.
  final int first;
}

const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
const maxDelay = 500, delayStep = 50; // ms, of the sound
const jumps = [5, 10, 15, 30];

/// mpv's volume for [Tune.boost]: its scale is cubic, so these are +3, +6 and +9 dB.
const volumes = [100, 112, 126, 141];

const _colors = [Colors.white, Color(0xFFFFEB3B), Color(0xFF81D4FA), Color(0xFFBDBDBD)];
const _backs = [null, Color(0x99000000), Colors.black];

TextStyle subtitleStyle({required int size, required int color, required int back}) => TextStyle(
  fontSize: const [20.0, 26.0, 34.0][size],
  height: 1.25,
  color: _colors[color],
  backgroundColor: _backs[back],
  shadows: back == 0
      ? const [
          Shadow(blurRadius: 3),
          Shadow(offset: Offset(1.5, 1.5), blurRadius: 2),
          Shadow(offset: Offset(-1, -1), blurRadius: 2),
        ]
      : null,
);

/// `+0.15 s`
String delayText(int ms) =>
    ms == 0 ? 'None' : '${ms > 0 ? '+' : '-'}${(ms.abs() / 1000).toStringAsFixed(2)} s';

double? _ratio(int shape) => switch (shape) {
  3 => 16 / 9,
  4 => 4 / 3,
  5 => 2.39,
  _ => null,
};

/// Where the picture goes on the screen, in pixels: left, top, width and height.
List<int> placeVideo(Size screen, Size video, int shape) {
  if (shape == 2) return [0, 0, screen.width.round(), screen.height.round()];
  final height = video.height;
  final width = switch (_ratio(shape)) {
    final ratio? => height * ratio,
    _ => video.width,
  };
  final x = screen.width / width, y = screen.height / height;
  final scale = switch (shape) {
    1 => math.max(x, y),
    6 => math.min(1.0, math.min(x, y)),
    _ => math.min(x, y),
  };
  return [
    ((screen.width - width * scale) / 2).round(),
    ((screen.height - height * scale) / 2).round(),
    (width * scale).round(),
    (height * scale).round(),
  ];
}

/// The same for mpv, when it draws the picture itself.
Map<String, String> mpvShape(int shape) => {
  'panscan': shape == 1 ? '1' : '0',
  'keepaspect': shape == 2 ? 'no' : 'yes',
  'video-aspect-override': _ratio(shape)?.toString() ?? '-1',
  'video-unscaled': shape == 6 ? 'downscale-big' : 'no',
};

/// A way the TV can show pictures.
class ScreenMode {
  const ScreenMode(this.id, this.width, this.height, this.rate);

  final int id, width, height;
  final double rate;
}

/// The mode that shows every frame of a video with [fps] equally long. Null when the TV has none
/// that fits, or already shows it well.
ScreenMode? modeFor(double fps, ScreenMode now, List<ScreenMode> all) {
  if (!fps.isFinite || fps < 10 || fps > 120) return null;
  // How far the rate is from a whole number of times the video's. 0.02% is one frame in minutes
  double off(ScreenMode m) {
    final times = (m.rate / fps).round();
    if (times == 0) return 1;
    final off = (m.rate / fps / times - 1).abs();
    return off < 0.0002 ? 0 : off;
  }

  final fitting = [
    for (final m in all)
      if (m.width == now.width && m.height == now.height && off(m) < 0.002) m,
  ];
  if (fitting.isEmpty) return null;
  fitting.sort((a, b) {
    if (off(a) != off(b)) return off(a).compareTo(off(b));
    // Under 45 a second the buttons would move roughly; far above, the TV works for nothing
    final slow = (a.rate < 45 ? 1 : 0) - (b.rate < 45 ? 1 : 0);
    return slow != 0 ? slow : a.rate.compareTo(b.rate);
  });
  return off(now) <= off(fitting.first) ? null : fitting.first;
}

/// What mpv is asked for the video information.
const factNames = [
  'video-params/w', 'video-params/h', 'video-params/gamma', 'video-format', 'hwdec-current', //
  'container-fps', 'video-bitrate', 'audio-codec-name', 'audio-params/channel-count',
  'audio-params/samplerate', 'audio-out-params/format', 'file-size', 'file-format',
];

/// [read] has mpv's answers to [factNames], empty where it has none.
List<(String, String)> videoFacts(Map<String, String> read) {
  String text(String name) => read[name] ?? '';
  num? number(String name) => switch (num.tryParse(text(name))) {
    final n? when n > 0 => n,
    _ => null,
  };
  String rate(num n) => n.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  final chip = text('hwdec-current');
  final channels = number('audio-params/channel-count')?.toInt();
  return [
    if (number('video-params/w') case final w?) ('Resolution', '$w × ${text('video-params/h')}'),
    if (text('video-format').isNotEmpty) ('Video format', text('video-format').toUpperCase()),
    if (switch (text('video-params/gamma')) {
          'pq' => 'HDR10',
          'hlg' => 'HLG',
          _ => null,
        }
        case final hdr?)
      ('HDR', hdr),
    if (text('video-format').isNotEmpty)
      ('Decoder', chip.isEmpty || chip == 'no' ? 'Software' : 'Video chip'),
    if (number('container-fps') case final fps?) ('Frames per second', rate(fps)),
    if (number('video-bitrate') case final bits?)
      ('Video bitrate', '${(bits / 1000000).toStringAsFixed(1)} Mbit/s'),
    if (text('audio-codec-name').isNotEmpty)
      (
        'Sound',
        [
          text('audio-codec-name').toUpperCase(),
          if (channels != null)
            switch (channels) {
              1 => 'mono',
              2 => 'stereo',
              6 => '5.1',
              8 => '7.1',
              _ => '$channels channels',
            },
          if (number('audio-params/samplerate') case final hz?) '${rate(hz / 1000)} kHz',
        ].join(' · '),
      ),
    if (text('audio-out-params/format').startsWith('spdif'))
      ('Sound output', 'Sent on to the soundbar'),
    if (number('file-size') case final bytes?) ('File size', sizeText(bytes.toInt())),
  ];
}
