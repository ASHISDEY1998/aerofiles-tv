import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'files.dart';
import 'library.dart';
import 'main.dart';
import 'motion.dart';
import 'player.dart';
import 'server.dart';
import 'store.dart';
import 'system.dart';

/// The pictures of one folder, small.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({super.key, required this.store, required this.files, required this.album});

  final Store store;
  final Files files;
  final Album album;

  @override
  Widget build(BuildContext context) {
    final photos = [
      for (final i in album.items)
        if (isImage(i.name)) i,
    ];
    return Scaffold(
      body: Padding(
        padding: screenEdge,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${album.name} (${album.items.length})', style: const TextStyle(fontSize: 24)),
            const SizedBox(height: 10),
            Expanded(
              child: GridView.builder(
                clipBehavior: Clip.none, // The chosen one grows
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 5,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 4 / 3,
                ),
                itemCount: album.items.length,
                itemBuilder: (context, i) {
                  final item = album.items[i];
                  final photo = isImage(item.name);
                  return _Tile(
                    picture: files.look(item),
                    name: item.title,
                    autofocus: i == 0,
                    onPressed: () => Navigator.push(
                      context,
                      photo
                          ? page<void>(
                              PhotoScreen(
                                files: files,
                                photos: photos,
                                first: photos.indexOf(item),
                              ),
                            )
                          : curtain<void>(
                              PlayerScreen(store: store, files: files, videos: [item], first: item),
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile({
    required this.picture,
    required this.name,
    required this.autofocus,
    required this.onPressed,
  });

  final ImageProvider? picture;
  final String name;
  final bool autofocus;
  final VoidCallback onPressed;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => InkWell(
    autofocus: widget.autofocus,
    focusColor: Colors.transparent,
    onFocusChange: (on) => setState(() => _focused = on),
    onTap: widget.onPressed,
    child: Lit(
      on: _focused,
      builder: (_, light) => Transform.scale(
        scale: 1 + 0.03 * light,
        child: Container(
          color: const Color(0xFF1A1F27),
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: Colors.white.withValues(alpha: light), width: 3),
          ),
          child: widget.picture == null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.play_circle, size: 36, color: accent),
                    Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                )
              : Image(
                  image: ResizeImage(widget.picture!, width: 340),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image, color: Colors.white38),
                ),
        ),
      ),
    ),
  );
}

/// One picture at a time. Left and right turn, OK starts and stops a slideshow.
class PhotoScreen extends StatefulWidget {
  const PhotoScreen({super.key, required this.files, required this.photos, required this.first});

  final Files files;
  final List<Entry> photos;
  final int first;

  @override
  State<PhotoScreen> createState() => _PhotoScreenState();
}

class _PhotoScreenState extends State<PhotoScreen> {
  late int _index = widget.first;
  Timer? _show;

  ImageProvider _photo(int i) => ResizeImage(
    widget.files.picture(widget.photos[i % widget.photos.length].path),
    width: 1920,
    height: 1080,
    policy: ResizeImagePolicy.fit, // A TV cannot show more, and big photos fill its memory
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepareNext();
  }

  void _prepareNext() => precacheImage(_photo(_index + 1), context, onError: (_, _) {}).ignore();

  void _turn(int by) {
    setState(() => _index = (_index + by) % widget.photos.length);
    _prepareNext();
  }

  void _toggleShow() => setState(() {
    if (_show != null) {
      _show!.cancel();
      _show = null;
    } else {
      _show = Timer.periodic(const Duration(seconds: 6), (_) => _turn(1));
    }
    System.stayAwake(_show != null).ignore(); // Or the screensaver comes over the photos
  });

  @override
  void dispose() {
    if (_show != null) System.stayAwake(false).ignore();
    _show?.cancel();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _turn(1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _turn(-1);
    } else if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.mediaPlayPause)) {
      _toggleShow();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: _key,
    child: ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image(
            image: _photo(_index),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                const Center(child: Icon(Icons.broken_image, size: 64, color: Colors.white38)),
          ),
          if (_show == null)
            Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: screenEdge,
                child: Text(
                  '${_index + 1} / ${widget.photos.length}   OK: slideshow',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Colors.white70,
                    decoration: TextDecoration.none,
                    shadows: [Shadow(blurRadius: 4)],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
