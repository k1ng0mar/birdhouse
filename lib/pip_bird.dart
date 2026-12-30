import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'feel.dart';
import 'theme.dart';

/// Pip, the couple's bird. Layered CustomPainter, no assets, matched to
/// Character sheets (2026-12-15) in Nest tokens: cobalt body, white
/// face and belly, tangerine beak and feet, near-black outline. Citron
/// stays the streak's, so the crown and level-up rays are tangerine.
/// Shading is flat shapes only: a darker crescent, a lighter highlight.
///
/// He never starves and nothing here punishes: hungry asks, sick is a
/// visual state only, sad waits by the door.
///
/// Usage: PipBird(size: 220, mood: PipMood.happy, accessory: PipAccessory.crown)
///
/// He reacts to touch wherever he appears (tap pokes, a double tap hops,
/// holding or rubbing pets, dragging pulls him along) unless the call site
/// passes `interactive: false`. One-shots go through a [PipController]:
/// `controller.play(PipAction.wave)`.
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

/// Ambient loops: what he does while nothing else is going on. Breathing
/// and blinking ride along in every loop. Null on [PipBird.animation]
/// derives the loop from the mood.
enum PipAnimation {
  /// Floats and breathes. The resting loop.
  idleFloat,

  /// Small hops on the spot.
  hop,

  /// Hovers just off the ground, flapping.
  flap,

  /// Eyes shut, slow breath, the head nodding and z's drifting up.
  sleep,

  /// Two bounces a loop with a sway.
  happyBounce,

  /// Glances left, then right, then back.
  lookAround,

  /// Sits low with his wings hanging and sighs now and then.
  droop,

  /// Taps his belly and opens his beak at the seed he is thinking of.
  hungry,

  /// The slow, content wobble of a full bird.
  wobble,

  /// A small shiver, for sick.
  shiver,

  /// Puffed up and trembling, for angry.
  puff,

  /// Side steps with alternating wings.
  dance,
}

/// One-shot moves played over the loop, from a [PipController] or from
/// touch. Each one ends in the pose it started from, so the loop picks up
/// again without a jump.
enum PipAction {
  /// Crouch, jump, land with a squash.
  hop,

  /// Takes off, flies a small loop in the air and lands.
  fly,

  /// Three bounces, getting smaller.
  happyBounce,

  /// Jumps and spins a full turn in the air.
  spin,

  /// Slumps, looks down, and slowly comes back up.
  sadDroop,

  /// Nods off twice and wakes with a start.
  doze,

  /// Jumps on the spot, eyes wide, feathers up.
  surprised,

  /// Puffs up, trembles and stamps.
  angry,

  /// Looks away, cheeks pink, wings in.
  blush,

  /// Taps his belly with his beak open.
  hungry,

  /// Seeds land at his feet and he pecks them up, one, two, three.
  eat,

  /// A content wobble with a pat of the belly.
  full,

  /// A cold little shiver.
  shiver,

  /// Jumps, a crown pops onto his head and a burst goes off.
  levelUp,

  /// A short dance.
  dance,

  /// Waves hello with one wing.
  wave,

  /// A coin drops in and he jumps to catch it.
  coin,

  /// Leans into a scratch, eyes shut, blushing.
  petted,

  /// Reacts to a poke. Picks one of a few reactions at random.
  poke,

  /// Glances left and right.
  lookAround,

  /// Lands after being dragged: a squash and a rebound.
  drop,
}

/// Plays one-shots on the [PipBird] it is attached to, for example
/// `controller.play(PipAction.wave)`. Calls made before the bird is built
/// or after it is gone are dropped, so a page never has to check.
class PipController {
  _PipBirdState? _bird;

  /// Whether a [PipBird] is using this controller right now.
  bool get attached => _bird != null;

  /// The one-shot playing now, or null while only the loop runs.
  PipAction? get playing => _bird?._run?.kind;

  /// Starts [action], easing out of whatever was playing.
  void play(PipAction action) => _bird?._play(action);

  /// Eases out of the current one-shot back to the loop.
  void stop() => _bird?._stop();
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
    this.interactive = true,
    this.controller,
    this.sounds = true,
    this.onReact,
  });

  final double size;
  final PipMood mood;
  final PipAccessory accessory;

  /// Null derives from [mood]: sleepy sleeps, excited hops, happy
  /// bounces, sad droops, and so on. Idle floats and breathes.
  final PipAnimation? animation;

  /// False holds the loop still (blinks too). Touch and controller
  /// one-shots still play, since someone asked for them.
  final bool animated;
  final bool showShadow;

  /// False makes him a picture: no gestures and no eyes following the
  /// finger. For small decorative uses, or inside something that is
  /// itself a button.
  final bool interactive;

  final PipController? controller;

  /// False keeps his own sounds and buzzes quiet (pokes, pecks, landings),
  /// for a screen that already plays its own for the same moment.
  final bool sounds;

  /// Called when touch makes him react: [PipAction.poke],
  /// [PipAction.hop], [PipAction.petted] or [PipAction.drop].
  final ValueChanged<PipAction>? onReact;

  @override
  State<PipBird> createState() => _PipBirdState();
}

/// A playing one-shot: how far in, and which of its cues have fired.
class _Run {
  _Run(this.kind, this.variant, this.side, this.cues);

  final PipAction kind;

  /// Which poke reaction, for [PipAction.poke].
  final int variant;

  /// Where the touch was, -1 (his right, the viewer's left) to 1.
  final double side;

  final List<(double, Sfx?, Buzz?)> cues;
  int fired = 0;
  double t = 0;

  double get duration => _durationOf(kind);
  double get u => _c01(t / duration);
}

double _durationOf(PipAction a) => switch (a) {
  PipAction.hop => 0.9,
  PipAction.fly => 2.8,
  PipAction.happyBounce => 1.3,
  PipAction.spin => 1.2,
  PipAction.sadDroop => 2.2,
  PipAction.doze => 3.4,
  PipAction.surprised => 1.1,
  PipAction.angry => 1.6,
  PipAction.blush => 1.9,
  PipAction.hungry => 2.0,
  PipAction.eat => 2.4,
  PipAction.full => 1.8,
  PipAction.shiver => 1.4,
  PipAction.levelUp => 2.6,
  PipAction.dance => 3.4,
  PipAction.wave => 1.7,
  PipAction.coin => 1.9,
  PipAction.petted => 1.4,
  PipAction.poke => 0.8,
  PipAction.lookAround => 2.6,
  PipAction.drop => 0.9,
};

/// Sound and buzz cues along each one-shot, as (progress, sound, buzz).
/// A sound with no buzz plays without vibration; a buzz alone vibrates.
/// Kept sparse on purpose: the moment something lands, not every frame.
List<(double, Sfx?, Buzz?)> _cuesOf(PipAction a) => switch (a) {
  PipAction.hop => const [(0.62, null, Buzz.tick)],
  PipAction.fly => const [(0.06, Sfx.whoosh, null), (0.88, null, Buzz.tick)],
  PipAction.happyBounce => const [(0.0, Sfx.chirp, null)],
  PipAction.spin => const [(0.14, Sfx.flip, null), (0.72, null, Buzz.tick)],
  PipAction.surprised => const [(0.0, Sfx.pop, Buzz.click)],
  PipAction.angry => const [(0.12, null, Buzz.heavy)],
  PipAction.blush => const [(0.0, Sfx.chirp, null)],
  PipAction.hungry => const [(0.2, null, Buzz.tick), (0.45, null, Buzz.tick)],
  PipAction.eat => const [
    (0.22, Sfx.tap, Buzz.tick),
    (0.45, Sfx.tap, Buzz.tick),
    (0.68, Sfx.tap, Buzz.tick),
    (0.82, Sfx.chirp, null),
  ],
  PipAction.levelUp => const [(0.22, Sfx.chime, Buzz.double)],
  PipAction.dance => const [(0.0, Sfx.chirp, null)],
  PipAction.wave => const [(0.08, Sfx.chirp, null)],
  PipAction.coin => const [(0.45, Sfx.coin, Buzz.click)],
  PipAction.poke => const [(0.0, Sfx.chirp, Buzz.tick)],
  PipAction.drop => const [(0.0, Sfx.drop, Buzz.click)],
  _ => const [],
};

class _PipBirdState extends State<PipBird> with SingleTickerProviderStateMixin {
  /// The only ticker. Loop phase, mood blends, blinks, one-shots, the drag
  /// spring and the eyes all advance here, then the painter repaints on
  /// [_frame]. Nothing calls setState per frame.
  late final Ticker _ticker = createTicker(_onTick);
  final _frame = _PipFrame();
  final _random = math.Random();

  /// Wall time for gesture timing and sound throttles, which must work
  /// even while the ticker is stopped.
  final _watch = Stopwatch()..start();
  double get _now => _watch.elapsedMicroseconds / 1e6;

  Duration _lastTick = Duration.zero;

  /// The loop phase is advanced by hand so the speed can ease between
  /// loops (a hop is quicker than a float) without the body jumping.
  double _phase = 0.18;
  double _speed = 1 / 2.6;
  double _time = 0;

  /// Mood, accessory and loop changes blend over this, 0 to 1, so a state
  /// change is a move rather than a cut.
  double _mix = 1;
  late PipMood _moodFrom = widget.mood;
  late PipMood _moodTo = widget.mood;
  late PipAccessory _accFrom = widget.accessory;
  late PipAccessory _accTo = widget.accessory;
  late PipAnimation _loopFrom = _loop;
  late PipAnimation _loopTo = _loop;

  double _blinkT = -1;
  double _nextBlink = 2;
  bool _doubleBlink = false;
  double _nextFidget = 8;

  _Run? _run;
  _Run? _fading;
  double _fade = 0;
  int _lastPoke = -1;

  // Touch state, all in painter units (200 across the bird).
  bool _dragging = false;
  Offset _dragPx = Offset.zero;
  double _pathPx = 0;
  Offset _drag = Offset.zero;
  Offset _dragTarget = Offset.zero;
  Offset _dragVel = Offset.zero;
  Offset _stretchVel = Offset.zero;

  bool _petting = false;
  bool _stroking = false;
  double _pet = 0;
  double _petSide = 0;
  double _petStart = 0;
  double _nextPurr = 0;
  double _strokePx = 0;
  double _strokeWave = 0;
  Offset? _lastPetPos;

  double _lastTapAt = -10;
  Offset _lastTapPos = Offset.zero;

  Offset? _finger;
  double _fingerUntil = -1;
  Offset _look = Offset.zero;

  final Map<Object, double> _lastFeel = {};
  bool _routed = false;
  bool _reduceMotion = false;

  bool get _ambient => widget.animated && !_reduceMotion;

  double get _unitsPerPx => 214 / widget.size;

  PipAnimation get _loop =>
      widget.animation ??
      switch (widget.mood) {
        PipMood.sleepy => PipAnimation.sleep,
        PipMood.excited => PipAnimation.hop,
        PipMood.levelUp => PipAnimation.flap,
        PipMood.happy || PipMood.blushing => PipAnimation.happyBounce,
        PipMood.full => PipAnimation.wobble,
        PipMood.sad => PipAnimation.droop,
        PipMood.hungry => PipAnimation.hungry,
        PipMood.sick => PipAnimation.shiver,
        PipMood.angry => PipAnimation.puff,
        PipMood.idle || PipMood.surprised => PipAnimation.idleFloat,
      };

  /// One loop of each motion, in seconds.
  double _loopSeconds(PipAnimation a) => switch (a) {
    PipAnimation.idleFloat => 2.6,
    PipAnimation.hop => 0.9,
    PipAnimation.flap => 0.95,
    PipAnimation.sleep => 3.6,
    PipAnimation.happyBounce => 1.5,
    PipAnimation.lookAround => 4.0,
    PipAnimation.droop => 3.4,
    PipAnimation.hungry => 1.6,
    PipAnimation.wobble => 2.2,
    PipAnimation.shiver => 1.0,
    PipAnimation.puff => 1.2,
    PipAnimation.dance => 1.0,
  };

