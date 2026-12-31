import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The page on which the heart moves: it pops up on the cover and flies to the
/// heart button. Everything is painted above the page and takes no touches.
class HeartStage extends StatefulWidget {
  const HeartStage({super.key, required this.song, required this.child});

  /// The heart stops when this changes.
  final Object song;
  final Widget child;

  static HeartStageState of(BuildContext context) => context.findAncestorStateOfType<HeartStageState>()!;

  @override
  State<HeartStage> createState() => HeartStageState();
}

class HeartStageState extends State<HeartStage> with SingleTickerProviderStateMixin {
  final cover = GlobalKey(), button = GlobalKey();

  /// True while the heart is on its way, so the button fills only when it lands.
  final flying = ValueNotifier(false);
  // Less motion has a scene of its own, which must not be hurried as well.
  late final _run = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve)
    ..addListener(_land)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) setState(() => _scene = null);
    });
  HeartScene? _scene;

  void _land() {
    final s = _scene;
    if (s != null && _run.value * s.length >= HeartScene.landing) flying.value = false;
  }

  /// Adds or takes away the heart at [at], a place on the screen.
  void play(Offset at, {required bool on}) {
    stop();
    final sky = context.findRenderObject() as RenderBox?;
    final c = cover.currentContext?.findRenderObject() as RenderBox?, b = button.currentContext?.findRenderObject() as RenderBox?;
    if (sky == null || c == null || b == null) return;
    final place = c.localToGlobal(Offset.zero, ancestor: sky) & c.size;
    final edge = min(64.0, place.width / 2), p = sky.globalToLocal(at);
    final s = HeartScene(
      on: on,
      calm: MediaQuery.disableAnimationsOf(context),
      cover: place,
      from: Offset(p.dx.clamp(place.left + edge, place.right - edge), p.dy.clamp(place.top + edge, place.bottom - edge)),
      to: b.localToGlobal(b.size.center(Offset.zero), ancestor: sky),
    );
    setState(() => _scene = s);
    flying.value = on && !s.calm;
    _run
      ..duration = Duration(milliseconds: s.length)
      ..forward(from: 0);
  }

  void stop() {
    _run.stop();
    _scene = null;
    flying.value = false;
  }

  @override
  void didUpdateWidget(HeartStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song != widget.song) stop();
  }

  @override
  void dispose() {
    _run.dispose();
    flying.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: widget.child),
        if (_scene != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(child: RepaintBoundary(child: CustomPaint(painter: _HeartPainter(_scene!, _run)))),
            ),
          ),
      ]);
}

/// The player's cover: two quick taps change the favourite, a swipe the song.
class HeartCover extends StatefulWidget {
  const HeartCover({super.key, required this.onTwice, required this.onSwipe, required this.child});

  /// Given the place that was tapped.
  final void Function(Offset at) onTwice;

  /// True for the next song.
  final void Function(bool next) onSwipe;
  final Widget child;

  @override
  State<HeartCover> createState() => _HeartCoverState();
}

class _HeartCoverState extends State<HeartCover> {
  final _since = Stopwatch();
  Offset _at = Offset.zero;

  void _twice() {
    // However many quick taps follow, they count once.
    final again = _since.isRunning && _since.elapsedMilliseconds < 650;
    _since
      ..reset()
      ..start();
    if (!again) widget.onTwice(_at);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: HeartStage.of(context).cover,
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: (d) => _at = d.globalPosition,
        onDoubleTap: _twice,
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v.abs() > 250) widget.onSwipe(v < 0);
        },
        child: widget.child,
      );
}

/// The heart beside the title. It fills when the flying heart lands.
class HeartButton extends StatefulWidget {
  const HeartButton({super.key, required this.on, required this.onPressed});
  final bool on;
  final VoidCallback onPressed;

  @override
  State<HeartButton> createState() => _HeartButtonState();
}

