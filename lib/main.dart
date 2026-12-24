import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'server.dart';
import 'home.dart';
import 'store.dart';
import 'system.dart';

const background = Color(0xFF00050D);
const accent = Color(0xFF1A98FF);
const problemColor = Color(0xFFFFB4A9);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 40 << 20; // The TV has little memory
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  System.listen();
  final store = await Store.open();
  final config = await store.server();
  runApp(TvApp(store: store, config: config));
}

class TvApp extends StatelessWidget {
  const TvApp({super.key, required this.store, this.config});

  final Store store;
  final ServerConfig? config;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AeroFiles TV',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: const ColorScheme.dark(primary: accent, surface: Color(0xFF1A1F27)),
      scaffoldBackgroundColor: background,
      splashFactory: NoSplash.splashFactory,
    ),
    home: HomeScreen(store: store, server: config == null ? null : Server(config!)),
  );
}

/// Switches screens at once: animations cost frames on slow TVs.
Route<T> cut<T>(Widget screen) => PageRouteBuilder<T>(
  pageBuilder: (_, _, _) => screen,
  transitionDuration: Duration.zero,
  reverseTransitionDuration: Duration.zero,
);

/// A row for the remote: lit up when it has the focus, pressed with OK.
class TvRow extends StatefulWidget {
  const TvRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onPressed,
    this.detail = '',
    this.progress,
    this.autofocus = false,
    this.onFocused,
  });

  final IconData icon;
  final String title;
  final String detail;
  final double? progress;
  final bool autofocus;
  final VoidCallback onPressed;
  final VoidCallback? onFocused;

  @override
  State<TvRow> createState() => _TvRowState();
}

class _TvRowState extends State<TvRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ink = _focused ? Colors.black : Colors.white;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        autofocus: widget.autofocus,
        onTap: widget.onPressed,
        focusColor: Colors.transparent,
        onFocusChange: (on) {
          setState(() => _focused = on);
          if (on) widget.onFocused?.call();
        },
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: _focused ? Colors.white : const Color(0xFF1A1F27),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 22, color: _focused ? Colors.black : accent),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, color: ink),
                ),
              ),
              if (widget.progress != null)
                SizedBox(
                  width: 80,
                  child: LinearProgressIndicator(
                    value: widget.progress,
                    color: accent,
                    backgroundColor: ink.withValues(alpha: 0.2),
                  ),
                ),
              if (widget.detail.isNotEmpty) ...[
                const SizedBox(width: 14),
                Text(
                  widget.detail,
                  style: TextStyle(fontSize: 13, color: ink.withValues(alpha: 0.7)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The edges some TVs cut off stay empty.
const screenEdge = EdgeInsets.symmetric(horizontal: 48, vertical: 27);