  @override
  void initState() {
    super.initState();
    _speed = 1 / _loopSeconds(_loopTo);
    widget.controller?._bird = this;
    _nextBlink = _now + 1.5 + _random.nextDouble() * 2;
    _nextFidget = _now + 7 + _random.nextDouble() * 6;
    _syncRoute();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _compose(0);
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PipBird oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._bird == this) {
        oldWidget.controller!._bird = null;
      }
      widget.controller?._bird = this;
    }
    var changed = false;
    if (widget.mood != _moodTo) {
      _moodFrom = _moodTo;
      _moodTo = widget.mood;
      changed = true;
      // Two moods are events as well as states: he acts them out once.
      if (_moodTo == PipMood.levelUp) _play(PipAction.levelUp);
      if (_moodTo == PipMood.surprised) _play(PipAction.surprised);
    }
    if (widget.accessory != _accTo) {
      _accFrom = _accTo;
      _accTo = widget.accessory;
      changed = true;
      // Showing off something new.
      if (_run == null) _play(PipAction.happyBounce);
    }
    if (_loop != _loopTo) {
      _loopFrom = _loopTo;
      _loopTo = _loop;
      changed = true;
    }
    if (changed) {
      _mix = 0;
      _wake();
    }
    _syncRoute();
    _syncTicker();
  }

  @override
  void dispose() {
    if (widget.controller?._bird == this) widget.controller!._bird = null;
    if (_routed) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    }
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  // --- Ticker ------------------------------------------------------------

  void _wake() {
    if (_ticker.isActive) return;
    _lastTick = Duration.zero;
    _ticker.start();
  }

  void _syncTicker() {
    if (_ambient) {
      _wake();
    } else if (_ticker.isActive && _settled) {
      // Stop where he is: snapping the phase back would be a visible jump.
      _ticker.stop();
    }
  }

  bool get _settled =>
      _run == null &&
      _fading == null &&
      !_dragging &&
      !_petting &&
      _pet < 0.005 &&
      _mix >= 1 &&
      _blinkT < 0 &&
      _drag == Offset.zero &&
      _now > _fingerUntil &&
      (_look - _lookTarget).distance < 0.01;

  Offset _lookTarget = Offset.zero;

  void _onTick(Duration elapsed) {
    var dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0) return;
    // A resumed app hands over a huge gap; take one normal step instead.
    if (dt > 0.1) dt = 1 / 60;
    final now = _now;
    _time += dt;

    if (_ambient) {
      // Ease the loop speed so a mood change reads as intent, not a gear.
      final target = 1 / _loopSeconds(_loopTo);
      _speed += (target - _speed) * (1 - math.exp(-dt * 6));
      _phase = (_phase + dt * _speed) % 1;
      if (_blinkT < 0 && now >= _nextBlink) _blinkT = 0;
      if (_run == null &&
          !_dragging &&
          !_petting &&
          now >= _nextFidget &&
          now > _fingerUntil) {
        _fidget();
      }
    }
    if (_blinkT >= 0) {
      _blinkT += dt / 0.16;
      if (_blinkT >= 1) {
        _blinkT = -1;
        if (_doubleBlink) {
          _doubleBlink = false;
          _nextBlink = now + 0.12;
        } else {
          _doubleBlink = _random.nextDouble() < 0.2;
          _nextBlink = now + 2.4 + _random.nextDouble() * 2.8;
        }
      }
    }
    if (_mix < 1) _mix = math.min(1, _mix + dt / 0.42);

    final run = _run;
    if (run != null) {
      // A held pet stays at the top of its curve until the finger lifts.
      final hold = run.kind == PipAction.petted && _petting && run.u >= 0.5;
      if (!hold) run.t += dt;
      while (run.fired < run.cues.length && run.u >= run.cues[run.fired].$1) {
        final (_, sfx, buzz) = run.cues[run.fired++];
        _feel(sfx, buzz);
      }
      if (run.t >= run.duration) {
        _run = null;
        _nextFidget = now + 6 + _random.nextDouble() * 7;
      }
    }
    final fading = _fading;
    if (fading != null) {
      fading.t += dt;
      _fade -= dt / 0.2;
      if (_fade <= 0 || fading.t >= fading.duration) _fading = null;
    }

    _pet += ((_petting ? 1.0 : 0.0) - _pet) * (1 - math.exp(-dt * 7));
    if (!_petting && _pet < 0.005) _pet = 0;
    if (_petting && now >= _nextPurr) {
      // A slow purr of ticks while a finger rests on him.
      _feel(null, Buzz.tick);
      _nextPurr = now + 0.6;
    }

    if (_dragging) {
      final prev = _drag;
      _drag = Offset.lerp(_drag, _dragTarget, 1 - math.exp(-dt * 18))!;
      _dragVel = (_drag - prev) / dt;
    } else if (_drag != Offset.zero || _dragVel != Offset.zero) {
      // Underdamped spring back to the spot: one overshoot, then rest.
      const k = 220.0;
      const c = 15.0;
      _dragVel += (-_drag * k - _dragVel * c) * dt;
      _drag += _dragVel * dt;
      if (_drag.distance < 0.05 && _dragVel.distance < 0.5) {
        _drag = Offset.zero;
        _dragVel = Offset.zero;
      }
    }
    _stretchVel = Offset.lerp(_stretchVel, _dragVel, 1 - math.exp(-dt * 12))!;
    if (_drag == Offset.zero && _stretchVel.distance < 0.5) {
      _stretchVel = Offset.zero;
    }

    _compose(dt);
    _frame.changed();
    if (!_ambient && _settled) _ticker.stop();
  }

  /// Small unprompted moves so a resting bird looks alive. Silent.
  void _fidget() {
    _nextFidget = _now + 7 + _random.nextDouble() * 7;
    final calm = switch (_loopTo) {
      PipAnimation.idleFloat ||
      PipAnimation.happyBounce ||
      PipAnimation.wobble ||
      PipAnimation.lookAround => true,
      _ => false,
    };
    if (!calm) return;
    final roll = _random.nextDouble();
    final happy =
        _moodTo == PipMood.happy ||
        _moodTo == PipMood.excited ||
        _moodTo == PipMood.full;
    _play(
      roll < 0.6
          ? PipAction.lookAround
          : happy
          ? PipAction.happyBounce
          : PipAction.hop,
      cues: false,
    );
  }

  /// Sound and buzz through [Feel], each throttled so rapid taps never
  /// stack the same sound on itself.
  void _feel(Sfx? sfx, Buzz? buzz) {
    if (!widget.sounds) return;
    final now = _now;
    bool free(Object key, double gap) {
      final last = _lastFeel[key];
      if (last != null && now - last < gap) return false;
      _lastFeel[key] = now;
      return true;
    }

    if (sfx != null) {
      if (!free(sfx, 0.22)) return;
      final buzzOk = buzz != null && free(Buzz, 0.06);
      Feel.play(sfx, haptic: buzzOk, buzzAs: buzz);
    } else if (buzz != null && free(Buzz, 0.06)) {
      Feel.buzz(buzz);
    }
  }

  void _play(PipAction action, {double side = 0, bool cues = true}) {
    if (!mounted) return;
    final current = _run;
    if (current != null) {
      _fading = current;
      _fade = 1;
    }
    var variant = 0;
    if (action == PipAction.poke) {
      // Never the same poke reaction twice in a row.
      variant = _random.nextInt(3);
      if (_lastPoke >= 0 && variant >= _lastPoke) variant++;
      _lastPoke = variant;
    }
    _run = _Run(
      action,
      variant,
      side,
      cues ? _cuesOf(action) : const <(double, Sfx?, Buzz?)>[],
    );
    _wake();
  }

  void _stop() {
    final current = _run;
    if (current == null) return;
    _fading = current;
    _fade = 1;
    _run = null;
    _wake();
  }

  // --- Touch -------------------------------------------------------------

  void _syncRoute() {
    final want = widget.interactive;
    if (want == _routed) return;
    _routed = want;
    final router = GestureBinding.instance.pointerRouter;
    if (want) {
      router.addGlobalRoute(_onPointer);
    } else {
      router.removeGlobalRoute(_onPointer);
      _finger = null;
    }
  }

  /// Every pointer in the app passes here, so his eyes can follow a finger
  /// that is near him without being on him. Cheap: one transform per event.
  void _onPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_finger != null) _fingerUntil = _now + 0.35;
      return;
    }
    if (event is! PointerDownEvent &&
        event is! PointerMoveEvent &&
        event is! PointerHoverEvent) {
      return;
    }
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final local = box.globalToLocal(event.position);
    final side = box.size.shortestSide;
    final d = local - box.size.center(Offset.zero);
    if (d.distance > side * 1.6) {
      if (event is PointerHoverEvent) _fingerUntil = _now;
      return;
    }
    final reach = side * 0.55;
    _finger = Offset(
      (d.dx / reach).clamp(-1.0, 1.0),
      (d.dy / reach).clamp(-1.0, 1.0),
    );
    _fingerUntil = _now + (event is PointerHoverEvent ? 0.6 : 30);
    _wake();
  }

  double _sideOf(Offset local) =>
      ((local.dx / widget.size) - 0.5).clamp(-0.5, 0.5) * 2;

  void _onTapUp(TapUpDetails d) {
    final now = _now;
    final side = _sideOf(d.localPosition);
    final isDouble =
        now - _lastTapAt < 0.32 &&
        (d.localPosition - _lastTapPos).distance < widget.size * 0.25;
    // A second tap upgrades the poke already playing into a hop, so the
    // first tap answers at once instead of waiting out a double-tap timer.
    _lastTapAt = isDouble ? -10 : now;
    _lastTapPos = d.localPosition;
    final action = isDouble ? PipAction.hop : PipAction.poke;
    _play(action, side: side);
    widget.onReact?.call(action);
  }

  void _startPet(Offset local) {
    _petting = true;
    _petSide = _sideOf(local);
    _petStart = _now;
    _nextPurr = _now + 0.55;
    _strokePx = 0;
    _feel(null, Buzz.tick);
    _wake();
  }

  void _strokePet(Offset local, Offset delta) {
    _petSide += (_sideOf(local) - _petSide) * 0.2;
    _strokeWave += delta.dx * 0.05;
    _strokePx += delta.distance;
    if (_strokePx > 26) {
      _strokePx = 0;
      if (_now - (_lastFeel[#stroke] ?? -1) > 0.3) {
        _lastFeel[#stroke] = _now;
        _feel(null, Buzz.tick);
        _nextPurr = _now + 0.6;
      }
    }
  }

  void _endPet() {
    if (!_petting) return;
    final long = _now - _petStart > 0.6;
    _petting = false;
    _stroking = false;
    if (long) {
      _play(PipAction.happyBounce, cues: false);
      _feel(Sfx.chirp, null);
    }
    widget.onReact?.call(PipAction.petted);
  }

  void _onDragStart(DragStartDetails d) {
    _dragging = true;
    _stroking = false;
    _dragPx = Offset.zero;
    _pathPx = 0;
    _dragTarget = _drag;
    _feel(null, Buzz.tick);
    _wake();
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_stroking) {
      _strokePet(d.localPosition, d.delta);
      return;
    }
    _dragPx += d.delta;
    _pathPx += d.delta.distance;
    // Rubbing back and forth over him is stroking, not dragging.
    if (_pathPx > widget.size * 0.9 && _dragPx.distance < widget.size * 0.22) {
      _dragging = false;
      _stroking = true;
      _startPet(d.localPosition);
      return;
    }
    // He follows a little, then less and less: a rubber band, not a leash.
    final raw = _dragPx * _unitsPerPx;
    final len = raw.distance;
    const cap = 46.0;
    final follow = len < 0.001
        ? Offset.zero
        : raw / len * (cap * _tanh(len * 0.55 / cap));
    _dragTarget = Offset(follow.dx, math.min(follow.dy, 12));
  }

  void _onDragEnd(DragEndDetails d) {
    if (_stroking) {
      _endPet();
      return;
    }
    if (!_dragging) return;
    _dragging = false;
    final fling = d.velocity.pixelsPerSecond * _unitsPerPx * 0.2;
    _dragVel += fling.distance > 500 ? fling / fling.distance * 500 : fling;
    if (_drag.distance > 16) {
      _play(PipAction.drop);
    } else {
      _feel(null, Buzz.tick);
    }
    widget.onReact?.call(PipAction.drop);
    _wake();
  }

  void _onDragCancel() {
    if (_stroking) _endPet();
    _dragging = false;
    _wake();
  }

  // --- Pose --------------------------------------------------------------

  /// Builds this frame's pose from moods, loops, one-shots, petting and
  /// the drag spring, all additive on a neutral bird.
  void _compose(double dt) {
    final p = _frame.pose..reset();
    final mix = Curves.easeOutCubic.transform(_mix);
    final phase = _ambient ? _phase : 0.18;

    if (_moodFrom == _moodTo) {
      _moodPose(_moodTo, 1, p, phase);
      p.face(_eyesOf(_moodTo), 1);
    } else {
      _moodPose(_moodFrom, 1 - mix, p, phase);
      _moodPose(_moodTo, mix, p, phase);
      p.face(_eyesOf(_moodFrom), 1);
      p.face(_eyesOf(_moodTo), mix);
    }
    if (_loopFrom == _loopTo) {
      _loopPose(_loopTo, 1, p, phase);
    } else {
      _loopPose(_loopFrom, 1 - mix, p, phase);
      _loopPose(_loopTo, mix, p, phase);
    }

    final fading = _fading;
    if (fading != null) _actionPose(fading, Curves.easeIn.transform(_fade), p);
    final run = _run;
    if (run != null) _actionPose(run, 1, p);
    if (_pet > 0.005) {
      _petPose(_pet, _petSide, p, _time);
      p.tilt += 0.04 * math.sin(_strokeWave) * _pet;
    }

    // Drag: he follows the finger, stretches toward it and along his own
    // speed, and squashes when pushed into the ground.
    p.dx += _drag.dx;
    p.dy += math.min(_drag.dy, 6);
    final press = math.max(0.0, _drag.dy - 6);
    p.sy -= press * 0.008;
    p.sx += press * 0.006;
    var stretch = _stretchVel / 900;
    if (_dragging) stretch += _drag / 320;
    final mag = math.min(0.18, stretch.distance);
    if (mag > 0.002) {
      p.stretch = mag;
      p.stretchAngle = math.atan2(stretch.dy, stretch.dx);
    }

    // Eyes: a nearby finger wins over whatever the pose wanted.
    var target = Offset(p.lookX.clamp(-1.0, 1.0), p.lookY.clamp(-1.0, 1.0));
    final finger = _finger;
    if (finger != null && _now < _fingerUntil) target = finger;
    _lookTarget = target;
    _look = dt == 0
        ? target
        : Offset.lerp(_look, target, 1 - math.exp(-dt * 12))!;
    p.lookX = _look.dx;
    p.lookY = _look.dy;
    p.faceX += _look.dx * 1.8;
    p.faceY += _look.dy * 1.2;
    p.blink = _blinkT < 0 ? 0 : math.sin(math.pi * _blinkT);

    _frame
      ..moodFrom = _moodFrom
      ..moodTo = _moodTo
      ..accFrom = _accFrom
      ..accTo = _accTo
      ..mix = mix
      ..time = _time;
  }

  _Eyes _eyesOf(PipMood m) => switch (m) {
    PipMood.idle => _Eyes.open,
    PipMood.happy ||
    PipMood.excited ||
    PipMood.blushing ||
    PipMood.full ||
    PipMood.levelUp => _Eyes.happy,
    PipMood.sad => _Eyes.sad,
    PipMood.sleepy => _Eyes.shut,
    PipMood.surprised => _Eyes.wide,
    PipMood.angry => _Eyes.angry,
    PipMood.hungry => _Eyes.hungry,
    PipMood.sick => _Eyes.sick,
  };

  /// The resting pose a mood brings, and its floating symbol.
  void _moodPose(PipMood m, double w, _Pose p, double phase) {
    if (w <= 0.001) return;
    switch (m) {
      case PipMood.sad:
        p.dy += 5 * w;
        p.sy -= 0.05 * w;
        p.sx += 0.035 * w;
        p.wings(-0.16 * w);
        p.tilt += 0.05 * w;
        p.lookY += 0.3 * w;
        p.fx(_Fx.brokenHeart, w);
      case PipMood.sick:
        p.dy += 4 * w;
        p.sy -= 0.05 * w;
        p.sx += 0.035 * w;
        p.wings(-0.16 * w);
        p.tilt -= 0.04 * w;
        p.fx(_Fx.sweat, w);
        p.fx(_Fx.icePack, w);
      case PipMood.sleepy:
        p.dy += 3 * w;
        p.sy -= 0.05 * w;
        p.sx += 0.035 * w;
        p.wings(-0.16 * w);
        p.tilt -= 0.04 * w;
        p.fx(_Fx.zzz, w);
      case PipMood.full:
        p.sy -= 0.03 * w;
        p.sx += 0.04 * w;
        p.belly += w;
        p.fx(_Fx.hearts, 0.6 * w);
      case PipMood.hungry:
        p.wingR -= 0.12 * w;
        p.fx(_Fx.seedBubble, w);
      case PipMood.surprised:
        p.wings(0.26 * w);
        p.tilt -= 0.03 * w;
        p.beak += 0.7 * w;
        p.tuftSpike += 0.25 * w;
        p.fx(_Fx.exclaim, w, 1);
      case PipMood.angry:
        p.wings(0.26 * w);
        p.fx(_Fx.anger, w);
      case PipMood.excited:
        p.wings(0.16 * w);
        p.beak += 0.35 * w * math.sin(phase * _tau * 2).abs();
        p.fx(_Fx.ticksHot, w);
      case PipMood.levelUp:
        p.wings(0.16 * w);
        p.crown += w;
        p.fx(_Fx.rays, w);
        p.fx(_Fx.confettiRest, w);
      case PipMood.blushing:
        p.blush += 0.85 * w;
        p.fx(_Fx.hearts, w);
      case PipMood.happy:
        p.fx(_Fx.ticks, w);
      case PipMood.idle:
        break;
    }
  }

  void _loopPose(PipAnimation a, double w, _Pose p, double ph) {
    if (w <= 0.001) return;
    final s1 = math.sin(ph * _tau);
    switch (a) {
      case PipAnimation.idleFloat:
        p.dy += 1.8 * s1 * w;
        p.sy += 0.014 * s1 * w;
        p.sx -= 0.009 * s1 * w;
        p.wings(0.05 * s1 * w);
        p.tuftSwing += 0.06 * math.sin(ph * _tau + 1) * w;
        p.tail += 0.05 * s1 * w;
      case PipAnimation.hop:
        final air = _arc(ph, 0.15, 0.85);
        final ground = _arc(ph, 0.85, 1.0) + _arc(ph, 0.0, 0.15);
        final st = _airStretch(ph, 0.15, 0.85);
        p.dy -= 16 * air * w;
        p.sy += (0.06 * st - 0.08 * ground) * w;
        p.sx += (0.07 * ground - 0.045 * st) * w;
        p.wings(0.35 * air * w);
        p.feet(2.5 * air * w);
        p.tuftSwing -= 0.1 * air * w;
      case PipAnimation.flap:
        p.dy += (-9 - 3 * s1) * w;
        p.wings((0.55 + 0.5 * math.sin(ph * _tau * 3)) * w);
        p.tilt += 0.02 * s1 * w;
        p.feet(-1.5 * w);
        p.tuftSwing += 0.1 * math.sin(ph * _tau * 3) * w;
      case PipAnimation.sleep:
        final breath = 0.026 * s1;
        p.sy += breath * w;
        p.sx -= breath * 0.6 * w;
        p.dy += 1.2 * s1 * w;
        // The head sinks slowly, then lifts with a small jerk.
        final nod = ph < 0.78
            ? _smooth(0, 0.78, ph)
            : 1 - _smooth(0.78, 0.9, ph);
        p.faceY += (2 + 6 * nod) * w;
        p.tilt -= 0.03 * nod * w;
        p.tuftSwing += 0.12 * nod * w;
        p.wings(-0.05 * w);
        p.face(_Eyes.shut, w);
        p.fx(_Fx.zzz, w);
      case PipAnimation.happyBounce:
        final b = math.sin(ph * _tau).abs();
        final contact = math.pow(1 - b, 6).toDouble();
        p.dy -= 7 * b * w;
        p.sy += (0.03 * b - 0.05 * contact) * w;
        p.sx += (0.04 * contact - 0.02 * b) * w;
        p.tilt += 0.045 * s1 * w;
        p.wings(0.18 * b * w);
        p.tuftSwing += 0.08 * math.cos(ph * _tau) * w;
        p.tail += 0.12 * s1 * w;
      case PipAnimation.lookAround:
        final x = _keys(ph, const [
          (0, 0),
          (0.1, -1),
          (0.4, -1),
          (0.5, 1),
          (0.8, 1),
          (0.9, 0),
          (1, 0),
        ]);
        p.lookX += x * w;
        p.faceX += 5 * x * w;
        p.tilt += 0.03 * x * w;
        p.dy += 1.5 * s1 * w;
        p.sy += 0.012 * s1 * w;
      case PipAnimation.droop:
        p.dy += (4 + 1.0 * s1) * w;
        p.sy += (-0.04 + 0.012 * s1 + 0.02 * _arc(ph, 0.35, 0.75)) * w;
        p.sx += 0.03 * w;
        p.faceY += 3 * w;
        p.lookY += 0.45 * w;
        p.wings(-0.12 * w);
        p.tilt += 0.025 * s1 * w;
        p.tuftSwing += 0.2 * w;
      case PipAnimation.hungry:
        final tap = math.sin(ph * _tau * 2).abs();
        p.wingL += (-0.45 - 0.3 * tap) * w;
        p.beak += (0.5 + 0.35 * math.sin(ph * _tau * 2).abs()) * w;
        p.lookY -= 0.5 * w;
        p.lookX += 0.4 * w;
        p.dy += 1.5 * s1 * w;
        p.face(_Eyes.hungry, w * 0.6);
      case PipAnimation.wobble:
        p.tilt += 0.07 * s1 * w;
        p.dx += 2.5 * s1 * w;
        p.sx += 0.035 * w;
        p.sy -= (0.02 + 0.01 * math.cos(ph * _tau).abs()) * w;
        p.footL += 2 * math.max(0.0, s1) * w;
        p.footR += 2 * math.max(0.0, -s1) * w;
      case PipAnimation.shiver:
        final tr = math.sin(ph * _tau * 9);
        p.dx += 1.3 * tr * w;
        p.sy -= 0.03 * w;
        p.wings((-0.22 + 0.04 * tr) * w);
        p.tuftSwing += 0.05 * tr * w;
        p.faceY += 2 * w;
      case PipAnimation.puff:
        final tr = math.sin(ph * _tau * 8);
        p.puff += (0.06 + 0.015 * s1.abs()) * w;
        p.dx += 0.7 * tr * w;
        p.tuftSpike += 0.35 * w;
        p.wings(0.2 * w);
        p.footL += 3 * math.max(0.0, math.sin(ph * _tau * 2)) * w;
      case PipAnimation.dance:
        _dancePose(ph, w, p);
    }
  }

  void _dancePose(double ph, double w, _Pose p) {
    final sway = math.sin(ph * _tau);
    p.dx += 9 * sway * w;
    p.tilt += 0.12 * sway * w;
    p.dy -= 6 * math.sin(ph * _tau * 2).abs() * w;
    p.footL += 6 * math.max(0.0, sway) * w;
    p.footR += 6 * math.max(0.0, -sway) * w;
    p.wingL += (0.25 + 0.6 * math.max(0.0, sway)) * w;
    p.wingR += (0.25 + 0.6 * math.max(0.0, -sway)) * w;
    p.faceX += 3 * sway * w;
    p.tuftSwing += 0.15 * math.cos(ph * _tau * 2) * w;
    p.tail += 0.2 * sway * w;
    p.face(_Eyes.happy, w);
    p.fx(_Fx.notes, w);
  }

  void _petPose(double k, double side, _Pose p, double time) {
    p.blush += k;
    p.face(_Eyes.happy, k * 0.95);
    // Leans into the hand and squishes a little under it.
    p.tilt += 0.07 * side * k;
    p.sy -= 0.04 * k;
    p.sx += 0.03 * k;
    p.tuftSwing += 0.2 * side * k;
    p.tuftSpike -= 0.2 * k;
    p.wings((0.12 + 0.06 * math.sin(time * _tau * 4)) * k);
    p.tail += 0.15 * math.sin(time * _tau * 2) * k;
    p.fx(_Fx.hearts, k);
  }

  void _actionPose(_Run r, double w, _Pose p) {
    final t = r.t;
    final d = r.duration;
    final u = r.u;
    // Every one-shot eases its last few frames to nothing, so an ending
    // never pops even where its own curve has not quite settled.
    w *= 1 - _smooth(0.93, 1.0, u);
    if (w <= 0.001) return;
    switch (r.kind) {
      case PipAction.hop:
        _jump(p, w, u, t, d, up: 0.17, down: 0.62, height: 30);
      case PipAction.fly:
        final crouch = _arc(u, 0, 0.08);
        final up = _smooth(0.06, 0.25, u) * (1 - _smooth(0.74, 0.88, u));
        final v = _seg(u, 0.25, 0.74);
        final inLoop = u > 0.25 && u < 0.74 ? 1.0 : 0.0;
        p.dx += 26 * math.sin(v * _tau) * inLoop * w;
        p.dy += (-34 * up - 20 * (1 - math.cos(v * _tau)) * inLoop) * w;
        p.tilt += 0.2 * math.sin(v * _tau + math.pi / 2) * inLoop * w;
        final flapping = _window(u, 0.05, 0.9, 0.05);
        p.wings((0.7 + 0.6 * math.sin(t * _tau * 7)) * flapping * w);
        p.sy += (0.08 * _arc(u, 0.06, 0.2) - 0.12 * crouch) * w;
        p.sx += 0.1 * crouch * w;
        p.feet(2 * up * w);
        p.tail += 0.25 * math.sin(t * _tau * 3.5) * up * w;
        _land(p, w, t - 0.88 * d);
        p.face(_Eyes.happy, _window(u, 0.1, 0.85) * w);
      case PipAction.happyBounce:
        final b = math.sin(3 * math.pi * u).abs() * (1 - 0.45 * u);
        final contact =
            math.pow(1 - math.sin(3 * math.pi * u).abs(), 6).toDouble() *
            _smooth(0, 0.08, u);
        p.dy -= 14 * b * w;
        p.sy += (0.05 * b - 0.09 * contact) * w;
        p.sx += (0.07 * contact - 0.03 * b) * w;
        p.wings(0.45 * b * w);
        p.tuftSwing += 0.12 * math.sin(6 * math.pi * u) * w;
        p.tail += 0.2 * math.sin(6 * math.pi * u) * w;
        final e = _window(u, 0, 1, 0.1);
        p.face(_Eyes.happy, e * w);
        p.blush += 0.35 * e * w;
      case PipAction.spin:
        _jump(p, w, u, t, d, up: 0.14, down: 0.72, height: 38);
        final turn = Curves.easeInOutCubic.transform(_seg(u, 0.16, 0.7));
        p.spin += ((turn * _tau) % _tau) * w;
        final e = _window(u, 0.14, 0.8, 0.06);
        p.face(_Eyes.squeeze, e * w);
        p.beak += 0.3 * _arc(u, 0.14, 0.72) * w;
        p.fx(_Fx.whirl, _window(u, 0.18, 0.7, 0.08) * w, u);
      case PipAction.sadDroop:
        final e = _window(u, 0, 1, 0.25);
        p.dy += 9 * e * w;
        p.sy += (-0.08 * e + 0.03 * _arc(u, 0.3, 0.6)) * w;
        p.sx += 0.05 * e * w;
        p.faceY += 5 * e * w;
        p.lookY += 0.7 * e * w;
        p.lookX -= 0.2 * e * w;
        p.wings(-0.3 * e * w);
        p.tilt += 0.06 * e * w;
        p.tuftSwing += 0.25 * e * w;
        p.face(_Eyes.sad, e * w);
        p.fx(_Fx.brokenHeart, e * w);
      case PipAction.doze:
        final e = _window(u, 0, 0.82, 0.15);
        final k = _seg(u, 0, 0.8) * 2;
        final frac = k % 1;
        final nod = frac < 0.8
            ? _smooth(0, 0.8, frac)
            : 1 - _smooth(0.8, 1, frac);
        p.faceY += 7 * nod * e * w;
        p.dy += 2 * e * w;
        p.sy += 0.02 * math.sin(t * _tau / 1.6) * e * w;
        p.tilt -= 0.04 * nod * e * w;
        p.tuftSwing += 0.15 * nod * e * w;
        p.face(_Eyes.shut, e * w);
        p.fx(_Fx.zzz, e * w);
        final wake = _arc(u, 0.8, 0.95);
        p.dy -= 8 * wake * w;
        p.wings(0.4 * wake * w);
        p.tuftSpike += 0.3 * wake * w;
        p.face(_Eyes.wide, _window(u, 0.8, 1, 0.04) * w);
      case PipAction.surprised:
        final jump = _arc(u, 0, 0.38);
        p.dy -= 24 * jump * w;
        p.sy += 0.16 * _arc(u, 0, 0.2) * w;
        p.sx -= 0.1 * _arc(u, 0, 0.2) * w;
        _land(p, w, t - 0.38 * d);
        final e = _smooth(0, 0.05, u) * (1 - _smooth(0.6, 0.9, u));
        p.wings(0.8 * e * w);
        p.tuftSpike += 0.5 * e * w;
        p.beak += 0.8 * e * w;
        p.face(_Eyes.wide, e * w);
        p.fx(_Fx.exclaim, e * w, _seg(u, 0, 0.3));
      case PipAction.angry:
        final e = _window(u, 0, 1, 0.15);
        p.puff += 0.12 * e * w;
        p.dx += 1.4 * math.sin(t * _tau * 13) * e * w;
        p.footL += 6 * math.max(0.0, math.sin(t * _tau * 3)) * e * w;
        p.footR += 6 * math.max(0.0, -math.sin(t * _tau * 3)) * e * w;
        p.wings(0.35 * e * w);
        p.tuftSpike += 0.5 * e * w;
        p.face(_Eyes.angry, e * w);
        p.fx(_Fx.anger, e * w);
      case PipAction.blush:
        final e = _window(u, 0, 1, 0.18);
        p.blush += e * w;
        p.face(_Eyes.happy, e * w);
        p.lookX -= 0.7 * e * w;
        p.lookY += 0.35 * e * w;
        p.faceX -= 5 * e * w;
        p.tilt -= (0.05 + 0.03 * math.sin(t * _tau * 1.5)) * e * w;
        p.wings(-0.35 * e * w);
        p.footL += 3 * math.max(0.0, math.sin(t * _tau * 2)) * e * w;
        p.fx(_Fx.hearts, e * w);
      case PipAction.hungry:
        final e = _window(u, 0, 1, 0.12);
        final tap = math.sin(t * _tau * 2.5).abs();
        p.wingL += (-0.55 - 0.35 * tap) * e * w;
        p.beak += (0.55 + 0.35 * math.sin(t * _tau * 2).abs()) * e * w;
        p.lookY -= 0.5 * e * w;
        p.lookX += 0.4 * e * w;
        p.dy += 1.5 * math.sin(t * _tau) * e * w;
        p.face(_Eyes.hungry, e * w);
        p.fx(_Fx.seedBubble, e * w);
      case PipAction.eat:
        var peck = 0.0;
        var open = 0.0;
        for (final at in _pecks) {
          peck += _arc(u, at - 0.07, at + 0.05);
          open += _arc(u, at - 0.13, at - 0.01);
        }
        p.dy += 7 * peck * w;
        p.sy += (-0.1 * peck) * w;
        p.sx += 0.06 * peck * w;
        p.faceY += 9 * peck * w;
        p.beak += 0.75 * open * w;
        final look = _window(u, 0.08, 0.76);
        p.lookY += 0.8 * look * w;
        p.face(_Eyes.open, look * w);
        final after = _window(u, 0.76, 1, 0.08);
        p.face(_Eyes.happy, after * w);
        p.tilt += 0.05 * math.sin(t * _tau * 3) * after * w;
        p.sx += 0.03 * after * w;
        p.belly += after * w;
        p.fx(_Fx.seeds, w, u);
      case PipAction.full:
        final e = _window(u, 0, 1, 0.15);
        p.tilt += 0.08 * math.sin(t * _tau * 1.6) * e * w;
        p.dx += 3 * math.sin(t * _tau * 1.6) * e * w;
        p.sx += 0.05 * e * w;
        p.sy -= 0.03 * e * w;
        p.belly += e * w;
        p.wingL -= 0.4 * _arc(u, 0.3, 0.5) * w;
        p.face(_Eyes.happy, e * w);
        p.fx(_Fx.hearts, 0.6 * e * w);
      case PipAction.shiver:
        final e = _window(u, 0, 1, 0.12);
        final tr = math.sin(t * _tau * 11);
        p.dx += 1.6 * tr * e * w;
        p.sy -= 0.04 * e * w;
        p.sx += 0.02 * e * w;
        p.wings((-0.28 + 0.05 * tr) * e * w);
        p.tuftSwing += 0.06 * tr * e * w;
        p.face(_Eyes.squeeze, 0.8 * e * w);
        p.fx(_Fx.sweat, e * w);
      case PipAction.levelUp:
        _jump(p, w, u, t, d, up: 0.1, down: 0.42, height: 32);
        // The crown shrinks away if he already wears one, then pops on.
        final pop = u < 0.22
            ? 1 - _smooth(0.1, 0.22, u)
            : const ElasticOutCurve(0.5).transform(_seg(u, 0.22, 0.42));
        p.crown += _smooth(0.2, 0.23, u) * w;
        p.crownPop = 1 + (pop - 1) * w;
        p.fx(_Fx.burst, w, _seg(u, 0.22, 0.7));
        p.fx(_Fx.confetti, w, _seg(u, 0.22, 1));
        final proud = _window(u, 0.45, 1, 0.1);
        p.sx += 0.04 * proud * w;
        p.wings((0.35 + 0.15 * math.sin(t * _tau * 3)) * proud * w);
        p.face(_Eyes.happy, _window(u, 0.2, 1, 0.08) * w);
      case PipAction.dance:
        _dancePose(t / 0.85, _window(u, 0, 1, 0.08) * w, p);
      case PipAction.wave:
        final e = _window(u, 0, 1, 0.15);
        p.wingR += (2.7 + 0.35 * math.sin(t * _tau * 3)) * e * w;
        p.tilt += 0.05 * e * w;
        p.face(_Eyes.happy, e * w);
        p.beak += 0.3 * _arc(u, 0.1, 0.5) * w;
        p.lookX += 0.2 * e * w;
        p.faceX += 2 * e * w;
        p.dy -= 2 * math.sin(t * _tau * 1.5).abs() * e * w;
      case PipAction.coin:
        _jump(p, w, u, t, d, up: 0.3, down: 0.55, height: 18, crouch: 0.1);
        final c = _coinAt(u);
        final watch = _window(u, 0, 0.5, 0.08);
        p.lookX += ((c.dx - 100) / 70).clamp(-1.0, 1.0) * watch * w;
        p.lookY += ((c.dy - 99) / 70).clamp(-1.0, 1.0) * watch * w;
        p.face(_Eyes.happy, _window(u, 0.45, 1, 0.06) * w);
        p.fx(_Fx.coin, w, u);
      case PipAction.petted:
        _petPose(_window(u, 0, 1, 0.2) * w, r.side, p, t);
      case PipAction.poke:
        _pokePose(r, w, p);
      case PipAction.lookAround:
        final e = _window(u, 0, 1, 0.1);
        final x = _keys(u, const [
          (0, 0),
          (0.12, -1),
          (0.4, -1),
          (0.52, 1),
          (0.8, 1),
          (0.92, 0),
          (1, 0),
        ]);
        p.lookX += x * e * w;
        p.lookY -= 0.15 * e * w;
        p.faceX += 6 * x * e * w;
        p.tilt += 0.035 * x * e * w;
      case PipAction.drop:
        p.sy += 0.08 * _arc(t, 0, 0.14) * w;
        p.sx -= 0.05 * _arc(t, 0, 0.14) * w;
        _land(p, w * 1.4, t - 0.14);
        p.face(_Eyes.squeeze, _window(u, 0, 0.35, 0.04) * w);
        p.wings(0.4 * _arc(u, 0, 0.35) * w);
    }
  }

  void _pokePose(_Run r, double w, _Pose p) {
    final t = r.t;
    final u = r.u;
    switch (r.variant) {
      case 0:
        // Squish: flattens where he was poked and springs back.
        final f = _landing(t);
        p.sy -= 0.14 * f * w;
        p.sx += 0.11 * f * w;
        p.tilt -= 0.06 * r.side * f * w;
        p.face(_Eyes.squeeze, _window(u, 0, 0.55, 0.05) * w);
        p.beak += 0.3 * _window(u, 0, 0.5, 0.05) * w;
      case 1:
        // Giggle: a ticklish wiggle.
        final e = _window(u, 0, 1, 0.12);
        final g = math.sin(t * _tau * 5);
        p.tilt += 0.1 * g * e * w;
        p.dy -= 3 * g.abs() * e * w;
        p.face(_Eyes.happy, e * w);
        p.blush += 0.45 * e * w;
        p.beak += 0.35 * g.abs() * e * w;
      case 2:
        // Huff: puffs up and leans away from the finger.
        final e = _window(u, 0, 1, 0.12);
        p.puff += 0.07 * e * w;
        p.dx -= 4 * r.side * e * w;
        p.tilt -= 0.05 * r.side * e * w;
        p.tuftSpike += 0.4 * e * w;
        p.face(_Eyes.angry, e * w);
        p.fx(_Fx.anger, 0.7 * e * w);
      default:
        // Startle: a little jump with wide eyes.
        final jump = _arc(u, 0, 0.35);
        p.dy -= 12 * jump * w;
        _land(p, w * 0.7, t - 0.35 * r.duration);
        final e = _window(u, 0, 0.6, 0.04);
        p.wings(0.7 * e * w);
        p.tuftSpike += 0.45 * e * w;
        p.face(_Eyes.wide, e * w);
        p.beak += 0.5 * e * w;
        p.fx(_Fx.exclaim, 0.8 * e * w, _seg(u, 0, 0.3));
    }
  }

  /// Crouch, airborne arc with stretch, and a landing squash.
  void _jump(
    _Pose p,
    double w,
    double u,
    double t,
    double d, {
    required double up,
    required double down,
    required double height,
    double crouch = 0.2,
  }) {
    final c = _arc(u, math.max(0, up - crouch), up + 0.03);
    final air = _arc(u, up, down);
    final st = _airStretch(u, up, down);
    p.dy -= height * air * w;
    p.sy += (-0.12 * c + 0.09 * st) * w;
    p.sx += (0.1 * c - 0.07 * st) * w;
    p.wings(0.55 * air * w);
    p.feet(3 * air * w);
    p.tuftSwing -= 0.15 * air * w;
    p.tail += 0.2 * air * w;
    _land(p, w, t - down * d);
  }

  void _land(_Pose p, double w, double since) {
    final f = _landing(since);
    p.sy -= 0.15 * f * w;
    p.sx += 0.12 * f * w;
  }

  @override
  Widget build(BuildContext context) {
    final body = Nest.partnerA(context);
    Widget bird = RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(
          painter: _PipPainter(
            frame: _frame,
            showShadow: widget.showShadow,
            body: body,
            wing: Color.lerp(body, Nest.cobaltDeep, 0.28)!,
            beak: Nest.partnerB(context),
          ),
        ),
      ),
    );
    if (widget.interactive) {
      bird = RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                () => TapGestureRecognizer(debugOwner: this),
                (r) => r.onTapUp = _onTapUp,
              ),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: const Duration(milliseconds: 380),
                  debugOwner: this,
                ),
                (r) => r
                  ..onLongPressStart = (d) {
                    _lastPetPos = d.localPosition;
                    _startPet(d.localPosition);
                  }
                  ..onLongPressMoveUpdate = (d) {
                    final from = _lastPetPos ?? d.localPosition;
                    _lastPetPos = d.localPosition;
                    _strokePet(d.localPosition, d.localPosition - from);
                  }
                  ..onLongPressEnd = ((_) => _endPet())
                  ..onLongPressCancel = _endPet,
              ),
          _PipPanRecognizer:
              GestureRecognizerFactoryWithHandlers<_PipPanRecognizer>(
                () => _PipPanRecognizer(debugOwner: this),
                (r) => r
                  ..onStart = _onDragStart
                  ..onUpdate = _onDragUpdate
                  ..onEnd = _onDragEnd
                  ..onCancel = _onDragCancel,
              ),
        },
        child: bird,
      );
    }
    return Semantics(
      image: !widget.interactive,
      button: widget.interactive,
      label:
          'The bird, ${widget.mood.label.toLowerCase()}'
          '${widget.interactive ? '. Tap to poke him, hold to pet him.' : ''}',
      onTap: widget.interactive ? () => _play(PipAction.poke) : null,
      onLongPress: widget.interactive ? () => _play(PipAction.petted) : null,
      child: bird,
    );
  }
}

