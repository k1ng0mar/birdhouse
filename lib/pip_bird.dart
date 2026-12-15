import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Pip, the couple's bird. Layered CustomPainter, no assets, matched to
/// Umar's character sheets (2026-12-15) in Nest tokens: cobalt body, white
/// face and belly, tangerine beak and feet, near-black outline. Citron
/// stays the streak's, so the crown and level-up rays are tangerine.
///
/// He never starves and nothing here punishes: hungry asks, sick is a
/// visual state only, sad waits by the door.
///
/// Usage: PipBird(size: 220, mood: PipMood.happy, accessory: PipAccessory.crown)
enum PipMood {
  idle,
  happy,
  excited,
  sad,
  sleepy,
  surprised,
  angry,
  blushing,
  hungry,
  full,
  sick,
  levelUp,
}

extension PipMoodLabel on PipMood {
  String get label => switch (this) {
    PipMood.levelUp => 'Level up',
    _ => name[0].toUpperCase() + name.substring(1),
  };
}

/// Painter layers worn over (backpack: behind) the body. One at a time;
/// the level-up mood always wears its crown on top of any of these
/// except the hat, which the crown replaces.
enum PipAccessory { none, crown, scarf, hat, glasses, backpack }

extension PipAccessoryLabel on PipAccessory {
  String get label => name[0].toUpperCase() + name.substring(1);
}

/// Motion loops. Blink rides along in every loop when the eyes are open.
/// Null on [PipBird.animation] derives the loop from the mood.
enum PipAnimation { idleFloat, hop, flap, sleep, happyBounce }

extension PipAnimationLabel on PipAnimation {
  String get label => switch (this) {
    PipAnimation.idleFloat => 'Idle float',
    PipAnimation.happyBounce => 'Happy bounce',
    _ => name[0].toUpperCase() + name.substring(1),
  };
}

class PipBird extends StatefulWidget {
  const PipBird({
    super.key,
    this.size = 220,
    this.mood = PipMood.happy,
    this.accessory = PipAccessory.none,
    this.animation,
    this.animated = true,
    this.showShadow = true,
  });

  final double size;
  final PipMood mood;
  final PipAccessory accessory;

  /// Null derives from [mood]: sleepy sleeps, excited flaps, happy
  /// bounces, the rest float and breathe.
  final PipAnimation? animation;
  final bool animated;
  final bool showShadow;

  @override
  State<PipBird> createState() => _PipBirdState();
}

