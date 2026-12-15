import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Pip, the couple's bird. Layered CustomPainter, no assets: cobalt body,
/// deep cobalt wings, white face and belly, tangerine beak and feet, black
/// outline (approved design 2026-12-15, shots/pip-v3). Adapted from the
/// ChatGPT pip_bird.dart base: same 200-unit canvas, wing pivot at the
/// shoulder, blink window and bob; recoloured to Nest tokens, with an open
/// two-part beak for hungry/excited and a crown for level milestones.
///
/// Usage: PipBird(size: 220, mood: PipMood.happy, crown: true)
enum PipMood { neutral, happy, sleepy, hungry, excited }

class PipBird extends StatefulWidget {
  const PipBird({
    super.key,
    this.size = 220,
    this.mood = PipMood.happy,
    this.animated = true,
    this.showShadow = true,
    this.crown = false,
  });

  final double size;
  final PipMood mood;
  final bool animated;
  final bool showShadow;

  /// Level accessory. The page decides which level earns it.
  final bool crown;

  @override
  State<PipBird> createState() => _PipBirdState();
}

class _PipBirdState extends State<PipBird> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _moving =>
      widget.animated && !MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant PipBird oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_moving && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!_moving && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: 'Pip the bird, ${widget.mood.name}',
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              painter: _PipPainter(
                phase: _moving ? _controller.value : 0,
                mood: widget.mood,
                showShadow: widget.showShadow,
                crown: widget.crown,
                body: Nest.partnerA(context),
                wing: Nest.cobaltDeep,
                beak: Nest.partnerB(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PipPainter extends CustomPainter {
  const _PipPainter({
    required this.phase,
    required this.mood,
    required this.showShadow,
    required this.crown,
    required this.body,
    required this.wing,
    required this.beak,
  });

  final double phase;
  final PipMood mood;
  final bool showShadow;
  final bool crown;
  final Color body;
  final Color wing;
  final Color beak;

  static const ink = Nest.n900;
  static const face = Nest.n0;

  Paint _fill(Color color) => Paint()..color = color;

  Paint _outline(double width) => Paint()
    ..color = ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _shape(Canvas c, Path p, Color color, {bool outline = true}) {
    c.drawPath(p, _fill(color));
    if (outline) c.drawPath(p, _outline(4.2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height) / 200;
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, (size.height - 200 * s) / 2);
    canvas.scale(s);

    final wave = math.sin(phase * math.pi * 2);
    // Excited hops, sleepy barely breathes, the rest bob.
    final bob = switch (mood) {
      PipMood.excited => -wave.abs() * 7,
      PipMood.sleepy => wave * 1.2,
      PipMood.hungry => wave * 1.4 + 2,
      _ => wave * 2.2,
    };
    // Wings pivot at the shoulder: flap when excited, lift when happy,
    // droop when hungry or sleepy.
    final wingAngle = switch (mood) {
      PipMood.excited => math.sin(phase * math.pi * 4) * 0.55,
      PipMood.happy => wave * 0.16,
      PipMood.hungry || PipMood.sleepy => -0.14,
      PipMood.neutral => wave * 0.05,
    };
    final blinking = phase > 0.46 && phase < 0.51;

    // Ground shadow stays put while the bird moves above it.
    if (showShadow) {
      final lift = mood == PipMood.excited ? wave.abs() : 0.0;
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 186),
          width: 104 - lift * 22,
          height: 12 - lift * 3,
        ),
        _fill(ink.withValues(alpha: 0.13 - lift * 0.05)),
      );
    }
    canvas.translate(0, bob);

    // Tail feathers, behind the body.
    _shape(
      canvas,
      Path()
        ..moveTo(56, 137)
        ..quadraticBezierTo(29, 130, 24, 146)
        ..quadraticBezierTo(39, 157, 60, 151)
        ..close(),
      body,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(59, 146)
        ..quadraticBezierTo(30, 151, 31, 166)
        ..quadraticBezierTo(49, 170, 67, 157)
        ..close(),
      wing,
    );

    // Feet.
    for (final left in [66.0, 107.0]) {
      final foot = Rect.fromLTWH(left, 169, 29, 13);
      canvas.drawOval(foot, _fill(beak));
      canvas.drawOval(foot, _outline(4));
    }

    // Main body, then the white face and belly patch over it.
    _shape(
      canvas,
      Path()
        ..moveTo(100, 25)
        ..cubicTo(139, 25, 160, 54, 160, 101)
        ..cubicTo(160, 146, 136, 174, 100, 174)
        ..cubicTo(64, 174, 40, 146, 40, 101)
        ..cubicTo(40, 54, 61, 25, 100, 25)
        ..close(),
      body,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(100, 57)
        ..cubicTo(132, 57, 147, 78, 147, 116)
        ..cubicTo(147, 146, 128, 163, 100, 163)
        ..cubicTo(72, 163, 53, 146, 53, 116)
        ..cubicTo(53, 78, 68, 57, 100, 57)
        ..close(),
      face,
      outline: false,
    );

    // Head tufts, or the crown sitting where they would be.
    if (crown) {
      _crown(canvas);
    } else {
      _shape(
        canvas,
        Path()
          ..moveTo(83, 31)
          ..cubicTo(77, 13, 83, 5, 94, 2)
          ..cubicTo(97, 14, 94, 25, 89, 32)
          ..close(),
        body,
      );
      _shape(
        canvas,
        Path()
          ..moveTo(99, 28)
          ..cubicTo(103, 12, 114, 8, 123, 11)
          ..cubicTo(121, 24, 112, 31, 103, 34)
          ..close(),
        body,
      );
    }

    // Wings, rotated around the shoulder point.
    _wing(canvas, shoulder: const Offset(65, 116), angle: -wingAngle, flip: 1);
    _wing(canvas, shoulder: const Offset(135, 116), angle: wingAngle, flip: -1);

    // Cheeks: tangerine, soft.
    final cheek = _fill(beak.withValues(alpha: 0.28));
    canvas.drawCircle(const Offset(66, 105), 6.5, cheek);
    canvas.drawCircle(const Offset(134, 105), 6.5, cheek);

    _eyes(canvas, blinking);
    _beak(canvas);
    if (mood == PipMood.sleepy) _sleepZs(canvas);

    canvas.restore();
  }

  void _wing(
    Canvas canvas, {
    required Offset shoulder,
    required double angle,
    required double flip,
  }) {
    canvas.save();
    canvas.translate(shoulder.dx, shoulder.dy);
    canvas.rotate(angle);
    canvas.scale(flip, 1);
    canvas.translate(-65, -116);
    _shape(
      canvas,
      Path()
        ..moveTo(65, 94)
        ..cubicTo(48, 77, 34, 93, 35, 119)
        ..cubicTo(35, 137, 43, 151, 57, 155)
        ..cubicTo(72, 147, 79, 119, 65, 94)
        ..close(),
      wing,
    );
    canvas.restore();
  }

  void _crown(Canvas canvas) {
    canvas.save();
    canvas.translate(100, 26);
    canvas.rotate(-0.1);
    _shape(
      canvas,
      Path()
        ..moveTo(-26, 4)
        ..lineTo(-26, -18)
        ..lineTo(-13, -6)
        ..lineTo(0, -24)
        ..lineTo(13, -6)
        ..lineTo(26, -18)
        ..lineTo(26, 4)
        ..close(),
      beak,
    );
    // Jewels in the two partner colours on white.
    for (final (x, color) in [(-13.0, face), (0.0, body), (13.0, face)]) {
      canvas.drawCircle(Offset(x, -2), 3.4, _fill(color));
    }
    canvas.restore();
  }

  void _eyes(Canvas canvas, bool blinking) {
    // Happy and excited squeeze shut into arcs; sleepy and blinking rest
    // as downward curves; neutral and hungry stay open.
    final arcsUp = mood == PipMood.happy || mood == PipMood.excited;
    final closed = arcsUp || mood == PipMood.sleepy || blinking;
    if (closed) {
      final eye = _outline(3.8);
      for (final left in [73.0, 110.0]) {
        canvas.drawArc(
          Rect.fromLTWH(left, arcsUp ? 80 : 78, 17, 10),
          arcsUp ? math.pi : 0,
          math.pi,
          false,
          eye,
        );
      }
      return;
    }
    final wide = mood == PipMood.hungry;
    for (final left in [75.0, 113.0]) {
      canvas.drawOval(
        Rect.fromLTWH(left, wide ? 74 : 77, wide ? 14 : 12, wide ? 22 : 19),
        _fill(ink),
      );
      canvas.drawCircle(Offset(left + 7, wide ? 79 : 82), 2.4, _fill(face));
    }
  }

  void _beak(Canvas canvas) {
    // Two-part beak. Hungry opens wide and chomps, excited chirps open,
    // the rest rest closed as one diamond.
    final open = switch (mood) {
      PipMood.hungry => 7 + math.sin(phase * math.pi * 4).abs() * 4,
      PipMood.excited => 3 + math.sin(phase * math.pi * 4).abs() * 3,
      _ => 0.0,
    };
    if (open == 0) {
      _shape(
        canvas,
        Path()
          ..moveTo(91, 100)
          ..lineTo(109, 100)
          ..lineTo(100, 113)
          ..close(),
        beak,
      );
      return;
    }
    // Mouth interior behind the gap.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(100, 103 + open / 2),
        width: 15,
        height: open + 6,
      ),
      _fill(Nest.tangerineDeep),
    );
    // Upper half lifts, lower half drops.
    _shape(
      canvas,
      Path()
        ..moveTo(90, 101 - open / 2)
        ..lineTo(110, 101 - open / 2)
        ..lineTo(100, 108 - open / 2)
        ..close(),
      beak,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(92, 102 + open)
        ..lineTo(108, 102 + open)
        ..lineTo(100, 112 + open)
        ..close(),
      beak,
    );
  }

  void _sleepZs(Canvas canvas) {
    // Two z's drifting up and fading, offset so one is always mid-flight.
    for (final (t, x, size) in [
      (phase, 138.0, 15.0),
      ((phase + 0.5) % 1, 152.0, 20.0),
    ]) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'z',
          style: Nest.display(
            size,
            size,
            FontWeight.w800,
            color: ink.withValues(alpha: (1 - t) * 0.55),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(x + t * 8, 62 - t * 30));
    }
  }

  @override
  bool shouldRepaint(_PipPainter old) =>
      phase != old.phase ||
      mood != old.mood ||
      showShadow != old.showShadow ||
      crown != old.crown ||
      body != old.body ||
      wing != old.wing ||
      beak != old.beak;
}