/// A pan that claims the pointer at the normal touch slop rather than
/// twice it, so dragging Pip inside a scrolling page drags Pip instead of
/// losing the gesture to the list.
class _PipPanRecognizer extends PanGestureRecognizer {
  _PipPanRecognizer({super.debugOwner});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved.abs() >
      computeHitSlop(pointerDeviceKind, gestureSettings);
}

// --- Pose and frame ------------------------------------------------------

enum _Eyes { open, happy, shut, sad, wide, angry, squeeze, hungry, sick }

/// Floating symbols and props. Each has a weight and, where it plays out
/// over a one-shot, a progress.
enum _Fx {
  ticks,
  ticksHot,
  hearts,
  brokenHeart,
  exclaim,
  anger,
  seedBubble,
  zzz,
  notes,
  rays,
  burst,
  confetti,
  confettiRest,
  coin,
  seeds,
  sweat,
  icePack,
  whirl,
}

/// One frame of Pip, as additive offsets from a neutral bird standing
/// still. Painter units: the bird is drawn in a 200 by 200 box.
class _Pose {
  double dx = 0, dy = 0, sx = 0, sy = 0, tilt = 0, spin = 0, puff = 0;
  double wingL = 0, wingR = 0, footL = 0, footR = 0, tail = 0;
  double tuftSwing = 0, tuftSpike = 0;
  double faceX = 0, faceY = 0, lookX = 0, lookY = 0;
  double beak = 0, blush = 0, belly = 0, blink = 0;
  double crown = 0, crownPop = 1;
  double stretch = 0, stretchAngle = 0;

