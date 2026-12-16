import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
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

class _PipBirdState extends State<PipBird> with TickerProviderStateMixin {
  /// The loop phase is advanced by hand rather than by an
  /// AnimationController.repeat, so the speed can ease between loops
  /// (a hop is quicker than a float) without the body ever jumping.
  late final Ticker _ticker;
  final _phase = ValueNotifier<double>(0.18);
  final _random = math.Random();
  Timer? _blinkTimer;
  Duration _lastTick = Duration.zero;
  double _speed = 1 / 2.6;
  double _targetSpeed = 1 / 2.6;

  /// Mood, accessory and loop changes blend over this one controller, so a
  /// state change is a move rather than a cut.
  late final AnimationController _state;
  late final AnimationController _blink;

  /// One listenable for the painter: phase, blend and blink together.
  late final Listenable _repaint = Listenable.merge([_phase, _state, _blink]);

  late PipMood _moodFrom = widget.mood;
  late PipMood _moodTo = widget.mood;
  late PipAccessory _accFrom = widget.accessory;
  late PipAccessory _accTo = widget.accessory;
  late PipAnimation _animFrom = _animation;
  late PipAnimation _animTo = _animation;

  bool get _moving =>
      widget.animated && !MediaQuery.disableAnimationsOf(context);

  PipAnimation get _animation =>
      widget.animation ??
      switch (widget.mood) {
        PipMood.sleepy => PipAnimation.sleep,
        PipMood.excited || PipMood.levelUp => PipAnimation.flap,
        PipMood.happy ||
        PipMood.full ||
        PipMood.blushing => PipAnimation.happyBounce,
        _ => PipAnimation.idleFloat,
      };

