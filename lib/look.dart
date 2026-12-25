import 'package:flutter/material.dart';

import 'info.dart';
import 'library.dart';
import 'main.dart';
import 'motion.dart';

/// The upper part of a page: a wide picture that fades into the page, and what it is about.
class Showcase extends StatelessWidget {
  const Showcase({
    super.key,
    required this.name,
    this.info,
    this.facts = const [],
    this.heading = '',
    this.overview,
    this.picture,
    this.top = 74,
    this.cast = false,
  });

  final String name;
  final TitleInfo? info;
  final List<String> facts;
  final String heading;
  final String? overview;
  final ImageProvider? picture;
  final double top;
  final bool cast;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final image = picture ?? (i == null ? null : SavedPicture(i.backdrop));
    final about = overview ?? i?.overview ?? '';
    final text = Text(
      name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 32, height: 1.1, fontWeight: FontWeight.w700),
    );
    return Stack(
      children: [
        Positioned(
          top: 0,
          right: 0,
          width: 680,
          height: 382,
          child: Container(
            foregroundDecoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [background, Color(0x9900050D), Color(0x0000050D)],
                stops: [0, 0.3, 0.7],
              ),
            ),
            child: Container(
              foregroundDecoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xCC00050D), Color(0x0000050D), Color(0x0000050D), background],
                  stops: [0, 0.3, 0.5, 0.98],
                ),
              ),
              child: Dissolve(
                image == null
                    ? null
                    : ResizeImage(image, width: 1280, policy: ResizeImagePolicy.fit),
              ),
            ),
          ),
        ),
        Positioned(
          left: 48,
          top: top,
          width: 440,
          child: Arrive(
            key: ValueKey((name, heading)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 72,
                  width: 300,
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: i == null
                        ? text
                        : Image(
                            key: ValueKey(i.id),
                            image: ResizeImage(
                              SavedPicture(i.logo),
                              width: 600,
                              height: 160,
                              policy: ResizeImagePolicy.fit,
                            ),
                            alignment: Alignment.bottomLeft,
                            frameBuilder: (_, child, frame, _) => frame == null ? text : child,
                            errorBuilder: (_, _, _) => text,
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                Text.rich(
                  TextSpan(
                    children: [
                      if (i != null && i.rating.isNotEmpty)
                        TextSpan(
                          text: 'IMDb ${i.rating}   ',
                          style: const TextStyle(
                            color: Color(0xFFF5C518),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      TextSpan(
                        text: [
                          ...facts.where((f) => f.isNotEmpty),
                          if (i != null && i.genres.isNotEmpty) i.genres.take(3).join(', '),
                        ].join('  ·  '),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                if (heading.isNotEmpty)
                  Text(
                    heading,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                Text(
                  about,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, height: 1.35, color: Colors.white),
                ),
                if (cast && i != null && i.cast.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'With ${i.cast.take(4).join(', ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Year and length, or the number of episodes.
List<String> factsOf(MediaTitle t, TitleInfo? info) => [
  t.year.isNotEmpty ? t.year : info?.year ?? '',
  if (t.isSeries)
    t.videos.length == 1 ? '1 episode' : '${t.videos.length} episodes'
  else
    info?.runtime ?? '',
];

/// A wide picture for the remote. Without a picture it shows the name on a colour.
class Tile extends StatefulWidget {
  const Tile({
    super.key,
    required this.title,
    required this.onPressed,
    this.detail = '',
    this.picture,
    this.logo,
    this.progress,
    this.seen = false,
    this.autofocus = false,
    this.onFocused,
  });

  static const double width = 200, height = 112, withText = 134;

  final String title;

  /// Below the picture.
  final String detail;
  final ImageProvider? picture;
  final ImageProvider? logo;
  final double? progress;
  final bool seen;
  final bool autofocus;
  final VoidCallback onPressed;
  final VoidCallback? onFocused;

  @override
  State<Tile> createState() => _TileState();
}

class _TileState extends State<Tile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final hue = widget.title.codeUnits.fold(0, (a, b) => (a * 31 + b) % 360).toDouble();
    Widget name(Alignment at) => Align(
      alignment: at,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          widget.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: at == Alignment.center ? TextAlign.center : TextAlign.start,
          style: const TextStyle(fontSize: 15, height: 1.15, fontWeight: FontWeight.w700),
        ),
      ),
    );
    final plain = ColoredBox(
      color: HSLColor.fromAHSL(1, hue, 0.35, 0.24).toColor(),
      child: name(Alignment.center),
    );
    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (widget.picture == null)
            plain
          else
            Image(
              image: ResizeImage(widget.picture!, width: 400, policy: ResizeImagePolicy.fit),
              fit: BoxFit.cover,
              frameBuilder: (context, child, frame, atOnce) => atOnce
                  ? child
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        plain,
                        AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: motion(context, 260),
                          child: child,
                        ),
                      ],
                    ),
              errorBuilder: (_, _, _) => plain,
            ),
          if (widget.logo != null) ...[
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xB3000000)],
                  stops: [0.35, 1],
                ),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 10,
              width: 110,
              height: 42,
              child: Image(
                image: ResizeImage(
                  widget.logo!,
                  width: 220,
                  height: 84,
                  policy: ResizeImagePolicy.fit,
                ),
                alignment: Alignment.bottomLeft,
                errorBuilder: (_, _, _) => Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ],
          if (widget.seen)
            const Positioned(
              right: 8,
              top: 8,
              child: Icon(Icons.check_circle, size: 20, color: Colors.white),
            ),
          if (widget.progress != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: LinearProgressIndicator(
                value: widget.progress,
                minHeight: 5,
                backgroundColor: Colors.black54,
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        autofocus: widget.autofocus,
        focusColor: Colors.transparent,
        onFocusChange: (on) {
          setState(() => _focused = on);
          if (on) widget.onFocused?.call();
        },
        onTap: widget.onPressed,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Lit(
              on: _focused,
              builder: (_, light) => Transform.scale(
                scale: 1 + 0.06 * light,
                child: Container(
                  height: Tile.height,
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.white.withValues(alpha: light), width: 3),
                  ),
                  child: picture,
                ),
              ),
            ),
            if (widget.detail.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                widget.detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: _focused ? Colors.white : Colors.white60),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A button for the remote, such as `Play` or a page name.
class Pill extends StatefulWidget {
  const Pill({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.iconOnly = false,
    this.chosen = false,
    this.filled = true,
    this.autofocus = false,
    this.focusNode,
    this.onFocused,
  });

  final FocusNode? focusNode;
  final String label;
  final IconData? icon;

  /// The label is only read aloud.
  final bool iconOnly;
  final bool chosen;
  final bool filled;
  final bool autofocus;
  final VoidCallback onPressed;
  final VoidCallback? onFocused;

  @override
  State<Pill> createState() => _PillState();
}

class _PillState extends State<Pill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        focusColor: Colors.transparent,
        onFocusChange: (on) {
          setState(() => _focused = on);
          if (on) widget.onFocused?.call();
        },
        onTap: widget.onPressed,
        child: Lit(on: _focused, builder: _face),
      ),
    );
  }

  Widget _face(BuildContext context, double light) {
    final strong = widget.filled || widget.chosen;
    final ink = inkOn(light, strong ? Colors.white : Colors.white70);
    return Container(
      height: widget.filled ? 40 : 32,
      padding: EdgeInsets.symmetric(horizontal: widget.filled ? 18 : 14),
      decoration: BoxDecoration(
        color: Color.lerp(
          strong ? const Color(0xFF2A333F) : const Color(0x002A333F),
          Colors.white,
          light,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.icon != null) ...[
            Icon(
              widget.icon,
              size: 20,
              color: ink,
              semanticLabel: widget.iconOnly ? widget.label : null,
            ),
            if (!widget.iconOnly) const SizedBox(width: 8),
          ],
          if (!widget.iconOnly)
            Text(
              widget.label,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
            ),
        ],
      ),
    );
  }
}