  final eyes = <_Eyes>[];
  final eyeW = <double>[];
  final fxW = List<double>.filled(_Fx.values.length, 0);
  final fxT = List<double>.filled(_Fx.values.length, 0);

  void reset() {
    dx = dy = sx = sy = tilt = spin = puff = 0;
    wingL = wingR = footL = footR = tail = tuftSwing = tuftSpike = 0;
    faceX = faceY = lookX = lookY = beak = blush = belly = blink = 0;
    crown = 0;
    crownPop = 1;
    stretch = stretchAngle = 0;
    eyes.clear();
    eyeW.clear();
    fxW.fillRange(0, fxW.length, 0);
    fxT.fillRange(0, fxT.length, 0);
  }

  void wings(double a) {
    wingL += a;
    wingR += a;
  }

  void feet(double lift) {
    footL += lift;
    footR += lift;
  }

  /// Lays an expression over the ones already there, by weight, so eyes
  /// dissolve from one shape to the next instead of swapping.
  void face(_Eyes e, double w) {
    if (w <= 0.001) return;
    final k = w > 1 ? 1.0 : w;
    for (var i = 0; i < eyeW.length; i++) {
      eyeW[i] *= 1 - k;
    }
    final i = eyes.indexOf(e);
    if (i >= 0) {
      eyeW[i] += k;
    } else {
      eyes.add(e);
      eyeW.add(k);
    }
  }

