import 'package:flutter/material.dart';

/// Quick start, soft landing.
const glide = Cubic(0.16, 1, 0.3, 1);

/// [ms] milliseconds, or none where the TV is set to remove animations.
Duration motion(BuildContext context, int ms) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
    ? Duration.zero
    : Duration(milliseconds: ms);

/// Follows the focus: [builder] gets 0 without it, 1 with it, and what is between on the way.
class Lit extends StatelessWidget {
  const Lit({super.key, required this.on, required this.builder});

  final bool on;
  final Widget Function(BuildContext context, double light) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: on ? 1 : 0),
    duration: motion(context, on ? 140 : 110),
    curve: Curves.easeOut,
    builder: (context, light, _) => builder(context, light),
  );
}

/// Text and icons on something that turns white with the focus.
Color inkOn(double light, [Color rest = Colors.white]) => Color.lerp(rest, Colors.black, light)!;

/// Comes in when it is first shown, or shown with another key. [from] is in logical pixels.
class Arrive extends StatelessWidget {
  const Arrive({super.key, required this.child, this.from = Offset.zero, this.ms = 240});

  final Widget child;
  final Offset from;
  final int ms;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: motion(context, ms),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: from * (1 - t), child: child),
    ),
  );
}

/// Dissolves from one picture to the next once that is loaded, so there is never a gap.
class Dissolve extends StatefulWidget {
  const Dissolve(this.image, {super.key});

  final ImageProvider? image;

  @override
  State<Dissolve> createState() => _DissolveState();
}

class _DissolveState extends State<Dissolve> with SingleTickerProviderStateMixin {
  late final AnimationController _in;
  ImageProvider? _old;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(vsync: this)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed && _old != null) setState(() => _old = null);
      });
  }

  @override
  void didUpdateWidget(Dissolve before) {
    super.didUpdateWidget(before);
    if (before.image == widget.image) return;
    // One that never came up is not worth keeping: the picture before it still shows
    if (_loaded) _old = before.image;
    if (widget.image == null) _old = null;
    _loaded = false;
    _in.value = 0;
  }

  void _start(bool atOnce) {
    if (!mounted || _loaded) return;
    _loaded = true;
    // Known from the page before: it must not flicker while this page comes in
    if (atOnce && _old == null) {
      _in.value = 1;
      return;
    }
    _in.duration = motion(context, 380);
    _in.forward(from: 0);
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  Widget _picture(ImageProvider image, Animation<double> opacity, {bool fresh = false}) => Image(
    key: ValueKey(image),
    image: image,
    fit: BoxFit.cover,
    alignment: Alignment.topCenter,
    opacity: opacity, // Drawn with the picture: no extra layer
    frameBuilder: !fresh
        ? null
        : (_, child, frame, atOnce) {
            if (frame != null && !_loaded) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _start(atOnce));
            }
            return child;
          },
    errorBuilder: (_, _, _) => const SizedBox(),
  );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (_old case final old?) _picture(old, kAlwaysCompleteAnimation),
      if (widget.image case final image?) _picture(image, _in, fresh: true),
    ],
  );
}

/// The next page dissolves over this one. Where both show the same picture, it stays in place.
Route<T> page<T>(Widget screen) => PageRouteBuilder<T>(
  pageBuilder: (_, _, _) => screen,
  transitionDuration: const Duration(milliseconds: 260),
  reverseTransitionDuration: const Duration(milliseconds: 180),
  transitionsBuilder: (context, animation, _, child) => motion(context, 1) == Duration.zero
      ? child
      : FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOut,
            reverseCurve: Curves.easeIn,
          ),
          child: child,
        ),
);

/// To a video. It is drawn behind the app, so this page goes dark instead of the next one
/// coming in.
Route<T> curtain<T>(Widget screen) => PageRouteBuilder<T>(
  pageBuilder: (_, _, _) => screen,
  transitionDuration: const Duration(milliseconds: 260),
  reverseTransitionDuration: const Duration(milliseconds: 220),
  transitionsBuilder: (context, animation, _, child) => Stack(
    fit: StackFit.expand,
    children: [
      AnimatedBuilder(
        animation: animation,
        builder: (_, _) => animation.isCompleted
            ? const SizedBox()
            : ColoredBox(color: Colors.black.withValues(alpha: animation.value)),
      ),
      child,
    ],
  ),
);

/// Stays built until it has left, with what it last showed. [builder] gets how far it is in.
/// The buttons in it cannot be reached any more once it leaves.
class Presence extends StatefulWidget {
  const Presence({super.key, required this.shown, required this.builder, this.atOnce = false});

  final bool shown;

  /// Already there when the page opens.
  final bool atOnce;
  final Widget Function(Animation<double> inside) builder;

  @override
  State<Presence> createState() => _PresenceState();
}

class _PresenceState extends State<Presence> with SingleTickerProviderStateMixin {
  late final AnimationController _in;
  late final CurvedAnimation _eased;
  late var _last = widget.builder;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(vsync: this, value: widget.shown && widget.atOnce ? 1 : 0)
      ..addStatusListener((s) {
        if (s == AnimationStatus.dismissed) setState(() {});
      });
    _eased = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
  }

  void _move() {
    _in.duration = motion(context, 240);
    _in.reverseDuration = motion(context, 160);
    widget.shown ? _in.forward() : _in.reverse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.shown && _in.value == 0) _move();
  }

  @override
  void didUpdateWidget(Presence before) {
    super.didUpdateWidget(before);
    if (widget.shown) _last = widget.builder;
    if (widget.shown != before.shown) _move();
  }

  @override
  void dispose() {
    _eased.dispose();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !widget.shown && _in.isDismissed
      ? const SizedBox.shrink()
      : ExcludeFocus(excluding: !widget.shown, child: _last(_eased));
}