class _PipBirdState extends State<PipBird> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _moving =>
      widget.animated && !MediaQuery.disableAnimationsOf(context);

  PipAnimation get _effectiveAnimation =>
      widget.animation ??
      switch (widget.mood) {
        PipMood.sleepy => PipAnimation.sleep,
        PipMood.excited || PipMood.levelUp => PipAnimation.flap,
        PipMood.happy ||
        PipMood.full ||
        PipMood.blushing => PipAnimation.happyBounce,
        _ => PipAnimation.idleFloat,
      };

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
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
    final body = Nest.partnerA(context);
    return Semantics(
      image: true,
      label: 'Pip the bird, ${widget.mood.label.toLowerCase()}',
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              painter: _PipPainter(
                phase: _moving ? _controller.value : 0.18,
                mood: widget.mood,
                accessory: widget.accessory,
                animation: _effectiveAnimation,
                showShadow: widget.showShadow,
                body: body,
                wing: Color.lerp(body, Nest.cobaltDeep, 0.28)!,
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
    required this.accessory,
    required this.animation,
    required this.showShadow,
    required this.body,
    required this.wing,
    required this.beak,
  });

  final double phase;
  final PipMood mood;
  final PipAccessory accessory;
  final PipAnimation animation;
  final bool showShadow;
  final Color body;
  final Color wing;
  final Color beak;

  static const ink = Nest.n900;
  static const face = Nest.n0;

  // Sick drains toward grey. Visual only, never a punishment state.
  Color get _body =>
      mood == PipMood.sick ? Color.lerp(body, Nest.n400, 0.4)! : body;
  Color get _wing =>
      mood == PipMood.sick ? Color.lerp(wing, Nest.n400, 0.4)! : wing;

  Paint _fill(Color color) => Paint()..color = color;

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _shape(Canvas c, Path p, Color color, {bool outline = true}) {
    c.drawPath(p, _fill(color));
    if (outline) c.drawPath(p, _stroke(ink, 4.2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height) / 200;
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, (size.height - 200 * s) / 2);
    canvas.scale(s);

    final wave = math.sin(phase * math.pi * 2);
    final bounce = math.sin(phase * math.pi * 2).abs();
    // Motion per loop; sad, sick and sleepy sit lower and heavier.
    final droop = switch (mood) {
      PipMood.sad || PipMood.sick => 5.0,
      PipMood.sleepy => 3.0,
      _ => 0.0,
    };
    final (bob, lift) = switch (animation) {
      PipAnimation.idleFloat => (wave * 2.4 + droop, 0.0),
      PipAnimation.hop => (-bounce * 15 + droop, bounce),
      PipAnimation.flap => (-bounce * 10 - 2 + droop, bounce),
      PipAnimation.sleep => (wave * 1.1 + droop, 0.0),
      PipAnimation.happyBounce => (-bounce * 7 + droop, bounce),
    };
    // Breathe and squash around the feet so the ground stays planted.
    final breathe = animation == PipAnimation.sleep
        ? wave * 0.022
        : wave * 0.012;
    final squash = switch (mood) {
      PipMood.sad || PipMood.sleepy || PipMood.sick => 0.05,
      PipMood.full => 0.03,
      _ => 0.0,
    };
    final stretch =
        animation == PipAnimation.hop || animation == PipAnimation.happyBounce
        ? bounce * 0.03
        : 0.0;
    final scaleY = 1 - squash + breathe + stretch;
    final scaleX = 1 + squash * 0.7 - breathe * 0.6 - stretch * 0.5;

    // Wings pivot at the shoulder. Mood sets the resting pose, the loop
    // adds flap, hop lift or bounce lift on top.
    final wingRest = switch (mood) {
      PipMood.sad || PipMood.sleepy || PipMood.sick || PipMood.hungry => -0.16,
      PipMood.surprised || PipMood.angry => 0.26,
      PipMood.excited || PipMood.levelUp => 0.16,
      _ => 0.0,
    };
    final wingAngle =
        wingRest +
        switch (animation) {
          PipAnimation.flap => math.sin(phase * math.pi * 4) * 0.36,
          PipAnimation.hop => bounce * 0.24,
          PipAnimation.happyBounce => bounce * 0.16,
          PipAnimation.sleep => wave * 0.02,
          PipAnimation.idleFloat => wave * 0.06,
        };
    final blinking = phase > 0.46 && phase < 0.51;

    if (mood == PipMood.levelUp) _levelRays(canvas);

    // Ground shadow stays put and shrinks as he leaves it.
    if (showShadow) {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 188),
          width: 108 - lift * 26,
          height: 12 - lift * 3.5,
        ),
        _fill(ink.withValues(alpha: 0.13 - lift * 0.05)),
      );
    }

    canvas.translate(0, bob);
    canvas.translate(100, 178);
    canvas.scale(scaleX, scaleY);
    // A slight whole-body tilt sells sad, sleepy and surprised.
    canvas.rotate(switch (mood) {
      PipMood.sad => 0.055,
      PipMood.sleepy || PipMood.sick => -0.04,
      PipMood.surprised => -0.03,
      _ => 0.0,
    });
    canvas.translate(-100, -178);

    _tail(canvas);
    if (accessory == PipAccessory.backpack) _backpack(canvas);
    _feet(canvas);
    _bodyShape(canvas);
    _belly(canvas);
    if (accessory == PipAccessory.backpack) _backpackStrap(canvas);
    if (accessory == PipAccessory.scarf) _scarfBand(canvas);
    if (accessory != PipAccessory.crown &&
        accessory != PipAccessory.hat &&
        mood != PipMood.levelUp &&
        mood != PipMood.sick) {
      _tufts(canvas);
    }

    // Wings over the body sides, scarf tail over the right wing.
    _wingShape(
      canvas,
      shoulder: const Offset(60, 112),
      angle: wingAngle,
      flip: 1,
    );
    _wingShape(
      canvas,
      shoulder: const Offset(140, 112),
      angle: -wingAngle,
      flip: -1,
    );
    if (accessory == PipAccessory.scarf) _scarfTail(canvas);

    _cheeks(canvas);
    _eyes(canvas, blinking);
    _beakShape(canvas);
    if (accessory == PipAccessory.glasses) _glasses(canvas);
    if (mood == PipMood.sick) _icePack(canvas);
    if (accessory == PipAccessory.hat && mood != PipMood.levelUp) {
      _hat(canvas);
    }
    if (accessory == PipAccessory.crown || mood == PipMood.levelUp) {
      _crown(canvas);
    }
    _symbols(canvas);

    canvas.restore();
  }

  void _tail(Canvas canvas) {
    // Three feathers fanning out behind the left side, as on the sheets.
    for (final (angle, color) in [
      (-0.5, _wing),
      (-0.15, _body),
      (0.22, _wing),
    ]) {
      canvas.save();
      canvas.translate(46, 148);
      canvas.rotate(angle);
      _shape(
        canvas,
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(-28, -7, -33, 3)
          ..quadraticBezierTo(-21, 12, 2, 9)
          ..close(),
        color,
      );
      canvas.restore();
    }
  }

  void _feet(Canvas canvas) {
    for (final left in [60.0, 108.0]) {
      final foot = Rect.fromLTWH(left, 170, 32, 13);
      canvas.drawOval(foot, _fill(beak));
      canvas.drawOval(foot, _stroke(ink, 4));
    }
  }

  void _bodyShape(Canvas canvas) {
    _shape(
      canvas,
      Path()
        ..moveTo(100, 32)
        ..cubicTo(142, 32, 168, 62, 168, 106)
        ..cubicTo(168, 150, 138, 176, 100, 176)
        ..cubicTo(62, 176, 32, 150, 32, 106)
        ..cubicTo(32, 62, 58, 32, 100, 32)
        ..close(),
      _body,
    );
  }

  void _belly(Canvas canvas) {
    // White face and belly in one patch; full swells it a little.
    canvas.save();
    if (mood == PipMood.full) {
      canvas.translate(100, 128);
      canvas.scale(1.09, 1.05);
      canvas.translate(-100, -128);
    }
    _shape(
      canvas,
      Path()
        ..moveTo(100, 58)
        ..cubicTo(132, 58, 152, 80, 152, 117)
        ..cubicTo(152, 149, 130, 167, 100, 167)
        ..cubicTo(70, 167, 48, 149, 48, 117)
        ..cubicTo(48, 80, 68, 58, 100, 58)
        ..close(),
      face,
      outline: false,
    );
    canvas.restore();
  }

  void _tufts(Canvas canvas) {
    _shape(
      canvas,
      Path()
        ..moveTo(84, 34)
        ..cubicTo(73, 16, 77, 5, 92, 1)
        ..cubicTo(97, 13, 95, 26, 90, 36)
        ..close(),
      _body,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(98, 30)
        ..cubicTo(100, 13, 110, 5, 123, 8)
        ..cubicTo(121, 22, 112, 31, 104, 34)
        ..close(),
      _body,
    );
  }

  void _wingShape(
    Canvas canvas, {
    required Offset shoulder,
    required double angle,
    required double flip,
  }) {
    canvas.save();
    canvas.translate(shoulder.dx, shoulder.dy);
    canvas.rotate(angle);
    canvas.scale(flip, 1);
    canvas.translate(-60, -112);
    _shape(
      canvas,
      Path()
        ..moveTo(60, 94)
        ..cubicTo(42, 88, 29, 106, 33, 131)
        ..cubicTo(36, 150, 45, 159, 55, 156)
        ..cubicTo(66, 142, 68, 110, 60, 94)
        ..close(),
      _wing,
    );
    // One feather line inside the wing.
    canvas.drawPath(
      Path()
        ..moveTo(55, 106)
        ..quadraticBezierTo(44, 124, 48, 144),
      _stroke(ink.withValues(alpha: 0.35), 3),
    );
    canvas.restore();
  }

  void _cheeks(Canvas canvas) {
    final (radius, alpha) = switch (mood) {
      PipMood.blushing => (10.5, 0.5),
      PipMood.happy ||
      PipMood.full ||
      PipMood.excited ||
      PipMood.levelUp => (7.5, 0.34),
      PipMood.sick || PipMood.sad => (6.0, 0.12),
      _ => (6.5, 0.22),
    };
    final cheek = _fill(beak.withValues(alpha: alpha));
    canvas.drawCircle(const Offset(68, 107), radius, cheek);
    canvas.drawCircle(const Offset(132, 107), radius, cheek);
  }

  void _eyes(Canvas canvas, bool blinking) {
    const centers = [78.0, 122.0];
    final arcsUp = switch (mood) {
      PipMood.happy ||
      PipMood.excited ||
      PipMood.blushing ||
      PipMood.full ||
      PipMood.levelUp => true,
      _ => false,
    };
    if (arcsUp || mood == PipMood.sleepy || blinking) {
      final eye = _stroke(ink, 4.2);
      for (final cx in centers) {
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, 90), width: 19, height: 13),
          arcsUp ? math.pi : 0,
          math.pi,
          false,
          eye,
        );
      }
      return;
    }
    switch (mood) {
      case PipMood.sad:
        // Downward arcs under brows slanted up toward the middle.
        for (final (cx, dir) in [(78.0, 1.0), (122.0, -1.0)]) {
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 92), width: 18, height: 12),
            0,
            math.pi,
            false,
            _stroke(ink, 4),
          );
          canvas.drawLine(
            Offset(cx - 9 * dir, 78),
            Offset(cx + 7 * dir, 71),
            _stroke(ink, 3.6),
          );
        }
      case PipMood.sick:
        // Half-lidded: a droopy lid line over a low pupil.
        for (final cx in centers) {
          canvas.drawOval(
            Rect.fromCenter(center: Offset(cx, 92), width: 13, height: 10),
            _fill(ink),
          );
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 84), width: 21, height: 11),
            0,
            math.pi,
            false,
            _stroke(ink, 4),
          );
        }
      case PipMood.angry:
        // Brows diving toward the middle over wedged eyes.
        for (final (cx, dir) in [(78.0, 1.0), (122.0, -1.0)]) {
          canvas.drawLine(
            Offset(cx - 11 * dir, 72),
            Offset(cx + 10 * dir, 84),
            _stroke(ink, 5),
          );
          canvas.drawOval(
            Rect.fromCenter(center: Offset(cx, 93), width: 12, height: 15),
            _fill(ink),
          );
          canvas.drawCircle(Offset(cx + 2 * dir, 89), 2.2, _fill(face));
        }
      case PipMood.surprised:
        // Wide white eyes, small pupils, raised brows.
        for (final cx in centers) {
          final eye = Rect.fromCenter(
            center: Offset(cx, 88),
            width: 20,
            height: 24,
          );
          canvas.drawOval(eye, _fill(face));
          canvas.drawOval(eye, _stroke(ink, 3.4));
          canvas.drawCircle(Offset(cx, 86), 4.2, _fill(ink));
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 72), width: 18, height: 10),
            math.pi,
            math.pi,
            false,
            _stroke(ink, 3.4),
          );
        }
      default:
        // Idle and hungry: open ovals. Hungry looks up at the seed.
        final hungry = mood == PipMood.hungry;
        for (final cx in centers) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, hungry ? 86 : 88),
              width: hungry ? 15 : 13,
              height: hungry ? 23 : 20,
            ),
            _fill(ink),
          );
          canvas.drawCircle(Offset(cx + 3, hungry ? 79 : 82), 2.6, _fill(face));
        }
    }
  }

  void _beakShape(Canvas canvas) {
    switch (mood) {
      case PipMood.hungry || PipMood.excited:
        // Two-part beak, chomping. Hungry opens wider.
        final base = mood == PipMood.hungry ? 8.0 : 4.0;
        final open = base + math.sin(phase * math.pi * 4).abs() * 4;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(100, 104 + open / 2),
            width: 16,
            height: open + 7,
          ),
          _fill(Nest.tangerineDeep),
        );
        _shape(
          canvas,
          Path()
            ..moveTo(89, 101 - open / 2)
            ..quadraticBezierTo(100, 94 - open / 2, 111, 101 - open / 2)
            ..quadraticBezierTo(100, 108 - open / 2, 89, 101 - open / 2)
            ..close(),
          beak,
        );
        _shape(
          canvas,
          Path()
            ..moveTo(91, 103 + open)
            ..lineTo(109, 103 + open)
            ..quadraticBezierTo(100, 114 + open, 91, 103 + open)
            ..close(),
          beak,
        );
      case PipMood.surprised:
        // Small round "o".
        final mouth = Rect.fromCenter(
          center: const Offset(100, 109),
          width: 14,
          height: 17,
        );
        canvas.drawOval(mouth, _fill(Nest.tangerineDeep));
        canvas.drawOval(mouth, _stroke(ink, 3.6));
      case PipMood.sad || PipMood.sick || PipMood.sleepy:
        // Small, low, quiet beak.
        _shape(
          canvas,
          Path()
            ..moveTo(91, 104)
            ..quadraticBezierTo(100, 99, 109, 104)
            ..quadraticBezierTo(100, 112, 91, 104)
            ..close(),
          beak,
        );
      case PipMood.angry:
        _shape(
          canvas,
          Path()
            ..moveTo(88, 102)
            ..lineTo(112, 102)
            ..quadraticBezierTo(100, 113, 88, 102)
            ..close(),
          beak,
        );
      default:
        // Resting diamond beak.
        _shape(
          canvas,
          Path()
            ..moveTo(88, 100)
            ..quadraticBezierTo(100, 93, 112, 100)
            ..quadraticBezierTo(105, 113, 100, 114)
            ..quadraticBezierTo(95, 113, 88, 100)
            ..close(),
          beak,
        );
    }
  }

  // --- Accessories -------------------------------------------------------

  void _crown(Canvas canvas) {
    canvas.save();
    canvas.translate(100, 34);
    canvas.rotate(-0.08);
    _shape(
      canvas,
      Path()
        ..moveTo(-32, 6)
        ..lineTo(-32, -20)
        ..lineTo(-15, -7)
        ..lineTo(0, -29)
        ..lineTo(15, -7)
        ..lineTo(32, -20)
        ..lineTo(32, 6)
        ..quadraticBezierTo(0, 13, -32, 6)
        ..close(),
      beak,
    );
    for (final (x, color) in [(-15.0, face), (0.0, body), (15.0, face)]) {
      canvas.drawCircle(Offset(x, -1), 3.4, _fill(color));
    }
    canvas.restore();
  }

  void _scarfBand(Canvas canvas) {
    _shape(
      canvas,
      Path()
        ..moveTo(50, 117)
        ..quadraticBezierTo(100, 137, 150, 117)
        ..lineTo(150, 138)
        ..quadraticBezierTo(100, 158, 50, 138)
        ..close(),
      beak,
    );
  }

  void _scarfTail(Canvas canvas) {
    _shape(
      canvas,
      Path()
        ..moveTo(116, 134)
        ..lineTo(144, 134)
        ..lineTo(142, 164)
        ..lineTo(118, 164)
        ..close(),
      beak,
    );
    for (final x in [123.0, 130.0, 137.0]) {
      canvas.drawLine(Offset(x, 164), Offset(x, 173), _stroke(ink, 3.2));
    }
  }

  void _hat(Canvas canvas) {
    // Cap worn at a tilt: cobalt dome, white panel, deep brim.
    canvas.save();
    canvas.translate(98, 40);
    canvas.rotate(-0.14);
    _shape(
      canvas,
      Path()
        ..moveTo(-44, 8)
        ..cubicTo(-42, -22, -18, -36, 4, -35)
        ..cubicTo(28, -34, 44, -18, 44, 6)
        ..quadraticBezierTo(0, 16, -44, 8)
        ..close(),
      Nest.cobaltDeep,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(-6, -35)
        ..cubicTo(16, -34, 34, -22, 40, -4)
        ..quadraticBezierTo(16, 2, -2, -2)
        ..cubicTo(-8, -14, -8, -26, -6, -35)
        ..close(),
      face,
      outline: false,
    );
    final brim = RRect.fromRectAndRadius(
      const Rect.fromLTWH(12, 3, 54, 12),
      const Radius.circular(7),
    );
    canvas.drawRRect(brim, _fill(ink));
    canvas.restore();
  }

  void _glasses(Canvas canvas) {
    final rim = _stroke(ink, 3.6);
    for (final cx in [78.0, 122.0]) {
      canvas.drawCircle(Offset(cx, 89), 18, rim);
    }
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(100, 86), width: 14, height: 10),
      math.pi,
      math.pi,
      false,
      rim,
    );
    canvas.drawLine(const Offset(60, 84), const Offset(44, 78), rim);
    canvas.drawLine(const Offset(140, 84), const Offset(156, 78), rim);
  }

  void _backpack(Canvas canvas) {
    // Behind the left side; the strap crosses the belly in front.
    canvas.save();
    canvas.translate(26, 136);
    canvas.rotate(0.07);
    final bag = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-25, -33, 50, 60),
      const Radius.circular(14),
    );
    canvas.drawRRect(bag, _fill(Nest.tangerineDeep));
    canvas.drawRRect(bag, _stroke(ink, 4));
    _shape(
      canvas,
      Path()
        ..moveTo(-25, -14)
        ..quadraticBezierTo(0, -4, 25, -14)
        ..lineTo(25, -33)
        ..quadraticBezierTo(0, -41, -25, -33)
        ..close(),
      beak,
    );
    final pocket = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-12, 2, 24, 18),
      const Radius.circular(6),
    );
    canvas.drawRRect(pocket, _fill(beak));
    canvas.drawRRect(pocket, _stroke(ink, 3.4));
    canvas.restore();
  }

  void _backpackStrap(Canvas canvas) {
    canvas.drawLine(
      const Offset(60, 100),
      const Offset(132, 152),
      _stroke(Nest.tangerineDeep, 7),
    );
  }

  void _icePack(Canvas canvas) {
    canvas.save();
    canvas.translate(100, 34);
    canvas.rotate(-0.1);
    final pack = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-26, -14, 52, 24),
      const Radius.circular(12),
    );
    canvas.drawRRect(pack, _fill(Nest.cobaltDark));
    canvas.drawRRect(pack, _stroke(ink, 3.8));
    canvas.drawCircle(const Offset(0, -16), 6, _fill(Nest.cobaltDark));
    canvas.drawCircle(const Offset(0, -16), 6, _stroke(ink, 3.4));
    canvas.drawLine(
      const Offset(-16, -4),
      const Offset(2, -4),
      _stroke(face.withValues(alpha: 0.75), 4),
    );
    canvas.restore();
    // Sweat drops at both cheeks.
    for (final (x, flip) in [(28.0, 1.0), (172.0, -1.0)]) {
      _shape(
        canvas,
        Path()
          ..moveTo(x, 66)
          ..quadraticBezierTo(x + 7 * flip, 80, x, 86)
          ..quadraticBezierTo(x - 7 * flip, 80, x, 66)
          ..close(),
        Nest.cobaltDark,
      );
    }
  }

  // --- Floating symbols --------------------------------------------------

  void _symbols(Canvas canvas) {
    switch (mood) {
      case PipMood.excited:
        _ticks(canvas, const Offset(160, 42), beak);
      case PipMood.happy:
        _ticks(canvas, const Offset(162, 46), Nest.cobaltDark);
      case PipMood.blushing:
        _heart(canvas, const Offset(164, 40), 12, beak);
      case PipMood.full:
        _heart(canvas, const Offset(162, 38), 11, beak);
        _sparkle(canvas, const Offset(174, 64), 8, beak);
      case PipMood.sad:
        _brokenHeart(canvas, const Offset(161, 36));
      case PipMood.surprised:
        _exclaim(canvas, const Offset(171, 48));
      case PipMood.angry:
        _angerVein(canvas, const Offset(165, 54));
      case PipMood.hungry:
        _seedBubble(canvas);
      case PipMood.levelUp:
        _sparkle(canvas, const Offset(42, 52), 9, beak);
        _sparkle(canvas, const Offset(162, 84), 7, beak);
      default:
        break;
    }
    if (animation == PipAnimation.sleep || mood == PipMood.sleepy) {
      _sleepZs(canvas);
    }
  }

  void _ticks(Canvas canvas, Offset at, Color color) {
    final paint = _stroke(color, 4.5);
    canvas.drawLine(at, at + const Offset(4, -13), paint);
    canvas.drawLine(at + const Offset(13, 5), at + const Offset(22, -4), paint);
  }

  void _heart(Canvas canvas, Offset center, double size, Color color) {
    final p = Path()
      ..moveTo(center.dx, center.dy + size * 0.85)
      ..cubicTo(
        center.dx - size * 1.25,
        center.dy,
        center.dx - size * 0.7,
        center.dy - size,
        center.dx,
        center.dy - size * 0.3,
      )
      ..cubicTo(
        center.dx + size * 0.7,
        center.dy - size,
        center.dx + size * 1.25,
        center.dy,
        center.dx,
        center.dy + size * 0.85,
      )
      ..close();
    canvas.drawPath(p, _fill(color));
  }

  void _brokenHeart(Canvas canvas, Offset center) {
    _heart(canvas, center, 15, Nest.cobaltDeep);
    final crack = Path()
      ..moveTo(center.dx, center.dy - 9)
      ..lineTo(center.dx - 3, center.dy - 3)
      ..lineTo(center.dx + 3, center.dy + 1)
      ..lineTo(center.dx - 1, center.dy + 8);
    canvas.drawPath(crack, _stroke(face, 2.6));
  }

  void _sparkle(Canvas canvas, Offset center, double size, Color color) {
    final p = Path()
      ..moveTo(center.dx, center.dy - size)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + size, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + size)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - size, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - size)
      ..close();
    canvas.drawPath(p, _fill(color));
  }

  void _exclaim(Canvas canvas, Offset at) {
    final paint = _stroke(Nest.cobaltDeep, 6);
    canvas.drawLine(at + const Offset(0, -16), at + const Offset(0, 4), paint);
    canvas.drawCircle(at + const Offset(0, 13), 3.6, _fill(Nest.cobaltDeep));
  }

  void _angerVein(Canvas canvas, Offset center) {
    // Four petals crossing at the middle, the sheet's anger mark.
    final paint = _stroke(Nest.red, 3.8);
    for (final (dx, dy) in [
      (1.0, -1.0),
      (-1.0, -1.0),
      (1.0, 1.0),
      (-1.0, 1.0),
    ]) {
      final tip = center + Offset(dx * 14, dy * 14);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx + dx * 2, center.dy + dy * 2)
          ..quadraticBezierTo(
            center.dx + dx * 14,
            center.dy + dy * 2,
            tip.dx,
            tip.dy,
          )
          ..quadraticBezierTo(
            center.dx + dx * 2,
            center.dy + dy * 14,
            center.dx + dx * 2,
            center.dy + dy * 2,
          ),
        paint,
      );
    }
  }

  void _seedBubble(Canvas canvas) {
    // Thought bubble with a seed in it: asking, never starving.
    canvas.drawCircle(const Offset(142, 64), 5.5, _fill(face));
    canvas.drawCircle(const Offset(142, 64), 5.5, _stroke(Nest.n300, 2.6));
    final bubble = Rect.fromCenter(
      center: const Offset(163, 36),
      width: 58,
      height: 48,
    );
    canvas.drawOval(bubble, _fill(face));
    canvas.drawOval(bubble, _stroke(Nest.n300, 2.8));
    canvas.save();
    canvas.translate(163, 38);
    canvas.rotate(0.5);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 17, height: 25),
      _fill(beak),
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 17, height: 25),
      _stroke(ink, 3),
    );
    canvas.drawLine(
      const Offset(0, -11),
      const Offset(0, 11),
      _stroke(Nest.tangerineDeep, 2.6),
    );
    canvas.restore();
    canvas.drawPath(
      Path()
        ..moveTo(169, 22)
        ..quadraticBezierTo(180, 13, 187, 18)
        ..quadraticBezierTo(178, 27, 169, 22)
        ..close(),
      _fill(Nest.green),
    );
  }

  void _levelRays(Canvas canvas) {
    // Rays behind the crown, breathing with the loop.
    final paint = _stroke(beak.withValues(alpha: 0.55 + wavePulse * 0.35), 5);
    for (final angle in [-1.15, -0.7, -0.25, 0.25, 0.7, 1.15]) {
      final dir = Offset(math.sin(angle), -math.cos(angle));
      final from = const Offset(100, 34) + dir * 40;
      canvas.drawLine(from, from + dir * 15, paint);
    }
  }

  double get wavePulse => math.sin(phase * math.pi * 2).abs();

  void _sleepZs(Canvas canvas) {
    // Two z's drifting up and fading, offset so one is always mid-flight.
    for (final (t, x, size) in [
      (phase, 152.0, 21.0),
      ((phase + 0.5) % 1, 166.0, 28.0),
    ]) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'z',
          style: Nest.display(
            size,
            size,
            FontWeight.w800,
            color: Nest.cobaltDeep.withValues(alpha: 0.4 + (1 - t) * 0.55),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(x + t * 6, 62 - t * 30));
    }
  }

  @override
  bool shouldRepaint(_PipPainter old) =>
      phase != old.phase ||
      mood != old.mood ||
      accessory != old.accessory ||
      animation != old.animation ||
      showShadow != old.showShadow ||
      body != old.body ||
      wing != old.wing ||
      beak != old.beak;
}