  void fx(_Fx f, double w, [double progress = 0]) {
    if (w <= 0.001) return;
    fxW[f.index] = math.min(1, fxW[f.index] + w);
    fxT[f.index] = math.max(fxT[f.index], progress);
  }

  double weightOf(_Fx f) => fxW[f.index];
  double progressOf(_Fx f) => fxT[f.index];
}

/// What the painter reads each frame. A ChangeNotifier so the painter
/// repaints on its own without the widget rebuilding.
class _PipFrame extends ChangeNotifier {
  final pose = _Pose();
  PipMood moodFrom = PipMood.happy;
  PipMood moodTo = PipMood.happy;
  PipAccessory accFrom = PipAccessory.none;
  PipAccessory accTo = PipAccessory.none;
  double mix = 1;
  double time = 0;

  void changed() => notifyListeners();

  double mood(PipMood m) {
    if (moodFrom == moodTo) return m == moodTo ? 1 : 0;
    var w = 0.0;
    if (moodFrom == m) w += 1 - mix;
    if (moodTo == m) w += mix;
    return w;
  }

  double accessory(PipAccessory a) {
    if (accFrom == accTo) return a == accTo ? 1 : 0;
    var w = 0.0;
    if (accFrom == a) w += 1 - mix;
    if (accTo == a) w += mix;
    return w;
  }
}

// --- Curves --------------------------------------------------------------

const _tau = math.pi * 2;
const _pecks = [0.22, 0.45, 0.68];

double _c01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

double _seg(double u, double a, double b) => _c01((u - a) / (b - a));

double _smooth(double a, double b, double u) {
  final t = _seg(u, a, b);
  return t * t * (3 - 2 * t);
}

/// 0 outside [a, b], 1 inside, with smooth edges of width [edge].
double _window(double u, double a, double b, [double edge = 0.12]) =>
    _smooth(a, a + edge, u) * (1 - _smooth(b - edge, b, u));

/// A half sine from [a] to [b]: 0, up to 1, back to 0.
double _arc(double u, double a, double b) =>
    u <= a || u >= b ? 0 : math.sin(math.pi * (u - a) / (b - a));

/// Stretch while airborne: most at take-off and touch-down, none at the top.
double _airStretch(double u, double a, double b) {
  if (u <= a || u >= b) return 0;
  final v = (u - a) / (b - a);
  final span = b - a;
  return math.cos(math.pi * v).abs() *
      _smooth(a, a + span * 0.15, u) *
      (1 - _smooth(b - span * 0.12, b, u));
}

/// A landing squash [s] seconds after touch-down: down, a rebound, rest.
/// Peaks near 1 at about 90 ms.
double _landing(double s) =>
    s <= 0 ? 0 : math.exp(-9 * s) * math.sin(_tau * 2.2 * s) * 2.4;