class _HeartButtonState extends State<HeartButton> with SingleTickerProviderStateMixin {
  late final _bump = AnimationController(vsync: this, duration: const Duration(milliseconds: 300), value: 1);
  late final _size = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: .7, end: 1.28), weight: 45),
    TweenSequenceItem(tween: Tween(begin: 1.28, end: 1.0), weight: 55),
  ]).animate(CurvedAnimation(parent: _bump, curve: Curves.easeOut));
  late final HeartStageState _stage;

  @override
  void initState() {
    super.initState();
    _stage = HeartStage.of(context);
    _stage.flying.addListener(_landed);
  }

  void _landed() {
    if (!mounted) return;
    setState(() {});
    if (!_stage.flying.value && widget.on) _jump();
  }

  void _jump() {
    if (!MediaQuery.disableAnimationsOf(context)) _bump.forward(from: 0);
  }

  @override
  void didUpdateWidget(HeartButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.on != widget.on && !_stage.flying.value) _jump();
  }

  @override
  void dispose() {
    _stage.flying.removeListener(_landed);
    _bump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(
        scale: _size,
        child: IconButton(
          key: _stage.button,
          isSelected: widget.on && !_stage.flying.value,
          tooltip: widget.on ? 'Remove from favourites' : 'Add to favourites',
          icon: const Icon(Icons.favorite_border_rounded, size: 28),
          selectedIcon: const Icon(Icons.favorite_rounded, size: 28),
          onPressed: widget.onPressed,
        ),
      );
}

/// One heart, from the tap to its end. Times are in milliseconds.
@immutable
class HeartScene {
  const HeartScene({required this.on, required this.calm, required this.cover, required this.from, required this.to});
  final bool on;

  /// For people who switched animations off: the heart shows and fades, in place.
  final bool calm;
  final Rect cover;
  final Offset from, to;

  static const landing = 890;
  int get length => calm ? 900 : on ? 940 : 780;
}

/// The value at [t] on a line through [points], each a time and a value.
double along(double t, List<(double, double)> points) {
  if (t <= points.first.$1) return points.first.$2;
  for (var i = 1; i < points.length; i++) {
    final (a, x) = points[i - 1];
    final (b, y) = points[i];
    if (t <= b) return x + (y - x) * (t - a) / (b - a);
  }
  return points.last.$2;
}

class _HeartPainter extends CustomPainter {
  _HeartPainter(this.scene, this.time) : super(repaint: time);
  final HeartScene scene;
  final Animation<double> time;

  static const _size = 112 / 24;

  /// The shape of the heart button, on a field of 24 by 24.
  static final _whole = Path()
    ..moveTo(13.35, 20.13)
    ..relativeCubicTo(-.76, .69, -1.93, .69, -2.69, -.01)
    ..relativeLineTo(-.11, -.1)
    ..cubicTo(5.3, 15.27, 1.87, 12.16, 2, 8.28)
    ..relativeCubicTo(.06, -1.7, .93, -3.33, 2.34, -4.29)
    ..relativeCubicTo(2.64, -1.8, 5.9, -.96, 7.66, 1.1)
    ..relativeCubicTo(1.76, -2.06, 5.02, -2.91, 7.66, -1.1)
    ..relativeCubicTo(1.41, .96, 2.28, 2.59, 2.34, 4.29)
    ..relativeCubicTo(.14, 3.88, -3.3, 6.99, -8.55, 11.76)
    ..close();

  static Path _half(double side) => Path.combine(
        PathOperation.intersect,
        _whole,
        Path()
          ..addPolygon([
            Offset(side, 0),
            for (final (x, y) in const [(12.0, 0.0), (12.0, 7.2), (10.3, 10.6), (13.4, 13.9), (11.5, 17.3), (12.0, 24.0)]) Offset(x, y),
            Offset(side, 24),
          ], true),
      );
  static final _left = _half(0), _right = _half(24);

  void _heart(Canvas canvas, Path path, Offset at, double scale, double degrees, double opacity) {
    if (opacity <= 0) return;
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(degrees * pi / 180)
      ..scale(scale * _size)
      ..translate(-12, -12)
      ..drawPath(
        path.shift(const Offset(0, 1.3)),
        Paint()
          ..color = Colors.black.withValues(alpha: .4 * opacity)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.7),
      )
      ..drawPath(path, Paint()..color = Colors.white.withValues(alpha: opacity))
      ..restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = scene, t = time.value * s.length, from = s.from;
    // The cover stays dark until the heart has left, or it would be lost on a white one.
    final dim = s.calm
        ? along(t, const [(0, 0), (180, .5), (630, .5), (900, 0)])
        : s.on
            ? along(t, const [(0, 0), (120, .5), (760, .5), (940, 0)])
            : along(t, const [(0, 0), (70, .46), (560, .46), (780, 0)]);
    final cover = RRect.fromRectAndRadius(s.cover, const Radius.circular(10));
    canvas.drawRRect(cover, Paint()..color = Colors.black.withValues(alpha: dim));