  /// One loop of each motion, in seconds: a hop is quicker than a float.
  double get _loopSeconds => switch (_animTo) {
    PipAnimation.hop => 1.15,
    PipAnimation.flap => 0.95,
    PipAnimation.sleep => 3.2,
    PipAnimation.happyBounce => 1.5,
    PipAnimation.idleFloat => 2.6,
  };

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _state = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 1,
    );
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PipBird oldWidget) {
    super.didUpdateWidget(oldWidget);
    var changed = false;
    if (widget.mood != _moodTo) {
      _moodFrom = _moodTo;
      _moodTo = widget.mood;
      changed = true;
    }
    if (widget.accessory != _accTo) {
      _accFrom = _accTo;
      _accTo = widget.accessory;
      changed = true;
    }
    if (_animation != _animTo) {
      _animFrom = _animTo;
      _animTo = _animation;
      changed = true;
    }
    if (changed) _state.forward(from: 0);
    _syncTicker();
  }

  void _syncTicker() {
    _targetSpeed = 1 / _loopSeconds;
    if (_moving && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
      _scheduleBlink();
    } else if (!_moving && _ticker.isActive) {
      // Stop where he is: snapping the phase back would be a visible jump.
      _ticker.stop();
      _blinkTimer?.cancel();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    // A resumed app hands over a huge gap; ignore it instead of skipping.
    if (dt <= 0 || dt > 0.2) return;
    // Ease the loop speed so a mood change reads as intent, not a gear.
    _speed += (_targetSpeed - _speed) * (1 - math.exp(-dt * 6));
    _phase.value = (_phase.value + dt * _speed) % 1;
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    if (!_moving) return;
    _blinkTimer = Timer(
      Duration(milliseconds: 2400 + _random.nextInt(2600)),
      () {
        if (!mounted || !_moving) return;
        _blink.forward(from: 0);
        _scheduleBlink();
      },
    );
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _ticker.dispose();
    _state.dispose();
    _blink.dispose();
    _phase.dispose();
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
            animation: _repaint,
            builder: (context, _) {
              // One eased value drives mood, accessory and loop together.
              final mix = Curves.easeOutCubic.transform(_state.value);
              return CustomPaint(
                painter: _PipPainter(
                  phase: _moving ? _phase.value : 0.18,
                  blink: _moving ? math.sin(math.pi * _blink.value) : 0,
                  moodFrom: _moodFrom,
                  moodTo: _moodTo,
                  mix: mix,
                  accessoryFrom: _accFrom,
                  accessoryTo: _accTo,
                  animationFrom: _animFrom,
                  animationTo: _animTo,
                  showShadow: widget.showShadow,
                  body: body,
                  wing: Color.lerp(body, Nest.cobaltDeep, 0.28)!,
                  beak: Nest.partnerB(context),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PipPainter extends CustomPainter {
  const _PipPainter({
    required this.phase,
    required this.blink,
    required this.moodFrom,
    required this.moodTo,
    required this.mix,
    required this.accessoryFrom,
    required this.accessoryTo,
    required this.animationFrom,
    required this.animationTo,
    required this.showShadow,
    required this.body,
    required this.wing,
    required this.beak,
  });

  final double phase;

  /// 0 open, 1 shut. Eased by the widget, never a hard cut.
  final double blink;

  /// A state change is a blend of two moods, not a replacement.
  final PipMood moodFrom;
  final PipMood moodTo;
  final double mix;

  final PipAccessory accessoryFrom;
  final PipAccessory accessoryTo;
  final PipAnimation animationFrom;
  final PipAnimation animationTo;

  final bool showShadow;
  final Color body;
  final Color wing;
  final Color beak;

  static const ink = Nest.n900;
  static const face = Nest.n0;

  double _lerp(double a, double b, double t) => a + (b - a) * t;

  /// How strongly a mood is present right now (0..1).
  double _mood(PipMood m) {
    if (moodFrom == moodTo) return m == moodTo ? 1 : 0;
    var w = 0.0;
    if (moodFrom == m) w += 1 - mix;
    if (moodTo == m) w += mix;
    return w;
  }

  /// How strongly an accessory is worn right now (0..1).
  double _acc(PipAccessory a) {
    if (accessoryFrom == accessoryTo) return a == accessoryTo ? 1 : 0;
    var w = 0.0;
    if (accessoryFrom == a) w += 1 - mix;
    if (accessoryTo == a) w += mix;
    return w;
  }

  /// Sick drains toward grey. Visual only, never a punishment state.
  double get _sick => _mood(PipMood.sick);
  Color get _body => _sick == 0 ? body : Color.lerp(body, Nest.n400, 0.4 * _sick)!;
  Color get _wing => _sick == 0 ? wing : Color.lerp(wing, Nest.n400, 0.4 * _sick)!;

  Paint _fill(Color color, [double opacity = 1]) =>
      Paint()..color = opacity >= 1 ? color : color.withValues(alpha: color.a * opacity);

  Paint _stroke(Color color, double width, [double opacity = 1]) => Paint()
    ..color = opacity >= 1 ? color : color.withValues(alpha: color.a * opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _shape(
    Canvas c,
    Path p,
    Color color, {
    bool outline = true,
    double opacity = 1,
  }) {
    c.drawPath(p, _fill(color, opacity));
    if (outline) c.drawPath(p, _stroke(ink, 4.2, opacity));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height) / 200;
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, (size.height - 200 * s) / 2);
    canvas.scale(s);

    final wave = math.sin(phase * math.pi * 2);
    final bounce = wave.abs();

    // Motion per loop; sad, sick and sleepy sit lower and heavier. Every
    // value is a blend of the two moods the widget is between, so a state
    // change travels instead of cutting.
    final droop = _lerp(_droopOf(moodFrom), _droopOf(moodTo), mix);
    final (bobFrom, liftFrom) = _loopOf(animationFrom, wave, bounce);
    final (bobTo, liftTo) = _loopOf(animationTo, wave, bounce);
    final loop = Curves.easeOutCubic.transform(mix);
    final bob = _lerp(bobFrom, bobTo, loop) + droop;
    final lift = _lerp(liftFrom, liftTo, loop);
    // Breathe and squash around the feet so the ground stays planted.
    final breathe = _lerp(
      _breatheOf(animationFrom, wave),
      _breatheOf(animationTo, wave),
      loop,
    );
    final squash = _lerp(_squashOf(moodFrom), _squashOf(moodTo), mix);
    final stretch = _lerp(
      _stretchOf(animationFrom, bounce),
      _stretchOf(animationTo, bounce),
      loop,
    );
    final scaleY = 1 - squash + breathe + stretch;
    final scaleX = 1 + squash * 0.7 - breathe * 0.6 - stretch * 0.5;

    // Wings pivot at the shoulder. Mood sets the resting pose, the loop
    // adds flap, hop lift or bounce lift on top.
    final wingRest = _lerp(_wingRestOf(moodFrom), _wingRestOf(moodTo), mix);
    final wingAngle =
        wingRest +
        _lerp(
          _wingLoopOf(animationFrom, wave, bounce),
          _wingLoopOf(animationTo, wave, bounce),
          loop,
        );
    final tilt = _lerp(_tiltOf(moodFrom), _tiltOf(moodTo), mix);
    final fullness = _mood(PipMood.full);

    // Level-up rays sit behind everything and fade with the mood.
    final rays = _mood(PipMood.levelUp);
    if (rays > 0.01) _levelRays(canvas, rays);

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
    canvas.rotate(tilt);
    canvas.translate(-100, -178);

    _tail(canvas);
    final backpack = _acc(PipAccessory.backpack);
    if (backpack > 0.01) _backpack(canvas, backpack);
    _feet(canvas);
    _bodyShape(canvas);
    _belly(canvas, fullness);
    if (backpack > 0.01) _backpackStrap(canvas, backpack);
    final scarf = _acc(PipAccessory.scarf);
    if (scarf > 0.01) _scarfBand(canvas, scarf);

    // Tufts step aside for anything worn on the head, and for sick.
    final tufts =
        1 -
        math.min(
          1,
          _acc(PipAccessory.crown) +
              _acc(PipAccessory.hat) +
              _mood(PipMood.levelUp) +
              _sick,
        );
    if (tufts > 0.01) _tufts(canvas, tufts);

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
    if (scarf > 0.01) _scarfTail(canvas, scarf);

    // The face is drawn twice only while two moods overlap, so eyes, beak
    // and cheeks dissolve instead of swapping.
    if (moodFrom == moodTo) {
      _face(canvas, moodTo, 1);
    } else {
      _face(canvas, moodFrom, 1 - mix);
      _face(canvas, moodTo, mix);
    }

    final glasses = _acc(PipAccessory.glasses);
    if (glasses > 0.01) _glasses(canvas, glasses);
    if (_sick > 0.01) _icePack(canvas, _sick);
    final hat = _acc(PipAccessory.hat) * (1 - _mood(PipMood.levelUp));
    if (hat > 0.01) _hat(canvas, hat);
    // The crown is worn for the crown accessory and for a level-up.
    final crown = math.min(
      1,
      _acc(PipAccessory.crown) + _mood(PipMood.levelUp),
    );
    if (crown > 0.01) _crown(canvas, crown);

    if (moodFrom == moodTo) {
      _symbols(canvas, moodTo, 1);
    } else {
      _symbols(canvas, moodFrom, 1 - mix);
      _symbols(canvas, moodTo, mix);
    }
    final sleepy = math.max(_mood(PipMood.sleepy), _anim(PipAnimation.sleep));
    if (sleepy > 0.01) _sleepZs(canvas, sleepy);

    canvas.restore();
  }

  /// How strongly a loop is contributing right now (0..1).
  double _anim(PipAnimation a) {
    if (animationFrom == animationTo) return a == animationTo ? 1 : 0;
    var w = 0.0;
    if (animationFrom == a) w += 1 - mix;
    if (animationTo == a) w += mix;
    return w;
  }

  double _droopOf(PipMood m) => switch (m) {
    PipMood.sad || PipMood.sick => 5.0,
    PipMood.sleepy => 3.0,
    _ => 0.0,
  };

  (double, double) _loopOf(PipAnimation a, double wave, double bounce) =>
      switch (a) {
        PipAnimation.idleFloat => (wave * 2.4, 0.0),
        PipAnimation.hop => (-bounce * 15, bounce),
        PipAnimation.flap => (-bounce * 10 - 2, bounce),
        PipAnimation.sleep => (wave * 1.1, 0.0),
        PipAnimation.happyBounce => (-bounce * 7, bounce),
      };

  double _breatheOf(PipAnimation a, double wave) =>
      (a == PipAnimation.sleep ? 0.022 : 0.012) * wave;

  double _squashOf(PipMood m) => switch (m) {
    PipMood.sad || PipMood.sleepy || PipMood.sick => 0.05,
    PipMood.full => 0.03,
    _ => 0.0,
  };

  double _stretchOf(PipAnimation a, double bounce) =>
      a == PipAnimation.hop || a == PipAnimation.happyBounce
      ? bounce * 0.03
      : 0.0;

  double _wingRestOf(PipMood m) => switch (m) {
    PipMood.sad || PipMood.sleepy || PipMood.sick || PipMood.hungry => -0.16,
    PipMood.surprised || PipMood.angry => 0.26,
    PipMood.excited || PipMood.levelUp => 0.16,
    _ => 0.0,
  };

  double _wingLoopOf(PipAnimation a, double wave, double bounce) =>
      switch (a) {
        PipAnimation.flap => math.sin(phase * math.pi * 4) * 0.36,
        PipAnimation.hop => bounce * 0.24,
        PipAnimation.happyBounce => bounce * 0.16,
        PipAnimation.sleep => wave * 0.02,
        PipAnimation.idleFloat => wave * 0.06,
      };

  double _tiltOf(PipMood m) => switch (m) {
    PipMood.sad => 0.055,
    PipMood.sleepy || PipMood.sick => -0.04,
    PipMood.surprised => -0.03,
    _ => 0.0,
  };

  /// Cheeks, eyes and beak for one mood, faded by [opacity].
  void _face(Canvas canvas, PipMood mood, double opacity) {
    if (opacity <= 0.01) return;
    _cheeks(canvas, mood, opacity);
    _eyes(canvas, mood, opacity);
    _beakShape(canvas, mood, opacity);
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

  void _belly(Canvas canvas, double fullness) {
    // White face and belly in one patch; full swells it a little, smoothly.
    canvas.save();
    if (fullness > 0.01) {
      canvas.translate(100, 128);
      canvas.scale(1 + 0.09 * fullness, 1 + 0.05 * fullness);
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

  void _tufts(Canvas canvas, double opacity) {
    _shape(
      canvas,
      Path()
        ..moveTo(84, 34)
        ..cubicTo(73, 16, 77, 5, 92, 1)
        ..cubicTo(97, 13, 95, 26, 90, 36)
        ..close(),
      _body,
      opacity: opacity,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(98, 30)
        ..cubicTo(100, 13, 110, 5, 123, 8)
        ..cubicTo(121, 22, 112, 31, 104, 34)
        ..close(),
      _body,
      opacity: opacity,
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

  void _cheeks(Canvas canvas, PipMood mood, double opacity) {
    final (radius, alpha) = switch (mood) {
      PipMood.blushing => (10.5, 0.5),
      PipMood.happy ||
      PipMood.full ||
      PipMood.excited ||
      PipMood.levelUp => (7.5, 0.34),
      PipMood.sick || PipMood.sad => (6.0, 0.12),
      _ => (6.5, 0.22),
    };
    final cheek = _fill(beak.withValues(alpha: alpha), opacity);
    canvas.drawCircle(const Offset(68, 107), radius, cheek);
    canvas.drawCircle(const Offset(132, 107), radius, cheek);
  }

  void _eyes(Canvas canvas, PipMood mood, double opacity) {
    const centers = [78.0, 122.0];
    final arcsUp = switch (mood) {
      PipMood.happy ||
      PipMood.excited ||
      PipMood.blushing ||
      PipMood.full ||
      PipMood.levelUp => true,
      _ => false,
    };
    // Open eyes close by shrinking toward their own centre line, so a
    // blink is a squeeze rather than a swap.
    final open = 1 - 0.88 * blink;
    if (arcsUp || mood == PipMood.sleepy) {
      final eye = _stroke(ink, 4.2, opacity);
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
            _stroke(ink, 4, opacity),
          );
          canvas.drawLine(
            Offset(cx - 9 * dir, 78),
            Offset(cx + 7 * dir, 71),
            _stroke(ink, 3.6, opacity),
          );
        }
      case PipMood.sick:
        // Half-lidded: a droopy lid line over a low pupil.
        for (final cx in centers) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, 92),
              width: 13,
              height: 10 * open,
            ),
            _fill(ink, opacity),
          );
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 84), width: 21, height: 11),
            0,
            math.pi,
            false,
            _stroke(ink, 4, opacity),
          );
        }
      case PipMood.angry:
        // Brows diving toward the middle over wedged eyes.
        for (final (cx, dir) in [(78.0, 1.0), (122.0, -1.0)]) {
          canvas.drawLine(
            Offset(cx - 11 * dir, 72),
            Offset(cx + 10 * dir, 84),
            _stroke(ink, 5, opacity),
          );
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, 93),
              width: 12,
              height: 15 * open,
            ),
            _fill(ink, opacity),
          );
          if (open > 0.4) {
            canvas.drawCircle(
              Offset(cx + 2 * dir, 89),
              2.2,
              _fill(face, opacity),
            );
          }
        }
      case PipMood.surprised:
        // Wide white eyes, small pupils, raised brows.
        for (final cx in centers) {
          final eye = Rect.fromCenter(
            center: Offset(cx, 88),
            width: 20,
            height: 24 * open,
          );
          if (open > 0.4) canvas.drawOval(eye, _fill(face, opacity));
          canvas.drawOval(eye, _stroke(ink, 3.4, opacity));
          if (open > 0.4) {
            canvas.drawCircle(Offset(cx, 86), 4.2, _fill(ink, opacity));
          }
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 72), width: 18, height: 10),
            math.pi,
            math.pi,
            false,
            _stroke(ink, 3.4, opacity),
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
              height: (hungry ? 23 : 20) * open,
            ),
            _fill(ink, opacity),
          );
          if (open > 0.45) {
            canvas.drawCircle(
              Offset(cx + 3, hungry ? 79 : 82),
              2.6,
              _fill(face, opacity),
            );
          }
        }
    }
  }

  void _beakShape(Canvas canvas, PipMood mood, double opacity) {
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
          _fill(Nest.tangerineDeep, opacity),
        );
        _shape(
          canvas,
          Path()
            ..moveTo(89, 101 - open / 2)
            ..quadraticBezierTo(100, 94 - open / 2, 111, 101 - open / 2)
            ..quadraticBezierTo(100, 108 - open / 2, 89, 101 - open / 2)
            ..close(),
          beak,
          opacity: opacity,
        );
        _shape(
          canvas,
          Path()
            ..moveTo(91, 103 + open)
            ..lineTo(109, 103 + open)
            ..quadraticBezierTo(100, 114 + open, 91, 103 + open)
            ..close(),
          beak,
          opacity: opacity,
        );
      case PipMood.surprised:
        // Small round "o".
        final mouth = Rect.fromCenter(
          center: const Offset(100, 109),
          width: 14,
          height: 17,
        );
        canvas.drawOval(mouth, _fill(Nest.tangerineDeep, opacity));
        canvas.drawOval(mouth, _stroke(ink, 3.6, opacity));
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
          opacity: opacity,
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
          opacity: opacity,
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
          opacity: opacity,
        );
    }
  }

  // --- Accessories -------------------------------------------------------

  void _crown(Canvas canvas, double opacity) {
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
      opacity: opacity,
    );
    for (final (x, color) in [(-15.0, face), (0.0, _body), (15.0, face)]) {
      canvas.drawCircle(Offset(x, -1), 3.4, _fill(color, opacity));
    }
    canvas.restore();
  }

  void _scarfBand(Canvas canvas, double opacity) {
    _shape(
      canvas,
      Path()
        ..moveTo(50, 117)
        ..quadraticBezierTo(100, 137, 150, 117)
        ..lineTo(150, 138)
        ..quadraticBezierTo(100, 158, 50, 138)
        ..close(),
      beak,
      opacity: opacity,
    );
  }

  void _scarfTail(Canvas canvas, double opacity) {
    _shape(
      canvas,
      Path()
        ..moveTo(116, 134)
        ..lineTo(144, 134)
        ..lineTo(142, 164)
        ..lineTo(118, 164)
        ..close(),
      beak,
      opacity: opacity,
    );
    for (final x in [123.0, 130.0, 137.0]) {
      canvas.drawLine(
        Offset(x, 164),
        Offset(x, 173),
        _stroke(ink, 3.2, opacity),
      );
    }
  }

  void _hat(Canvas canvas, double opacity) {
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
      opacity: opacity,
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
      opacity: opacity,
    );
    final brim = RRect.fromRectAndRadius(
      const Rect.fromLTWH(12, 3, 54, 12),
      const Radius.circular(7),
    );
    canvas.drawRRect(brim, _fill(ink, opacity));
    canvas.restore();
  }

  void _glasses(Canvas canvas, double opacity) {
    final rim = _stroke(ink, 3.6, opacity);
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

  void _backpack(Canvas canvas, double opacity) {
    // Behind the left side; the strap crosses the belly in front.
    canvas.save();
    canvas.translate(26, 136);
    canvas.rotate(0.07);
    final bag = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-25, -33, 50, 60),
      const Radius.circular(14),
    );
    canvas.drawRRect(bag, _fill(Nest.tangerineDeep, opacity));
    canvas.drawRRect(bag, _stroke(ink, 4, opacity));
    _shape(
      canvas,
      Path()
        ..moveTo(-25, -14)
        ..quadraticBezierTo(0, -4, 25, -14)
        ..lineTo(25, -33)
        ..quadraticBezierTo(0, -41, -25, -33)
        ..close(),
      beak,
      opacity: opacity,
    );
    final pocket = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-12, 2, 24, 18),
      const Radius.circular(6),
    );
    canvas.drawRRect(pocket, _fill(beak, opacity));
    canvas.drawRRect(pocket, _stroke(ink, 3.4, opacity));
    canvas.restore();
  }

  void _backpackStrap(Canvas canvas, double opacity) {
    canvas.drawLine(
      const Offset(60, 100),
      const Offset(132, 152),
      _stroke(Nest.tangerineDeep, 7, opacity),
    );
  }

  void _icePack(Canvas canvas, double opacity) {
    canvas.save();
    canvas.translate(100, 34);
    canvas.rotate(-0.1);
    final pack = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-26, -14, 52, 24),
      const Radius.circular(12),
    );
    canvas.drawRRect(pack, _fill(Nest.cobaltDark, opacity));
    canvas.drawRRect(pack, _stroke(ink, 3.8, opacity));
    canvas.drawCircle(
      const Offset(0, -16),
      6,
      _fill(Nest.cobaltDark, opacity),
    );
    canvas.drawCircle(const Offset(0, -16), 6, _stroke(ink, 3.4, opacity));
    canvas.drawLine(
      const Offset(-16, -4),
      const Offset(2, -4),
      _stroke(face.withValues(alpha: 0.75), 4, opacity),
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
        opacity: opacity,
      );
    }
  }

  // --- Floating symbols --------------------------------------------------

  void _symbols(Canvas canvas, PipMood mood, double opacity) {
    switch (mood) {
      case PipMood.excited:
        _ticks(canvas, const Offset(160, 42), beak, opacity);
      case PipMood.happy:
        _ticks(canvas, const Offset(162, 46), Nest.cobaltDark, opacity);
      case PipMood.blushing:
        _heart(canvas, const Offset(164, 40), 12, beak, opacity);
      case PipMood.full:
        _heart(canvas, const Offset(162, 38), 11, beak, opacity);
        _sparkle(canvas, const Offset(174, 64), 8, beak, opacity);
      case PipMood.sad:
        _brokenHeart(canvas, const Offset(161, 36), opacity);
      case PipMood.surprised:
        _exclaim(canvas, const Offset(171, 48), opacity);
      case PipMood.angry:
        _angerVein(canvas, const Offset(165, 54), opacity);
      case PipMood.hungry:
        _seedBubble(canvas, opacity);
      case PipMood.levelUp:
        _sparkle(canvas, const Offset(42, 52), 9, beak, opacity);
        _sparkle(canvas, const Offset(162, 84), 7, beak, opacity);
      default:
        break;
    }
  }

  void _ticks(Canvas canvas, Offset at, Color color, double opacity) {
    final paint = _stroke(color, 4.5, opacity);
    canvas.drawLine(at, at + const Offset(4, -13), paint);
    canvas.drawLine(at + const Offset(13, 5), at + const Offset(22, -4), paint);
  }

  void _heart(
    Canvas canvas,
    Offset center,
    double size,
    Color color,
    double opacity,
  ) {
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
    canvas.drawPath(p, _fill(color, opacity));
  }

  void _brokenHeart(Canvas canvas, Offset center, double opacity) {
    _heart(canvas, center, 15, Nest.cobaltDeep, opacity);
    final crack = Path()
      ..moveTo(center.dx, center.dy - 9)
      ..lineTo(center.dx - 3, center.dy - 3)
      ..lineTo(center.dx + 3, center.dy + 1)
      ..lineTo(center.dx - 1, center.dy + 8);
    canvas.drawPath(crack, _stroke(face, 2.6, opacity));
  }

  void _sparkle(
    Canvas canvas,
    Offset center,
    double size,
    Color color,
    double opacity,
  ) {
    final p = Path()
      ..moveTo(center.dx, center.dy - size)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + size, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + size)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - size, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - size)
      ..close();
    canvas.drawPath(p, _fill(color, opacity));
  }

  void _exclaim(Canvas canvas, Offset at, double opacity) {
    final paint = _stroke(Nest.cobaltDeep, 6, opacity);
    canvas.drawLine(at + const Offset(0, -16), at + const Offset(0, 4), paint);
    canvas.drawCircle(
      at + const Offset(0, 13),
      3.6,
      _fill(Nest.cobaltDeep, opacity),
    );
  }

  void _angerVein(Canvas canvas, Offset center, double opacity) {
    // Four petals crossing at the middle, the sheet's anger mark.
    final paint = _stroke(Nest.red, 3.8, opacity);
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

  void _seedBubble(Canvas canvas, double opacity) {
    // Thought bubble with a seed in it: asking, never starving.
    canvas.drawCircle(const Offset(142, 64), 5.5, _fill(face, opacity));
    canvas.drawCircle(
      const Offset(142, 64),
      5.5,
      _stroke(Nest.n300, 2.6, opacity),
    );
    final bubble = Rect.fromCenter(
      center: const Offset(163, 36),
      width: 58,
      height: 48,
    );
    canvas.drawOval(bubble, _fill(face, opacity));
    canvas.drawOval(bubble, _stroke(Nest.n300, 2.8, opacity));
    canvas.save();
    canvas.translate(163, 38);
    canvas.rotate(0.5);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 17, height: 25),
      _fill(beak, opacity),
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 17, height: 25),
      _stroke(ink, 3, opacity),
    );
    canvas.drawLine(
      const Offset(0, -11),
      const Offset(0, 11),
      _stroke(Nest.tangerineDeep, 2.6, opacity),
    );
    canvas.restore();
    canvas.drawPath(
      Path()
        ..moveTo(169, 22)
        ..quadraticBezierTo(180, 13, 187, 18)
        ..quadraticBezierTo(178, 27, 169, 22)
        ..close(),
      _fill(Nest.green, opacity),
    );
  }

  void _levelRays(Canvas canvas, double opacity) {
    // Rays behind the crown, breathing with the loop.
    final paint = _stroke(
      beak.withValues(alpha: 0.55 + wavePulse * 0.35),
      5,
      opacity,
    );
    for (final angle in [-1.15, -0.7, -0.25, 0.25, 0.7, 1.15]) {
      final dir = Offset(math.sin(angle), -math.cos(angle));
      final from = const Offset(100, 34) + dir * 40;
      canvas.drawLine(from, from + dir * 15, paint);
    }
  }

  double get wavePulse => math.sin(phase * math.pi * 2).abs();

  void _sleepZs(Canvas canvas, double opacity) {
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
            color: Nest.cobaltDeep.withValues(
              alpha: (0.4 + (1 - t) * 0.55) * opacity,
            ),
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
      blink != old.blink ||
      moodFrom != old.moodFrom ||
      moodTo != old.moodTo ||
      mix != old.mix ||
      accessoryFrom != old.accessoryFrom ||
      accessoryTo != old.accessoryTo ||
      animationFrom != old.animationFrom ||
      animationTo != old.animationTo ||
      showShadow != old.showShadow ||
      body != old.body ||
      wing != old.wing ||
      beak != old.beak;
}