double _tanh(double x) {
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// Smoothly interpolated keyframes (time, value), times ascending.
double _keys(double u, List<(double, double)> k) {
  if (u <= k.first.$1) return k.first.$2;
  for (var i = 1; i < k.length; i++) {
    final (t1, v1) = k[i];
    if (u <= t1) {
      final (t0, v0) = k[i - 1];
      final f = _smooth(t0, t1, u);
      return v0 + (v1 - v0) * f;
    }
  }
  return k.last.$2;
}

/// Where the falling coin is at progress [u] of the coin one-shot:
/// a curve from the top right into the top of his head.
Offset _coinAt(double u) {
  final v = Curves.easeIn.transform(_seg(u, 0, 0.45));
  const a = Offset(190, -36);
  const c = Offset(150, -48);
  const b = Offset(100, 14);
  final m = 1 - v;
  return a * (m * m) + c * (2 * m * v) + b * (v * v);
}

// --- Shapes --------------------------------------------------------------

/// Paths that never change, built once for every Pip on screen.
abstract final class _Shapes {
  static final Path body = Path()
    ..moveTo(100, 38)
    ..cubicTo(146, 38, 172, 74, 172, 116)
    ..cubicTo(172, 158, 142, 184, 100, 184)
    ..cubicTo(58, 184, 28, 158, 28, 116)
    ..cubicTo(28, 74, 54, 38, 100, 38)
    ..close();

  /// The darker crescent on the lower right, where his body turns away.
  static final Path bodyShade = Path.combine(
    PathOperation.difference,
    body,
    body.shift(const Offset(-12, -14)),
  );

  /// White face and belly in one patch, with a peak of cobalt between
  /// the eyes.
  static final Path belly = Path()
    ..moveTo(100, 74)
    ..cubicTo(93, 63, 72, 60, 61, 69)
    ..cubicTo(50, 78, 46, 94, 47, 108)
    ..cubicTo(45, 124, 48, 146, 62, 162)
    ..cubicTo(74, 174, 88, 177, 100, 177)
    ..cubicTo(112, 177, 126, 174, 138, 162)
    ..cubicTo(152, 146, 155, 124, 153, 108)
    ..cubicTo(154, 94, 150, 78, 139, 69)
    ..cubicTo(128, 60, 107, 63, 100, 74)
    ..close();

  static final Path bellyShade = Path.combine(
    PathOperation.difference,
    belly,
    belly.shift(const Offset(-7, -10)),
  );

  /// Left wing, hanging from its shoulder at (46, 114): a small rounded
  /// paddle low on his side, so it never covers the cheeks.
  static final Path wing = Path()
    ..moveTo(46, 106)
    ..cubicTo(35, 105, 26, 121, 28, 141)
    ..cubicTo(29, 154, 37, 161, 46, 158)
    ..cubicTo(56, 152, 59, 130, 56, 116)
    ..cubicTo(54, 109, 51, 106, 46, 106)
    ..close();

  static final Path wingTip = Path.combine(
    PathOperation.intersect,
    wing,
    Path()..addOval(
      Rect.fromCenter(center: const Offset(36, 161), width: 36, height: 30),
    ),
  );

  static final Path wingLine = Path()
    ..moveTo(49, 118)
    ..quadraticBezierTo(40, 131, 42, 147);

  /// Three rounded toes in one outline.
  static final Path foot = () {
    var p = Path()
      ..addOval(
        Rect.fromCenter(center: const Offset(-10, 0), width: 13, height: 11),
      );
    for (final r in [
      Rect.fromCenter(center: const Offset(0, 2), width: 14, height: 12),
      Rect.fromCenter(center: const Offset(10, 0), width: 13, height: 11),
    ]) {
      p = Path.combine(PathOperation.union, p, Path()..addOval(r));
    }
    return p;
  }();

  static final List<Path> tufts = [
    _feather(25, 6),
    _feather(36, 7.5),
    _feather(22, 5.5),
  ];

  static final Path tailFeather = _feather(30, 7);

  /// A feather standing up from its root at the origin, curling right.
  static Path _feather(double l, double w) => Path()
    ..moveTo(-w, 4)
    ..cubicTo(-w * 1.2, -l * 0.45, -w * 0.3, -l * 0.9, w * 0.6, -l)
    ..cubicTo(w * 0.9, -l * 0.6, w, -l * 0.3, w, 4)
    ..close();

  static final Path heart = () {
    const s = 1.0;
    return Path()
      ..moveTo(0, s * 0.85)
      ..cubicTo(-s * 1.25, 0, -s * 0.7, -s, 0, -s * 0.3)
      ..cubicTo(s * 0.7, -s, s * 1.25, 0, 0, s * 0.85)
      ..close();
  }();
}

// --- Painter -------------------------------------------------------------

class _PipPainter extends CustomPainter {
  _PipPainter({
    required this.frame,
    required this.showShadow,
    required this.body,
    required this.wing,
    required this.beak,
  }) : super(repaint: frame);

  final _PipFrame frame;
  final bool showShadow;
  final Color body;
  final Color wing;
  final Color beak;

  static const ink = Nest.n900;
  static const face = Nest.n0;

  _Pose get p => frame.pose;

  // Colours for this paint, drained toward grey while he is sick.
  late Color _body;
  late Color _wing;
  late Color _shade;
  late Color _shine;
  late Color _tip;

  Paint _fill(Color color, [double opacity = 1]) => Paint()
    ..color = opacity >= 1
        ? color
        : color.withValues(alpha: color.a * opacity.clamp(0.0, 1.0));

  Paint _stroke(Color color, double width, [double opacity = 1]) =>
      _fill(color, opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

  void _shape(
    Canvas c,
    Path path,
    Color color, {
    bool outline = true,
    double opacity = 1,
    double width = 4.2,
  }) {
    c.drawPath(path, _fill(color, opacity));
    if (outline) c.drawPath(path, _stroke(ink, width, opacity));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sick = frame.mood(PipMood.sick);
    Color sicken(Color c) =>
        sick == 0 ? c : Color.lerp(c, Nest.n400, 0.4 * sick)!;
    _body = sicken(body);
    _wing = sicken(wing);
    _shade = sicken(Color.lerp(body, Nest.cobaltDeep, 0.4)!);
    _shine = sicken(Color.lerp(body, Nest.n0, 0.3)!);
    _tip = sicken(Color.lerp(body, Nest.cobaltDeep, 0.62)!);

    // 214 units across leaves headroom above the 200 unit bird for hops.
    final s = math.min(size.width, size.height) / 214;
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, size.height - 202 * s);
    canvas.scale(s);

    final lift = _c01(-p.dy / 60);
    final rays = p.weightOf(_Fx.rays);
    if (rays > 0.01) _levelRays(canvas, rays);
    final burst = p.weightOf(_Fx.burst);
    if (burst > 0.01) _burst(canvas, burst, p.progressOf(_Fx.burst));

    // A slow, warm halo in his brighter moods. It breathes with him and
    // sits behind the body, so the room around him feels alive too.
    final glow =
        frame.mood(PipMood.happy) * 0.45 +
        frame.mood(PipMood.full) * 1.0 +
        frame.mood(PipMood.excited) * 0.8 +
        frame.mood(PipMood.blushing) * 0.6 +
        frame.mood(PipMood.levelUp) * 0.9;
    if (glow > 0.01) {
      final pulse = 0.9 + 0.1 * math.sin(frame.time * _tau * 0.4);
      final c = Offset(100 + p.dx, 108 + p.dy);
      final r = 96 * pulse;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              beak.withValues(alpha: 0.16 * glow),
              beak.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }

    // Ground shadow stays on the ground and shrinks as he leaves it.
    if (showShadow) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(100 + p.dx * 0.3, 192),
          width: (112 + p.sx * 60) * (1 - lift * 0.35),
          height: 12 * (1 - lift * 0.3),
        ),
        _fill(ink.withValues(alpha: 0.13 - lift * 0.05)),
      );
    }

    canvas.save();
    canvas.translate(p.dx, p.dy);
    if (p.stretch > 0) {
      // Squash and stretch along the drag, about his middle.
      canvas.translate(100, 112);
      canvas.rotate(p.stretchAngle);
      canvas.scale(1 + p.stretch, 1 - p.stretch * 0.7);
      canvas.rotate(-p.stretchAngle);
      canvas.translate(-100, -112);
    }
    // Squash, stretch and tilt about the feet so the ground stays planted.
    canvas.translate(100, 186);
    canvas.rotate(p.tilt);
    canvas.scale(1 + p.sx + p.puff, 1 + p.sy + p.puff * 0.8);
    canvas.translate(-100, -186);
    if (p.spin != 0) {
      canvas.translate(100, 112);
      canvas.rotate(p.spin);
      canvas.translate(-100, -112);
    }
    _bird(canvas);
    canvas.restore();

    _front(canvas);
    canvas.restore();
  }

  void _bird(Canvas canvas) {
    final crownW = math.min(1.0, frame.accessory(PipAccessory.crown) + p.crown);
    final hatW = frame.accessory(PipAccessory.hat) * (1 - math.min(1, p.crown));
    final backpack = frame.accessory(PipAccessory.backpack);
    final scarf = frame.accessory(PipAccessory.scarf);
    final glasses = frame.accessory(PipAccessory.glasses);
    final ice = p.weightOf(_Fx.icePack);

    _tail(canvas);
    if (backpack > 0.01) _backpack(canvas, backpack);
    if (p.puff > 0.01) _puffFlicks(canvas, _c01(p.puff / 0.12));

    // Head space: tufts, hats and crowns move a little with the face, which
    // reads as the head turning on a round body.
    canvas.save();
    canvas.translate(p.faceX * 0.45, p.faceY * 0.45);
    final tufts = 1.0 - math.min(1.0, crownW + hatW + ice);
    if (tufts > 0.01) _tufts(canvas, tufts);
    canvas.restore();

    _feet(canvas);
    _bodyShape(canvas);
    if (backpack > 0.01) _backpackStrap(canvas, backpack);
    if (scarf > 0.01) _scarfBand(canvas, scarf);

    _wingShape(canvas, p.wingL, left: true);
    _wingShape(canvas, p.wingR, left: false);
    if (scarf > 0.01) _scarfTail(canvas, scarf);

    canvas.save();
    canvas.translate(p.faceX, p.faceY);
    _cheeks(canvas);
    for (var i = 0; i < p.eyes.length; i++) {
      if (p.eyeW[i] > 0.02) _eyes(canvas, p.eyes[i], p.eyeW[i]);
    }
    _beakShape(canvas);
    if (glasses > 0.01) _glasses(canvas, glasses);
    canvas.restore();

    canvas.save();
    canvas.translate(p.faceX * 0.45, p.faceY * 0.45);
    canvas.rotate(p.faceX * 0.006);
    if (ice > 0.01) _icePack(canvas, ice);
    if (hatW > 0.01) _hat(canvas, hatW);
    if (crownW > 0.01) _crown(canvas, crownW, p.crownPop);
    canvas.restore();
  }

  // --- Body --------------------------------------------------------------

  void _tail(Canvas canvas) {
    var i = 0;
    for (final angle in [-1.6, -1.95, -2.3]) {
      canvas.save();
      canvas.translate(42, 158);
      canvas.rotate(angle + p.tail * (1 + i * 0.3));
      _shape(canvas, _Shapes.tailFeather, i == 1 ? _body : _wing);
      canvas.restore();
      i++;
    }
  }

  void _tufts(Canvas canvas, double opacity) {
    const roots = [
      (89.0, 46.0, -0.55),
      (100.0, 43.0, 0.05),
      (111.0, 46.0, 0.6),
    ];
    final spike = 1 + p.tuftSpike.clamp(-0.4, 0.6);
    for (var i = 0; i < 3; i++) {
      final (x, y, a) = roots[i];
      canvas.save();
      canvas.translate(x, y);
      // Each tuft lags the one before, so a swing ripples across them.
      canvas.rotate(a * (1 + p.tuftSpike * 0.5) + p.tuftSwing * (1 + i * 0.25));
      canvas.scale(1, spike);
      _shape(canvas, _Shapes.tufts[i], _body, opacity: opacity);
      canvas.restore();
    }
  }

  void _puffFlicks(Canvas canvas, double k) {
    // Ruffled feathers sticking out of his sides while he is puffed up.
    for (final (x, y, dir) in [
      (30.0, 96.0, -1.0),
      (27.0, 126.0, -1.0),
      (170.0, 96.0, 1.0),
      (173.0, 126.0, 1.0),
    ]) {
      final tip = Offset(x + dir * 12 * k, y - 4 * k);
      _shape(
        canvas,
        Path()
          ..moveTo(x - dir * 4, y - 7)
          ..lineTo(tip.dx, tip.dy)
          ..lineTo(x - dir * 4, y + 6)
          ..close(),
        _body,
        width: 3.6,
      );
    }
  }

  void _feet(Canvas canvas) {
    for (final (x, lift, dir) in [
      (80.0, p.footL, -1.0),
      (120.0, p.footR, 1.0),
    ]) {
      canvas.save();
      canvas.translate(x, 186 - math.max(-3, lift));
      canvas.rotate(dir * 0.08 + dir * lift * 0.025);
      _shape(canvas, _Shapes.foot, beak, width: 3.8);
      canvas.restore();
    }
  }

  void _bodyShape(Canvas canvas) {
    final b = _Shapes.body;
    canvas.drawPath(b, _fill(_body));
    canvas.drawPath(_Shapes.bodyShade, _fill(_shade));
    // Flat highlight on the upper left: one long shape and a dot.
    canvas.save();
    canvas.translate(55, 78);
    canvas.rotate(0.72);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 13, height: 30),
      _fill(_shine),
    );
    canvas.restore();
    canvas.drawCircle(const Offset(70, 56), 3.4, _fill(_shine));

    // The face and belly shift a touch with the face, so a glance turns
    // his whole front, and swell when he is full.
    canvas.save();
    canvas.translate(p.faceX * 0.4, p.faceY * 0.25);
    final full = _c01(p.belly);
    if (full > 0.01) {
      canvas.translate(100, 132);
      canvas.scale(1 + 0.08 * full, 1 + 0.05 * full);
      canvas.translate(-100, -132);
    }
    canvas.drawPath(_Shapes.belly, _fill(face));
    canvas.drawPath(_Shapes.bellyShade, _fill(Nest.n100));
    canvas.restore();

    canvas.drawPath(b, _stroke(ink, 4.4));
  }

  void _wingShape(Canvas canvas, double angle, {required bool left}) {
    canvas.save();
    if (left) {
      canvas.translate(46, 114);
      canvas.rotate(angle);
    } else {
      // The right wing is the left one mirrored about the middle.
      canvas.translate(154, 114);
      canvas.rotate(-angle);
      canvas.scale(-1, 1);
    }
    canvas.translate(-46, -114);
    canvas.drawPath(_Shapes.wing, _fill(_wing));
    canvas.drawPath(_Shapes.wingTip, _fill(_tip));
    canvas.drawPath(_Shapes.wingLine, _stroke(ink.withValues(alpha: 0.3), 3));
    canvas.drawPath(_Shapes.wing, _stroke(ink, 4.2));
    canvas.restore();
  }

  // --- Face --------------------------------------------------------------

  void _cheeks(Canvas canvas) {
    var radius = 0.0;
    var alpha = 0.0;
    for (final m in PipMood.values) {
      final w = frame.mood(m);
      if (w == 0) continue;
      final (r, a) = switch (m) {
        PipMood.blushing => (9.0, 0.5),
        PipMood.happy ||
        PipMood.full ||
        PipMood.excited ||
        PipMood.levelUp => (7.5, 0.36),
        PipMood.sick || PipMood.sad => (6.0, 0.14),
        _ => (6.5, 0.24),
      };
      radius += r * w;
      alpha += a * w;
    }
    final blush = _c01(p.blush);
    alpha += (0.6 - alpha) * blush;
    radius += 3 * blush;
    for (final cx in [65.0, 135.0]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, 119),
          width: radius * 2.3,
          height: radius * 1.45,
        ),
        _fill(beak.withValues(alpha: alpha)),
      );
    }
    if (blush > 0.35) {
      // Three short strokes over each cheek once he really blushes.
      final o = (blush - 0.35) / 0.65;
      final line = _stroke(Nest.tangerineDeep, 2.2, o * 0.8);
      for (final cx in [65.0, 135.0]) {
        for (final dx in [-5.0, 0.0, 5.0]) {
          canvas.drawLine(
            Offset(cx + dx + 1.5, 115.5),
            Offset(cx + dx - 1.5, 122.5),
            line,
          );
        }
      }
    }
  }

  void _eyes(Canvas canvas, _Eyes kind, double o) {
    final lx = p.lookX * 3.4;
    final ly = p.lookY * 3.0;
    final open = 1 - 0.92 * p.blink;
    const centers = [80.0, 120.0];
    switch (kind) {
      case _Eyes.open || _Eyes.hungry:
        final big = kind == _Eyes.hungry;
        for (final cx in centers) {
          _glossyEye(
            canvas,
            Offset(cx + lx, (big ? 98 : 99) + ly),
            big ? 19 : 16,
            (big ? 25 : 22) * open,
            o,
            big: big,
          );
        }
      case _Eyes.happy:
        for (final cx in centers) {
          canvas.drawArc(
            Rect.fromCenter(
              center: Offset(cx + lx * 0.4, 102 + ly * 0.3),
              width: 20,
              height: 17,
            ),
            math.pi,
            math.pi,
            false,
            _stroke(ink, 4.6, o),
          );
        }
      case _Eyes.shut:
        for (final cx in centers) {
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 98), width: 19, height: 12),
            0,
            math.pi,
            false,
            _stroke(ink, 4.2, o),
          );
        }
      case _Eyes.squeeze:
        for (final (cx, dir) in [(80.0, 1.0), (120.0, -1.0)]) {
          canvas.drawPath(
            Path()
              ..moveTo(cx - 7 * dir, 91)
              ..lineTo(cx + 5 * dir, 99)
              ..lineTo(cx - 7 * dir, 107),
            _stroke(ink, 4.4, o),
          );
        }
      case _Eyes.wide:
        for (final cx in centers) {
          final eye = Rect.fromCenter(
            center: Offset(cx, 97),
            width: 23,
            height: 28 * open,
          );
          canvas.drawOval(eye, _fill(face, o));
          canvas.drawOval(eye, _stroke(ink, 3.4, o));
          if (open > 0.4) {
            final pupil = Offset(cx + lx * 1.2, 98 + ly * 1.2);
            canvas.drawCircle(pupil, 5.4, _fill(ink, o));
            canvas.drawCircle(
              pupil + const Offset(1.8, -2),
              1.8,
              _fill(face, o),
            );
          }
          canvas.drawArc(
            Rect.fromCenter(center: Offset(cx, 77), width: 18, height: 10),
            math.pi,
            math.pi,
            false,
            _stroke(ink, 3.4, o),
          );
        }
      case _Eyes.sad:
        for (final (cx, dir) in [(80.0, 1.0), (120.0, -1.0)]) {
          _glossyEye(canvas, Offset(cx + lx, 102 + ly), 15, 18 * open, o);
          // Brows rising toward the middle.
          canvas.drawLine(
            Offset(cx - 10 * dir, 85),
            Offset(cx + 7 * dir, 79),
            _stroke(ink, 3.6, o),
          );
        }
      case _Eyes.angry:
        for (final (cx, dir) in [(80.0, 1.0), (120.0, -1.0)]) {
          // The top of each eye is cut by a lid diving toward the middle.
          canvas.save();
          canvas.clipPath(
            Path()
              ..moveTo(cx - 13 * dir, 88)
              ..lineTo(cx + 13 * dir, 97)
              ..lineTo(cx + 13 * dir, 118)
              ..lineTo(cx - 13 * dir, 118)
              ..close(),
          );
          _glossyEye(canvas, Offset(cx + lx, 102 + ly), 16, 20 * open, o);
          canvas.restore();
          canvas.drawLine(
            Offset(cx - 12 * dir, 82),
            Offset(cx + 9 * dir, 91),
            _stroke(ink, 5, o),
          );
        }
      case _Eyes.sick:
        for (final cx in centers) {
          canvas.save();
          canvas.clipRect(Rect.fromLTRB(cx - 12, 99, cx + 12, 116));
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx + lx * 0.5, 102),
              width: 14,
              height: 15 * open,
            ),
            _fill(ink, o),
          );
          canvas.restore();
          canvas.drawLine(
            Offset(cx - 9, 99),
            Offset(cx + 9, 99),
            _stroke(ink, 3.8, o),
          );
        }
    }
  }

  /// A black eye with two flat highlights. The highlights hold still a
  /// little while the eye moves, which reads as a wet, round eye.
  void _glossyEye(
    Canvas canvas,
    Offset c,
    double w,
    double h,
    double o, {
    bool big = false,
  }) {
    canvas.drawOval(
      Rect.fromCenter(center: c, width: w, height: h),
      _fill(ink, o),
    );
    if (h < w * 0.6) return;
    final drift = Offset(-p.lookX * 1.1, -p.lookY * 0.9);
    canvas.drawCircle(
      c + Offset(w * 0.2, -h * 0.24) + drift,
      big ? 4.4 : w * 0.23,
      _fill(face, o),
    );
    canvas.drawCircle(
      c + Offset(-w * 0.22, h * 0.25) + drift,
      big ? 2.2 : w * 0.11,
      _fill(face, o),
    );
  }

  void _beakShape(Canvas canvas) {
    final open = _c01(p.beak);
    final o = open * 11;
    if (open > 0.03) {
      final mouth = Rect.fromCenter(
        center: Offset(100, 114 + o * 0.45),
        width: 15 + open * 5,
        height: 5 + o,
      );
      canvas.drawOval(mouth, _fill(Nest.tangerineDeep));
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(100, mouth.bottom - 3.5),
          width: mouth.width * 0.5,
          height: math.min(6, mouth.height * 0.4),
        ),
        _fill(Color.lerp(beak, Nest.n0, 0.35)!),
      );
      canvas.drawOval(mouth, _stroke(ink, 3.4));
    }
    _shape(
      canvas,
      Path()
        ..moveTo(91, 116 + o)
        ..quadraticBezierTo(100, 113 + o, 109, 116 + o)
        ..quadraticBezierTo(100, 126 + o, 91, 116 + o)
        ..close(),
      beak,
      width: 3.6,
    );
    final lift = open * 1.5;
    _shape(
      canvas,
      Path()
        ..moveTo(87, 110 - lift)
        ..quadraticBezierTo(100, 101 - lift, 113, 110 - lift)
        ..quadraticBezierTo(107, 120 - lift, 100, 122 - lift)
        ..quadraticBezierTo(93, 120 - lift, 87, 110 - lift)
        ..close(),
      beak,
      width: 3.8,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(95, 108.5 - lift), width: 7, height: 3.2),
      _fill(Color.lerp(beak, Nest.n0, 0.4)!),
    );
  }

  // --- Accessories -------------------------------------------------------

  void _crown(Canvas canvas, double opacity, double pop) {
    if (pop <= 0.01) return;
    canvas.save();
    canvas.translate(100, 46);
    canvas.rotate(-0.08);
    canvas.scale(pop);
    _shape(
      canvas,
      Path()
        ..moveTo(-30, 6)
        ..lineTo(-31, -19)
        ..lineTo(-15, -7)
        ..lineTo(0, -28)
        ..lineTo(15, -7)
        ..lineTo(31, -19)
        ..lineTo(30, 6)
        ..quadraticBezierTo(0, 13, -30, 6)
        ..close(),
      beak,
      opacity: opacity,
    );
    // Flat band and stones.
    canvas.drawLine(
      const Offset(-27, 1),
      const Offset(27, 1),
      _stroke(Nest.tangerineDeep, 3, opacity * 0.6),
    );
    for (final (x, color) in [(-15.0, face), (0.0, _body), (15.0, face)]) {
      canvas.drawCircle(Offset(x, -4), 3.6, _fill(color, opacity));
      canvas.drawCircle(Offset(x, -4), 3.6, _stroke(ink, 2.4, opacity));
    }
    for (final (x, y) in [(-31.0, -19.0), (0.0, -28.0), (31.0, -19.0)]) {
      canvas.drawCircle(Offset(x, y), 3.4, _fill(face, opacity));
      canvas.drawCircle(Offset(x, y), 3.4, _stroke(ink, 2.6, opacity));
    }
    canvas.restore();
  }

  void _scarfBand(Canvas canvas, double opacity) {
    _shape(
      canvas,
      Path()
        ..moveTo(31, 128)
        ..quadraticBezierTo(100, 152, 169, 128)
        ..lineTo(168, 147)
        ..quadraticBezierTo(100, 171, 32, 147)
        ..close(),
      beak,
      opacity: opacity,
    );
    canvas.drawPath(
      Path()
        ..moveTo(36, 138)
        ..quadraticBezierTo(100, 161, 164, 138),
      _stroke(Color.lerp(beak, Nest.n0, 0.4)!, 3, opacity),
    );
  }

  void _scarfTail(Canvas canvas, double opacity) {
    _shape(
      canvas,
      Path()
        ..moveTo(120, 150)
        ..lineTo(142, 146)
        ..lineTo(148, 176)
        ..lineTo(127, 180)
        ..close(),
      beak,
      opacity: opacity,
    );
    for (final x in [132.0, 139.0, 146.0]) {
      canvas.drawLine(
        Offset(x - 2, 178),
        Offset(x - 1, 187),
        _stroke(ink, 3, opacity),
      );
    }
  }

  void _hat(Canvas canvas, double opacity) {
    // Cap worn at a tilt: cobalt dome, white panel, black brim.
    canvas.save();
    canvas.translate(98, 50);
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
    canvas.drawCircle(const Offset(2, -35), 4.5, _fill(face, opacity));
    canvas.drawCircle(const Offset(2, -35), 4.5, _stroke(ink, 3, opacity));
    final brim = RRect.fromRectAndRadius(
      const Rect.fromLTWH(12, 3, 54, 12),
      const Radius.circular(7),
    );
    canvas.drawRRect(brim, _fill(ink, opacity));
    canvas.restore();
  }

  void _glasses(Canvas canvas, double opacity) {
    final rim = _stroke(ink, 3.8, opacity);
    for (final cx in [80.0, 120.0]) {
      canvas.drawCircle(Offset(cx, 99), 16.5, rim);
    }
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(100, 96), width: 9, height: 8),
      math.pi,
      math.pi,
      false,
      rim,
    );
    canvas.drawLine(const Offset(63.5, 95), const Offset(46, 90), rim);
    canvas.drawLine(const Offset(136.5, 95), const Offset(154, 90), rim);
  }

  void _backpack(Canvas canvas, double opacity) {
    // Behind the left side; the strap crosses the belly in front.
    canvas.save();
    canvas.translate(24, 138);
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
      const Offset(52, 102),
      const Offset(128, 166),
      _stroke(ink, 10, opacity),
    );
    canvas.drawLine(
      const Offset(52, 102),
      const Offset(128, 166),
      _stroke(Nest.tangerineDeep, 5.5, opacity),
    );
  }

  void _icePack(Canvas canvas, double opacity) {
    canvas.save();
    canvas.translate(100, 44);
    canvas.rotate(-0.1);
    final pack = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-26, -14, 52, 24),
      const Radius.circular(12),
    );
    canvas.drawRRect(pack, _fill(Nest.cobaltDark, opacity));
    canvas.drawRRect(pack, _stroke(ink, 3.8, opacity));
    canvas.drawCircle(const Offset(0, -16), 6, _fill(Nest.cobaltDark, opacity));
    canvas.drawCircle(const Offset(0, -16), 6, _stroke(ink, 3.4, opacity));
    canvas.drawLine(
      const Offset(-16, -4),
      const Offset(2, -4),
      _stroke(face.withValues(alpha: 0.75), 4, opacity),
    );
    canvas.restore();
  }

  // --- Floating symbols and props ----------------------------------------

  void _front(Canvas canvas) {
    final t = frame.time;

    final seeds = p.weightOf(_Fx.seeds);
    if (seeds > 0.01) _seeds(canvas, seeds, p.progressOf(_Fx.seeds));
    final coin = p.weightOf(_Fx.coin);
    if (coin > 0.01) _coin(canvas, coin, p.progressOf(_Fx.coin), t);
    final confetti = p.weightOf(_Fx.confetti);
    if (confetti > 0.01) {
      _confetti(canvas, confetti, p.progressOf(_Fx.confetti));
    }

    // Symbols float near his head and travel with him.
    canvas.save();
    canvas.translate(p.dx, p.dy);
    final rest = p.weightOf(_Fx.confettiRest);
    if (rest > 0.01) _restingConfetti(canvas, rest, t);
    final whirl = p.weightOf(_Fx.whirl);
    if (whirl > 0.01) _whirl(canvas, whirl, p.progressOf(_Fx.whirl));
    final ticks = p.weightOf(_Fx.ticks);
    if (ticks > 0.01) {
      _ticks(canvas, const Offset(162, 50), Nest.cobaltDeep, ticks, t);
    }
    final hot = p.weightOf(_Fx.ticksHot);
    if (hot > 0.01) _ticks(canvas, const Offset(160, 46), beak, hot, t);
    final hearts = p.weightOf(_Fx.hearts);
    if (hearts > 0.01) _hearts(canvas, hearts, t);
    final broken = p.weightOf(_Fx.brokenHeart);
    if (broken > 0.01) _brokenHeart(canvas, const Offset(162, 40), broken);
    final exclaim = p.weightOf(_Fx.exclaim);
    if (exclaim > 0.01) {
      _exclaim(canvas, exclaim, p.progressOf(_Fx.exclaim));
    }
    final anger = p.weightOf(_Fx.anger);
    if (anger > 0.01) _angerVein(canvas, anger, t);
    final bubble = p.weightOf(_Fx.seedBubble);
    if (bubble > 0.01) _seedBubble(canvas, bubble);
    final sweat = p.weightOf(_Fx.sweat);
    if (sweat > 0.01) _sweat(canvas, sweat, t);
    final zzz = p.weightOf(_Fx.zzz);
    if (zzz > 0.01) _sleepZs(canvas, zzz, t);
    final notes = p.weightOf(_Fx.notes);
    if (notes > 0.01) _notes(canvas, notes, t);
    canvas.restore();
  }

  void _ticks(Canvas canvas, Offset at, Color color, double o, double t) {
    final bob = math.sin(t * _tau * 0.8) * 2;
    final a = at + Offset(0, bob);
    final paint = _stroke(color, 4.5, o);
    canvas.drawLine(a, a + const Offset(4, -13), paint);
    canvas.drawLine(a + const Offset(13, 5), a + const Offset(22, -4), paint);
  }

  void _heartAt(Canvas canvas, Offset c, double size, Color color, double o) {
    if (size < 0.2) return;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(size);
    canvas.drawPath(_Shapes.heart, _fill(color, o));
    canvas.restore();
  }

  void _hearts(Canvas canvas, double o, double t) {
    // Three hearts rising in turn and shrinking away at the top.
    for (var i = 0; i < 3; i++) {
      final k = (t * 0.55 + i / 3) % 1;
      final grow = _smooth(0, 0.15, k);
      final x = 150 + i * 9 + math.sin(k * 6 + i) * 5;
      _heartAt(
        canvas,
        Offset(x, 66 - k * 46),
        (12 - i * 1.5) * grow * (1 - _smooth(0.7, 1, k)),
        beak,
        o,
      );
    }
  }

  void _brokenHeart(Canvas canvas, Offset c, double o) {
    _heartAt(canvas, c, 15, Nest.cobaltDeep, o);
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy - 9)
        ..lineTo(c.dx - 3, c.dy - 3)
        ..lineTo(c.dx + 3, c.dy + 1)
        ..lineTo(c.dx - 1, c.dy + 8),
      _stroke(face, 2.6, o),
    );
  }

  void _exclaim(Canvas canvas, double o, double progress) {
    final pop = progress >= 1
        ? 1.0
        : const ElasticOutCurve(0.45).transform(progress);
    canvas.save();
    canvas.translate(171, 52);
    canvas.scale(pop);
    final paint = _stroke(Nest.cobaltDeep, 6, o);
    canvas.drawLine(const Offset(0, -18), const Offset(0, 2), paint);
    canvas.drawCircle(const Offset(0, 12), 3.8, _fill(Nest.cobaltDeep, o));
    canvas.restore();
  }

  void _angerVein(Canvas canvas, double o, double t) {
    // Four curved strokes crossing at the middle, throbbing.
    const c = Offset(165, 56);
    final k = 1 + 0.12 * math.sin(t * _tau * 3).abs();
    final paint = _stroke(Nest.red, 3.8, o);
    for (final (dx, dy) in [
      (1.0, -1.0),
      (-1.0, -1.0),
      (1.0, 1.0),
      (-1.0, 1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(c.dx + dx * 2 * k, c.dy + dy * 2 * k)
          ..quadraticBezierTo(
            c.dx + dx * 13 * k,
            c.dy + dy * 2 * k,
            c.dx + dx * 13 * k,
            c.dy + dy * 13 * k,
          ),
        paint,
      );
    }
  }

  void _seed(Canvas canvas, Offset c, double angle, double scale, double o) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    canvas.scale(scale);
    final r = Rect.fromCenter(center: Offset.zero, width: 11, height: 16);
    canvas.drawOval(r, _fill(beak, o));
    canvas.drawLine(
      const Offset(0, -6),
      const Offset(0, 6),
      _stroke(Nest.tangerineDeep, 2, o),
    );
    canvas.drawOval(r, _stroke(ink, 2.6, o));
    canvas.restore();
  }

  void _seedBubble(Canvas canvas, double o) {
    // Thought bubble with a seed in it: asking, never starving.
    canvas.drawCircle(const Offset(146, 66), 5.5, _fill(face, o));
    canvas.drawCircle(const Offset(146, 66), 5.5, _stroke(Nest.n300, 2.6, o));
    final bubble = Rect.fromCenter(
      center: const Offset(166, 36),
      width: 56,
      height: 46,
    );
    canvas.drawOval(bubble, _fill(face, o));
    canvas.drawOval(bubble, _stroke(Nest.n300, 2.8, o));
    _seed(canvas, const Offset(166, 38), 0.5, 1.5, o);
  }

  void _seeds(Canvas canvas, double o, double u) {
    // Three seeds drop in front of his feet; each peck takes one, with
    // a few crumbs.
    const spots = [Offset(84, 197), Offset(100, 200), Offset(116, 197)];
    for (var i = 0; i < 3; i++) {
      final eaten = _pecks[i] + 0.01;
      final fall = Curves.bounceOut.transform(
        _seg(u, i * 0.03, 0.12 + i * 0.03),
      );
      final c = spots[i] - Offset(0, (1 - fall) * 70);
      if (u < eaten) {
        _seed(canvas, c, -0.4 + i * 0.4, 0.9, o * _smooth(0, 0.03, u));
      } else {
        final k = _seg(u, eaten, eaten + 0.12);
        if (k < 1) {
          for (final dir in [-1.0, 0.0, 1.0]) {
            canvas.drawCircle(
              c + Offset(dir * 10 * k, -8 * k + 14 * k * k),
              2.2 * (1 - k),
              _fill(beak, o),
            );
          }
        }
      }
    }
  }

  void _coin(Canvas canvas, double o, double u, double t) {
    if (u < 0.45) {
      final c = _coinAt(u);
      final turn = math.cos(t * 14);
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.scale(math.max(0.2, turn.abs()), 1);
      final r = Rect.fromCircle(center: Offset.zero, radius: 13);
      canvas.drawOval(r, _fill(face, o));
      canvas.drawOval(
        Rect.fromCircle(center: Offset.zero, radius: 8.5),
        _stroke(Nest.n300, 2.4, o),
      );
      if (turn > 0) {
        canvas.save();
        canvas.translate(0, 0.5);
        canvas.scale(5.5);
        canvas.drawPath(_Shapes.heart, _fill(beak, o));
        canvas.restore();
      }
      canvas.drawOval(r, _stroke(ink, 3.4, o));
      canvas.restore();
      return;
    }
    // Caught: a ring of short rays and a +1 rising off his head.
    final k = _seg(u, 0.45, 0.75);
    if (k < 1) {
      final paint = _stroke(beak, 4 * (1 - k) + 1, o);
      for (var i = 0; i < 8; i++) {
        final a = i * _tau / 8;
        final dir = Offset(math.cos(a), math.sin(a));
        canvas.drawLine(
          const Offset(100, 14) + dir * (14 + 18 * k),
          const Offset(100, 14) + dir * (20 + 26 * k),
          paint,
        );
      }
    }
    final rise = _seg(u, 0.45, 1);
    final at = Offset(126, 8 - rise * 26);
    final fade = o * (1 - _smooth(0.75, 1, u));
    final plus = _stroke(Nest.cobaltDeep, 4, fade);
    canvas.drawLine(at + const Offset(-6, 0), at + const Offset(6, 0), plus);
    canvas.drawLine(at + const Offset(0, -6), at + const Offset(0, 6), plus);
    canvas.drawPath(
      Path()
        ..moveTo(at.dx + 12, at.dy - 5)
        ..lineTo(at.dx + 16, at.dy - 8)
        ..lineTo(at.dx + 16, at.dy + 8),
      plus,
    );
  }

  void _levelRays(Canvas canvas, double o) {
    final pulse = math.sin(frame.time * _tau * 0.5).abs();
    final paint = _stroke(beak.withValues(alpha: 0.55 + pulse * 0.35), 5, o);
    for (final angle in [-1.15, -0.7, -0.25, 0.25, 0.7, 1.15]) {
      final dir = Offset(math.sin(angle), -math.cos(angle));
      final from = Offset(100 + p.dx, 44 + p.dy) + dir * 44;
      canvas.drawLine(from, from + dir * 15, paint);
    }
  }

  void _burst(Canvas canvas, double o, double k) {
    if (k <= 0 || k >= 1) return;
    // Rays shooting out from the crown and shortening as they go.
    final c = Offset(100 + p.dx, 40 + p.dy);
    final paint = _stroke(beak, 6 * (1 - k * 0.6), o);
    for (var i = 0; i < 10; i++) {
      final a = i * _tau / 10 + 0.3;
      final dir = Offset(math.cos(a), math.sin(a));
      final r0 = 30 + 52 * Curves.easeOut.transform(k);
      final len = 20 * (1 - k);
      canvas.drawLine(c + dir * r0, c + dir * (r0 + len), paint);
    }
  }

  void _confetti(Canvas canvas, double o, double k) {
    if (k <= 0 || k >= 1) return;
    final colors = [body, beak, ink, Nest.cobaltDeep];
    final fade = o * (1 - _smooth(0.75, 1, k));
    for (var i = 0; i < 14; i++) {
      final a = -math.pi / 2 + (i - 6.5) * 0.36;
      final speed = 90.0 + (i * 37 % 50);
      final pos =
          const Offset(100, 40) +
          Offset(math.cos(a), math.sin(a)) * speed * k +
          Offset(0, 110 * k * k);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(i + k * (8 + i % 3 * 3));
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: 8, height: 4.5),
        _fill(colors[i % colors.length], fade),
      );
      canvas.restore();
    }
  }

  void _restingConfetti(Canvas canvas, double o, double t) {
    // A few pieces drifting down beside him while the level-up mood holds.
    final colors = [beak, Nest.cobaltDeep, ink];
    for (var i = 0; i < 5; i++) {
      final k = (t * 0.25 + i / 5) % 1;
      final x = (i.isEven ? 30.0 : 170.0) + math.sin(k * _tau + i) * 8 + i * 3;
      final y = 20 + k * 120;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(k * 6 + i);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: 7, height: 4),
        _fill(colors[i % 3], o * (1 - _smooth(0.8, 1, k)) * _smooth(0, 0.1, k)),
      );
      canvas.restore();
    }
  }

  void _whirl(Canvas canvas, double o, double u) {
    final paint = _stroke(ink, 4, o * 0.35);
    final start = u * _tau * 2.2;
    for (var i = 0; i < 2; i++) {
      canvas.drawArc(
        Rect.fromCenter(
          center: const Offset(100, 112),
          width: 196,
          height: 170,
        ),
        start + i * math.pi,
        0.9,
        false,
        paint,
      );
    }
  }

  void _sweat(Canvas canvas, double o, double t) {
    // A drop at each side of his head, sliding down a little in turn.
    for (final (x, flip, off) in [(30.0, 1.0, 0.0), (170.0, -1.0, 0.5)]) {
      final k = (t * 0.6 + off) % 1;
      final y = 66 + k * 10;
      _shape(
        canvas,
        Path()
          ..moveTo(x, y)
          ..quadraticBezierTo(x + 7 * flip, y + 14, x, y + 20)
          ..quadraticBezierTo(x - 7 * flip, y + 14, x, y)
          ..close(),
        Nest.cobaltDark,
        opacity: o * (1 - _smooth(0.75, 1, k)),
        width: 3,
      );
    }
  }

  void _sleepZs(Canvas canvas, double o, double t) {
    // Three z's drifting up and fading, staggered so one is always rising.
    for (var i = 0; i < 3; i++) {
      final k = (t * 0.32 + i / 3) % 1;
      final size = 8 + k * 9;
      final at = Offset(146 + k * 20, 72 - k * 46);
      final alpha = o * _smooth(0, 0.12, k) * (1 - _smooth(0.7, 1, k));
      canvas.drawPath(
        Path()
          ..moveTo(at.dx, at.dy)
          ..lineTo(at.dx + size, at.dy)
          ..lineTo(at.dx, at.dy + size)
          ..lineTo(at.dx + size, at.dy + size),
        _stroke(Nest.cobaltDeep, 2.4 + k * 1.6, alpha),
      );
    }
  }

  void _notes(Canvas canvas, double o, double t) {
    for (var i = 0; i < 2; i++) {
      final k = (t * 0.5 + i / 2) % 1;
      final left = i == 0;
      final at = Offset(
        left ? 32 - k * 12 : 168 + k * 12,
        76 - k * 44 + math.sin(k * _tau) * 3,
      );
      final alpha = o * _smooth(0, 0.12, k) * (1 - _smooth(0.7, 1, k));
      final color = left ? Nest.cobaltDeep : beak;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(left ? -0.2 : 0.2);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 10, height: 8),
        _fill(color, alpha),
      );
      canvas.drawLine(
        const Offset(4.5, -1),
        const Offset(4.5, -20),
        _stroke(color, 3, alpha),
      );
      canvas.drawLine(
        const Offset(4.5, -20),
        const Offset(11, -15),
        _stroke(color, 3, alpha),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PipPainter old) =>
      frame != old.frame ||
      showShadow != old.showShadow ||
      body != old.body ||
      wing != old.wing ||
      beak != old.beak;
}