/// Left and right stay in the row. Up and down go to the next row, even when it is too short to reach below the current item.
/// Flutter by itself jumps over such a row. The page scrolls when it hears of the focus.
class RowByRow extends ReadingOrderTraversalPolicy {
  RowByRow({this.follow = true, this.chosen, this.bar});

  /// Scrolls the list along with the focus. Not where the screen scrolls by itself.
  final bool follow;

  /// Its row is entered here: coming back to the tabs must not switch to another one.
  final FocusNode? Function()? chosen;

  /// The top bar in its order. Tabs that do not fit are scrolled away, so places say nothing.
  final List<FocusNode> Function()? bar;

  /// Held down, the steps run into each other at an even speed. A single one lands softly.
  static final _since = Stopwatch()..start();

  void _to(FocusNode node, ScrollPositionAlignmentPolicy edge) {
    final held = _since.elapsedMilliseconds < 160;
    _since.reset();
    requestFocusCallback(
      node,
      alignmentPolicy: edge,
      duration: motion(node.context!, held ? 110 : 260),
      curve: held ? Curves.linear : Curves.easeOutCubic,
    );
  }

  @override
  // ignore: must_call_super, it only keeps the history of the moves that this replaces
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final here = currentNode.rect;
    final all = currentNode.nearestScope!.traversalDescendants;
    if (direction == TraversalDirection.left || direction == TraversalDirection.right) {
      final right = direction == TraversalDirection.right;
      final edge = right
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart;
      final line = bar?.call() ?? const <FocusNode>[];
      final at = line.indexOf(currentNode);
      if (at >= 0) {
        final to = at + (right ? 1 : -1);
        if (to >= 0 && to < line.length) _to(line[to], edge);
        return true;
      }
      final beside = [
        for (final n in all)
          if ((n.rect.center.dy - here.center.dy).abs() < 1 &&
              (right ? n.rect.left >= here.right - 1 : n.rect.right <= here.left + 1))
            n,
      ];
      if (beside.isEmpty) return true; // The end of the row, not the next row
      double gap(FocusNode n) => (n.rect.center.dx - here.center.dx).abs();
      _to(beside.reduce((a, b) => gap(b) < gap(a) ? b : a), edge);
      return true;
    }
    final down = direction == TraversalDirection.down;
    final ahead = [
      for (final n in all)
        if (down ? n.rect.top >= here.bottom - 1 : n.rect.bottom <= here.top + 1) n,
    ];
    if (ahead.isEmpty) return true; // Stay: there is nothing further
    double far(FocusNode n) => (n.rect.center.dy - here.center.dy).abs();
    final row = ahead.map(far).reduce((a, b) => a < b ? a : b);
    double aside(FocusNode n) => (n.rect.center.dx - here.center.dx).abs();
    final next = ahead.where((n) => far(n) < row + 1).toList();
    final tab = chosen?.call();
    // From a tab to the first one below, however far right the tab is
    final first = down && tab != null && currentNode == tab;
    final seen = next.where((n) => n.rect.left >= 0).toList();
    final node = next.contains(tab)
        ? tab!
        : first && seen.isNotEmpty
        ? seen.reduce((a, b) => b.rect.left < a.rect.left ? b : a)
        : next.reduce((a, b) => aside(b) < aside(a) ? b : a);
    if (follow) {
      _to(
        node,
        down
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    } else {
      node.requestFocus();
    }
    return true;
  }
}