    if (s.calm) {
      final seen = along(t, const [(0, 0), (180, 1), (630, 1), (900, 0)]);
      if (s.on) return _heart(canvas, _whole, from, 1, 0, seen);
      for (final (path, d) in [(_left, -1), (_right, 1)]) {
        _heart(canvas, path, from + Offset(d * 7, 0), 1, d * 6, seen);
      }
      return;
    }
    if (!s.on) {
      // Whole for a moment, then it cracks, holds, and falls away.
      final p = (t / 740).clamp(0.0, 1.0);
      final fall = const Cubic(.5, 0, .8, .6).transform(along(p, const [(.45, 0), (1, 1)]));
      final dx = p < .45 ? along(p, const [(.05, 0), (.14, 8), (.45, 13)]) : 13 + 21 * fall;
      final dy = p < .45 ? along(p, const [(.14, 0), (.45, -3)]) : -3 + 69 * fall;
      final turn = p < .45 ? along(p, const [(.05, 0), (.14, 7), (.45, 10)]) : 10 + 22 * fall;
      final seen = p < .45 ? along(p, const [(0, 0), (.05, 1)]) : 1 - fall;
      for (final (path, d) in [(_left, -1), (_right, 1)]) {
        _heart(canvas, path, from + Offset(d * dx, dy), 1 - .1 * fall, d * turn, seen);
      }
      return;
    }

    // Small sound bars fly out, inside the cover.
    if (t > 90 && t < 550) {
      final p = const Cubic(.2, .7, .3, 1).transform((t - 90) / 460);
      final far = along(p, const [(0, 34), (.4, 70), (1, 98)]);
      final tall = along(p, const [(0, .2), (.4, 1), (1, .1)]);
      final paint = Paint()..color = Colors.white.withValues(alpha: along(p, const [(0, 0), (.4, 1), (1, 0)]));
      canvas
        ..save()
        ..clipRRect(cover)
        ..translate(from.dx, from.dy);
      for (var i = 0; i < 10; i++) {
        final long = const [16, 26, 20, 30, 22][i % 5] * tall;
        canvas
          ..drawRRect(
            RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, -far), width: 7, height: long), const Radius.circular(3.5)),
            paint,
          )
          ..rotate(pi / 5);
      }
      canvas.restore();
    }
    if (t < 490) {
      final p = Curves.easeOut.transform((t / 320).clamp(0, 1));
      _heart(
        canvas,
        _whole,
        from,
        along(p, const [(0, .2), (.5, 1.16), (.76, .95), (1, 1)]),
        along(p, const [(0, -14), (.5, -6), (.76, 2), (1, 0)]),
        along(p, const [(0, 0), (.5, 1)]),
      );
    } else if (t < HeartScene.landing) {
      final p = const Cubic(.5, 0, .4, 1).transform((t - 490) / 400);
      final way = s.to - from;
      _heart(
        canvas,
        _whole,
        from +
            Offset(
              way.dx * along(p, const [(.2, 0), (.6, .45), (1, 1)]),
              along(p, [(0, 0), (.2, -8), (.6, way.dy * .35), (1, way.dy)]),
            ),
        along(p, const [(0, 1), (.2, 1.06), (.6, .62), (1, .25)]),
        along(p, const [(.2, 0), (.6, 8), (1, 0)]),
        1,
      );
    }
  }

  @override
  bool shouldRepaint(_HeartPainter oldDelegate) => oldDelegate.scene != scene;
}

/// A light buzz as the heart comes or goes.
void feel(bool on) => (on ? HapticFeedback.lightImpact() : HapticFeedback.selectionClick()).ignore();
