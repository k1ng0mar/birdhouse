/// Battleship's drawing: the sea, the five hull classes, hit and miss marks,
/// the short shot animations and the aiming reticle. Everything is painted
/// in code so a ship is sized to its squares at any board size and turns
/// with its placement.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'fleet.dart';

/// The sea and steel colours. The sea is a cool grey rather than a
/// brochure blue so the people's colours (the deck band, the reticle) stay
/// the only strong colour on the board.
class SeaLook {
  const SeaLook._({
    required this.seaTop,
    required this.seaBottom,
    required this.wave,
    required this.grid,
    required this.hullLight,
    required this.hull,
    required this.hullDark,
    required this.deck,
    required this.deckDark,
    required this.detail,
    required this.foam,
  });

  final Color seaTop;
  final Color seaBottom;
  final Color wave;
  final Color grid;
  final Color hullLight;
  final Color hull;
  final Color hullDark;
  final Color deck;
  final Color deckDark;
  final Color detail;
  final Color foam;

  static const _light = SeaLook._(
    seaTop: Color(0xFFDCE6EE),
    seaBottom: Color(0xFFC6D5E1),
    wave: Color(0x8CFFFFFF),
    grid: Color(0x2E5F7A90),
    hullLight: Color(0xFF8D97A2),
    hull: Color(0xFF626C77),
    hullDark: Color(0xFF3E464E),
    deck: Color(0xFFB9C1C9),
    deckDark: Color(0xFF8F99A3),
    detail: Color(0xFF2A3036),
    foam: Color(0xFFFFFFFF),
  );

  static const _dark = SeaLook._(
    seaTop: Color(0xFF182633),
    seaBottom: Color(0xFF0E1822),
    wave: Color(0x2E9DB8CE),
    grid: Color(0x1F9DB8CE),
    hullLight: Color(0xFF9EA8B2),
    hull: Color(0xFF76808B),
    hullDark: Color(0xFF4A525B),
    deck: Color(0xFFBEC6CE),
    deckDark: Color(0xFF97A1AB),
    detail: Color(0xFF22272C),
    foam: Color(0xFFE2EBF2),
  );

  static SeaLook of(BuildContext context) =>
      forBrightness(context.theme.colors.brightness);

  static SeaLook forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;
}

const _flameOuter = Color(0xFFE23B2E);
const _flameMid = Color(0xFFFF8A2B);
const _flameCore = Color(0xFFFFD75E);
const _smoke = Color(0xFF5A5F66);

double _ease(double t) => 1 - math.pow(1 - t.clamp(0.0, 1.0), 3).toDouble();

/// How wide each class sits in its squares, as a share of one square.
double _beamShare(ShipClass cls) => switch (cls) {
  ShipClass.carrier => 0.80,
  ShipClass.battleship => 0.64,
  ShipClass.cruiser => 0.58,
  ShipClass.submarine => 0.46,
  ShipClass.patrolBoat => 0.54,
};

/// Paints one ship filling [rect], its squares on the grid. Horizontal ships
/// point their bow right, vertical ones down. [sunk] runs 0 to 1 so a
/// sinking can play in; [lifted] is the bigger shadow of a ship being
/// dragged.
void paintShip(
  Canvas canvas,
  Rect rect,
  ShipSpec spec,
  bool vertical,
  SeaLook look, {
  required Color accent,
  double sunk = 0,
  bool lifted = false,
}) {
  canvas.save();
  final double len;
  final double beam;
  if (vertical) {
    canvas.translate(rect.right, rect.top);
    canvas.rotate(math.pi / 2);
    len = rect.height;
    beam = rect.width;
  } else {
    canvas.translate(rect.left, rect.top);
    len = rect.width;
    beam = rect.height;
  }
  final body = _ShipBody(len, beam, spec.cls);
  if (sunk <= 0) {
    _paintAfloat(canvas, body, look, accent, lifted: lifted);
  } else {
    _paintSunk(canvas, body, look, accent, sunk.clamp(0.0, 1.0));
  }
  canvas.restore();
}

/// A hull's measurements in its own frame: x runs stern to bow.
class _ShipBody {
  _ShipBody(this.len, this.beam, this.cls)
    : w = beam * _beamShare(cls),
      x0 = beam * 0.10,
      x1 = len - beam * 0.06 {
    top = (beam - w) / 2;
    bot = top + w;
    bowLen = cls == ShipClass.carrier
        ? math.min(w * 1.1, len * 0.24)
        : math.min(w * 1.5, len * 0.32);
  }

  final double len;
  final double beam;
  final ShipClass cls;
  final double w;
  final double x0;
  final double x1;
  late final double top;
  late final double bot;
  late final double bowLen;

  double get mid => beam / 2;

  Path get hull => cls == ShipClass.submarine
      ? _subShape(x0, x1, top, bot)
      : _shape(x0, x1, top, bot, bowLen, w * 0.2);

  Path get deck {
    final inset = w * 0.15;
    return _shape(
      x0 + beam * 0.06,
      x1 - beam * 0.12,
      top + inset,
      bot - inset,
      bowLen * 0.82,
      w * 0.12,
    );
  }
}

Path _shape(
  double x0,
  double x1,
  double top,
  double bot,
  double bowLen,
  double sternRound,
) {
  final mid = (top + bot) / 2;
  final h = bot - top;
  return Path()
    ..moveTo(x0 + sternRound, top)
    ..lineTo(x1 - bowLen, top)
    ..cubicTo(x1 - bowLen * 0.45, top, x1, mid - h * 0.12, x1, mid)
    ..cubicTo(x1, mid + h * 0.12, x1 - bowLen * 0.45, bot, x1 - bowLen, bot)
    ..lineTo(x0 + sternRound, bot)
    ..quadraticBezierTo(x0, bot, x0, bot - sternRound)
    ..lineTo(x0, top + sternRound)
    ..quadraticBezierTo(x0, top, x0 + sternRound, top)
    ..close();
}

/// A submarine: rounded stern, long tapered bow, no deck to speak of.
Path _subShape(double x0, double x1, double top, double bot) {
  final h = bot - top;
  final mid = (top + bot) / 2;
  return Path()
    ..moveTo(x0 + h * 0.5, top)
    ..lineTo(x1 - h * 1.3, top)
    ..cubicTo(x1 - h * 0.45, top, x1, mid - h * 0.22, x1, mid)
    ..cubicTo(x1, mid + h * 0.22, x1 - h * 0.45, bot, x1 - h * 1.3, bot)
    ..lineTo(x0 + h * 0.5, bot)
    ..arcToPoint(Offset(x0 + h * 0.5, top), radius: Radius.circular(h * 0.5))
    ..close();
}

void _paintAfloat(
  Canvas canvas,
  _ShipBody b,
  SeaLook look,
  Color accent, {
  bool lifted = false,
  bool wake = true,
}) {
  final hull = b.hull;
  final shadow = Paint()
    ..color = Colors.black.withValues(alpha: lifted ? 0.30 : 0.20)
    ..maskFilter = MaskFilter.blur(
      BlurStyle.normal,
      b.beam * (lifted ? 0.14 : 0.05),
    );
  canvas.drawPath(
    hull.shift(Offset(0, b.beam * (lifted ? 0.16 : 0.06))),
    shadow,
  );
  if (wake && !lifted) _paintWake(canvas, b, look);

  final sub = b.cls == ShipClass.submarine;
  final hullPaint = Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: sub
          ? [look.hull, look.hullDark, look.detail]
          : [look.hullLight, look.hull, look.hullDark],
      stops: const [0, 0.45, 1],
    ).createShader(Rect.fromLTWH(0, b.top, b.len, b.w));
  canvas.drawPath(hull, hullPaint);

  switch (b.cls) {
    case ShipClass.carrier:
      _carrier(canvas, b, look, accent);
    case ShipClass.battleship:
      _battleship(canvas, b, look, accent);
    case ShipClass.cruiser:
      _cruiser(canvas, b, look, accent);
    case ShipClass.submarine:
      _submarine(canvas, b, look, accent);
    case ShipClass.patrolBoat:
      _patrolBoat(canvas, b, look, accent);
  }

  canvas.drawPath(
    hull,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, b.beam * 0.03)
      ..color = look.detail.withValues(alpha: 0.55),
  );
  // A light edge along the top of the hull reads as the sun on the rail.
  canvas.drawLine(
    Offset(b.x0 + b.w * 0.3, b.top + b.beam * 0.025),
    Offset(b.x1 - b.bowLen, b.top + b.beam * 0.025),
    Paint()
      ..strokeWidth = math.max(0.6, b.beam * 0.025)
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.28),
  );
}

void _paintWake(Canvas canvas, _ShipBody b, SeaLook look) {
  final foam = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = math.max(0.8, b.beam * 0.045)
    ..color = look.foam.withValues(alpha: 0.55);
  // Stern wake: two short lines opening behind the ship.
  canvas.drawLine(
    Offset(b.x0 + b.beam * 0.08, b.top + b.w * 0.12),
    Offset(b.x0 - b.beam * 0.09, b.top - b.beam * 0.05),
    foam,
  );
  canvas.drawLine(
    Offset(b.x0 + b.beam * 0.08, b.bot - b.w * 0.12),
    Offset(b.x0 - b.beam * 0.09, b.bot + b.beam * 0.05),
    foam,
  );
  // Bow wave: a thin curl either side of the stem.
  final bow = Path()
    ..moveTo(b.x1 - b.bowLen * 0.55, b.top - b.beam * 0.05)
    ..quadraticBezierTo(
      b.x1 + b.beam * 0.02,
      b.mid - b.w * 0.35,
      b.x1 + b.beam * 0.04,
      b.mid,
    )
    ..quadraticBezierTo(
      b.x1 + b.beam * 0.02,
      b.mid + b.w * 0.35,
      b.x1 - b.bowLen * 0.55,
      b.bot + b.beam * 0.05,
    );
  canvas.drawPath(bow, foam..color = look.foam.withValues(alpha: 0.35));
}

Paint _fill(Color color) => Paint()..color = color;

Paint _line(Color color, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..color = color;

void _deck(Canvas canvas, _ShipBody b, SeaLook look) {
  final deck = b.deck;
  canvas.drawPath(
    deck,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [look.deck, look.deckDark],
      ).createShader(Rect.fromLTWH(0, b.top, b.len, b.w)),
  );
  // Planking: a few faint lines along the deck.
  canvas.save();
  canvas.clipPath(deck);
  final plank = _line(look.detail.withValues(alpha: 0.10), b.beam * 0.018);
  for (var i = 1; i <= 3; i++) {
    final y = b.top + b.w * (0.15 + 0.7 * i / 4);
    canvas.drawLine(Offset(b.x0, y), Offset(b.x1, y), plank);
  }
  canvas.restore();
}

/// The owner's colour as a painted band across the deck near the stern.
void _band(Canvas canvas, _ShipBody b, Color accent, {double at = 0.22}) {
  final x = b.x0 + b.beam * at;
  canvas.save();
  canvas.clipPath(b.hull);
  canvas.drawRect(
    Rect.fromLTWH(x, b.top, b.beam * 0.11, b.w),
    _fill(accent.withValues(alpha: 0.92)),
  );
  canvas.restore();
}

/// A gun turret at [c] with [barrels] pointing along [dir] (1 toward the
/// bow, -1 toward the stern).
void _turret(
  Canvas canvas,
  _ShipBody b,
  SeaLook look,
  Offset c,
  double r, {
  int barrels = 2,
  double dir = 1,
}) {
  final barrel = _line(look.detail, math.max(0.9, b.w * 0.055));
  final gap = b.w * 0.09;
  for (var i = 0; i < barrels; i++) {
    final dy = barrels == 1 ? 0.0 : (i - (barrels - 1) / 2) * gap;
    canvas.drawLine(
      c.translate(0, dy),
      c.translate(dir * r * 1.85, dy),
      barrel,
    );
  }
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.35, -0.4),
        colors: [look.hullLight, look.hull, look.hullDark],
      ).createShader(Rect.fromCircle(center: c, radius: r)),
  );
  canvas.drawCircle(
    c,
    r,
    _line(look.detail.withValues(alpha: 0.6), math.max(0.6, b.w * 0.03)),
  );
  // The flat turret face toward the barrels.
  canvas.drawLine(
    c.translate(dir * r * 0.45, -r * 0.55),
    c.translate(dir * r * 0.45, r * 0.55),
    _line(look.detail.withValues(alpha: 0.35), math.max(0.5, b.w * 0.025)),
  );
}

void _block(
  Canvas canvas,
  _ShipBody b,
  Rect rect,
  Color color,
  SeaLook look, {
  double radius = 0.12,
}) {
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(b.w * radius));
  canvas.drawRRect(
    rr.shift(Offset(b.beam * 0.02, b.beam * 0.035)),
    _fill(Colors.black.withValues(alpha: 0.18)),
  );
  canvas.drawRRect(rr, _fill(color));
  canvas.drawRRect(
    rr,
    _line(look.detail.withValues(alpha: 0.45), math.max(0.5, b.w * 0.025)),
  );
}

void _carrier(Canvas canvas, _ShipBody b, SeaLook look, Color accent) {
  // Flight deck, nearly the whole hull, in a darker grey than the steel.
  final flight = _shape(
    b.x0 + b.beam * 0.03,
    b.x1 - b.beam * 0.05,
    b.top + b.w * 0.06,
    b.bot - b.w * 0.06,
    b.bowLen * 0.9,
    b.w * 0.1,
  );
  canvas.drawPath(flight, _fill(Color.lerp(look.hullDark, look.hull, 0.35)!));
  canvas.save();
  canvas.clipPath(flight);
  final paintMark = _line(Colors.white.withValues(alpha: 0.75), b.beam * 0.03);
  // Runway centre line, dashed.
  final y = b.mid + b.w * 0.06;
  final dash = b.beam * 0.2;
  for (
    var x = b.x0 + b.beam * 0.3;
    x < b.x1 - b.bowLen * 0.6;
    x += dash * 1.8
  ) {
    canvas.drawLine(Offset(x, y), Offset(x + dash, y), paintMark);
  }
  // The angled landing deck.
  canvas.drawLine(
    Offset(b.x0 + b.beam * 0.2, b.bot - b.w * 0.2),
    Offset(b.len * 0.52, b.top + b.w * 0.16),
    _line(Colors.white.withValues(alpha: 0.4), b.beam * 0.025),
  );
  canvas.restore();
  _band(canvas, b, accent, at: 0.12);

  // Parked jets pointing at the bow.
  void jet(Offset c) {
    final s = b.beam * 0.26;
    final p = _fill(look.deck);
    canvas.drawPath(
      Path()
        ..moveTo(c.dx + s * 0.55, c.dy)
        ..lineTo(c.dx - s * 0.1, c.dy - s * 0.5)
        ..lineTo(c.dx - s * 0.25, c.dy - s * 0.5)
        ..lineTo(c.dx - s * 0.15, c.dy)
        ..lineTo(c.dx - s * 0.25, c.dy + s * 0.5)
        ..lineTo(c.dx - s * 0.1, c.dy + s * 0.5)
        ..close(),
      p,
    );
    canvas.drawLine(
      c.translate(-s * 0.5, 0),
      c.translate(s * 0.6, 0),
      _line(look.deck, s * 0.18),
    );
    canvas.drawLine(
      c.translate(-s * 0.5, -s * 0.2),
      c.translate(-s * 0.5, s * 0.2),
      _line(look.deck, s * 0.12),
    );
  }

  jet(Offset(b.len * 0.78, b.mid - b.w * 0.16));
  jet(Offset(b.len * 0.64, b.mid - b.w * 0.2));
  jet(Offset(b.len * 0.30, b.mid - b.w * 0.18));

  // The island on the starboard edge, with a mast and radar.
  final island = Rect.fromLTRB(
    b.len * 0.44,
    b.bot - b.w * 0.36,
    b.len * 0.56,
    b.bot - b.w * 0.02,
  );
  _block(canvas, b, island, look.hullLight, look, radius: 0.08);
  canvas.drawRect(
    Rect.fromLTRB(
      island.right - island.width * 0.22,
      island.top + island.height * 0.2,
      island.right - island.width * 0.08,
      island.bottom - island.height * 0.2,
    ),
    _fill(look.detail.withValues(alpha: 0.8)),
  );
  canvas.drawCircle(
    island.center.translate(-island.width * 0.12, 0),
    b.w * 0.07,
    _fill(look.detail),
  );
  canvas.drawLine(
    island.center.translate(-island.width * 0.12, -island.height * 0.4),
    island.center.translate(-island.width * 0.12, island.height * 0.4),
    _line(look.deck, b.w * 0.03),
  );
}

void _superstructure(
  Canvas canvas,
  _ShipBody b,
  SeaLook look, {
  required double from,
  required double to,
  required double funnelAt,
  required double mastAt,
}) {
  final lower = Rect.fromLTRB(
    b.len * from,
    b.mid - b.w * 0.27,
    b.len * to,
    b.mid + b.w * 0.27,
  );
  _block(canvas, b, lower, look.hullLight, look);
  final upper = Rect.fromLTRB(
    lower.left + lower.width * 0.25,
    b.mid - b.w * 0.17,
    lower.right - lower.width * 0.08,
    b.mid + b.w * 0.17,
  );
  _block(canvas, b, upper, look.deck, look);
  // Bridge windows facing the bow.
  canvas.drawRect(
    Rect.fromLTRB(
      upper.right - b.w * 0.08,
      upper.top + upper.height * 0.18,
      upper.right - b.w * 0.03,
      upper.bottom - upper.height * 0.18,
    ),
    _fill(look.detail.withValues(alpha: 0.85)),
  );
  final funnel = Offset(b.len * funnelAt, b.mid);
  canvas.drawOval(
    Rect.fromCenter(center: funnel, width: b.w * 0.42, height: b.w * 0.3),
    _fill(look.detail),
  );
  canvas.drawOval(
    Rect.fromCenter(
      center: funnel.translate(-b.w * 0.03, -b.w * 0.03),
      width: b.w * 0.22,
      height: b.w * 0.14,
    ),
    _fill(Colors.black.withValues(alpha: 0.6)),
  );
  final mast = Offset(b.len * mastAt, b.mid);
  canvas.drawLine(
    mast.translate(0, -b.w * 0.36),
    mast.translate(0, b.w * 0.36),
    _line(look.detail, math.max(0.6, b.w * 0.035)),
  );
  canvas.drawCircle(mast, b.w * 0.07, _fill(look.detail));
}

void _battleship(Canvas canvas, _ShipBody b, SeaLook look, Color accent) {
  _deck(canvas, b, look);
  _band(canvas, b, accent, at: 0.16);
  final r = b.w * 0.21;
  _turret(canvas, b, look, Offset(b.len * 0.22, b.mid), r, dir: -1);
  _superstructure(
    canvas,
    b,
    look,
    from: 0.33,
    to: 0.58,
    funnelAt: 0.40,
    mastAt: 0.52,
  );
  _turret(canvas, b, look, Offset(b.len * 0.66, b.mid), r);
  _turret(canvas, b, look, Offset(b.len * 0.78, b.mid), r * 0.95);
}

void _cruiser(Canvas canvas, _ShipBody b, SeaLook look, Color accent) {
  _deck(canvas, b, look);
  _band(canvas, b, accent, at: 0.12);
  final r = b.w * 0.2;
  _turret(canvas, b, look, Offset(b.len * 0.24, b.mid), r, dir: -1);
  _superstructure(
    canvas,
    b,
    look,
    from: 0.35,
    to: 0.60,
    funnelAt: 0.42,
    mastAt: 0.55,
  );
  _turret(canvas, b, look, Offset(b.len * 0.72, b.mid), r);
}

void _submarine(Canvas canvas, _ShipBody b, SeaLook look, Color accent) {
  // Stern planes and rudder, drawn behind the hull's outline.
  final fin = _fill(look.hullDark);
  final sx = b.x0 + b.w * 0.55;
  canvas.drawPath(
    Path()
      ..moveTo(sx + b.w * 0.35, b.top + b.w * 0.05)
      ..lineTo(sx - b.w * 0.2, b.top - b.w * 0.3)
      ..lineTo(sx - b.w * 0.4, b.top - b.w * 0.3)
      ..lineTo(sx - b.w * 0.25, b.top + b.w * 0.05)
      ..close(),
    fin,
  );
  canvas.drawPath(
    Path()
      ..moveTo(sx + b.w * 0.35, b.bot - b.w * 0.05)
      ..lineTo(sx - b.w * 0.2, b.bot + b.w * 0.3)
      ..lineTo(sx - b.w * 0.4, b.bot + b.w * 0.3)
      ..lineTo(sx - b.w * 0.25, b.bot - b.w * 0.05)
      ..close(),
    fin,
  );
  // A faint spine down the hull.
  canvas.drawLine(
    Offset(b.x0 + b.w * 0.8, b.mid),
    Offset(b.x1 - b.w * 1.1, b.mid),
    _line(look.hullLight.withValues(alpha: 0.35), b.w * 0.08),
  );
  _band(canvas, b, accent, at: 0.32);
  // The sail, with its diving planes and periscope.
  final sail = Rect.fromLTRB(
    b.len * 0.50,
    b.mid - b.w * 0.22,
    b.len * 0.68,
    b.mid + b.w * 0.22,
  );
  canvas.drawLine(
    Offset(sail.center.dx + sail.width * 0.1, b.mid - b.w * 0.42),
    Offset(sail.center.dx + sail.width * 0.1, b.mid + b.w * 0.42),
    _line(look.hullDark, b.w * 0.1),
  );
  _block(canvas, b, sail, look.hull, look, radius: 0.22);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      sail.deflate(b.w * 0.08),
      Radius.circular(b.w * 0.12),
    ),
    _fill(look.hullLight.withValues(alpha: 0.45)),
  );
  canvas.drawCircle(
    Offset(sail.right - sail.width * 0.22, b.mid),
    b.w * 0.07,
    _fill(look.detail),
  );
}

void _patrolBoat(Canvas canvas, _ShipBody b, SeaLook look, Color accent) {
  _deck(canvas, b, look);
  _band(canvas, b, accent, at: 0.1);
  final cabin = Rect.fromLTRB(
    b.len * 0.28,
    b.mid - b.w * 0.3,
    b.len * 0.56,
    b.mid + b.w * 0.3,
  );
  _block(canvas, b, cabin, look.hullLight, look, radius: 0.18);
  // Windscreen across the cabin's front.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTRB(
        cabin.right - b.w * 0.16,
        cabin.top + b.w * 0.07,
        cabin.right - b.w * 0.05,
        cabin.bottom - b.w * 0.07,
      ),
      Radius.circular(b.w * 0.05),
    ),
    _fill(look.detail.withValues(alpha: 0.85)),
  );
  canvas.drawCircle(
    cabin.center.translate(-cabin.width * 0.15, 0),
    b.w * 0.07,
    _fill(look.detail),
  );
  _turret(canvas, b, look, Offset(b.len * 0.74, b.mid), b.w * 0.14, barrels: 1);
  // Stern rail.
  canvas.drawLine(
    Offset(b.x0 + b.beam * 0.05, b.top + b.w * 0.2),
    Offset(b.x0 + b.beam * 0.05, b.bot - b.w * 0.2),
    _line(look.detail.withValues(alpha: 0.6), b.w * 0.05),
  );
}

/// A sunk ship: broken in two at the waist, the halves knocked apart,
/// darkened, with the sea washing over the hull.
void _paintSunk(
  Canvas canvas,
  _ShipBody b,
  SeaLook look,
  Color accent,
  double t,
) {
  final breakX = b.len * (b.len / b.beam < 2.5 ? 0.5 : 0.56);
  // An oil slick under the wreck.
  canvas.drawOval(
    Rect.fromLTRB(b.x0, b.top - b.w * 0.1, b.x1, b.bot + b.w * 0.25),
    Paint()
      ..color = Colors.black.withValues(alpha: 0.16 * t)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, b.beam * 0.12),
  );
  final k = 1 - 0.55 * t;
  final grey = [0.2126 * k, 0.7152 * k, 0.0722 * k];
  final matrix = <double>[
    for (var row = 0; row < 3; row++) ...[
      for (var col = 0; col < 3; col++)
        (row == col ? 1 - t : 0.0) + t * grey[col],
      0,
      0,
    ],
    0,
    0,
    0,
    1,
    0,
  ];
  final bounds = Rect.fromLTWH(
    -b.beam,
    -b.beam,
    b.len + b.beam * 2,
    b.beam * 3,
  );
  canvas.saveLayer(bounds, Paint()..colorFilter = ColorFilter.matrix(matrix));
  final teeth = <Offset>[];
  final step = b.beam * 0.14;
  var i = 0;
  for (var y = -b.beam; y <= b.beam * 2; y += step, i++) {
    teeth.add(Offset(breakX + (i.isEven ? -1 : 1) * b.beam * 0.07, y));
  }
  for (final side in const [-1.0, 1.0]) {
    final edge = side < 0 ? -b.beam : b.len + b.beam;
    final half = Path()..moveTo(edge, -b.beam);
    for (final tooth in teeth) {
      half.lineTo(tooth.dx, tooth.dy);
    }
    half
      ..lineTo(edge, b.beam * 2)
      ..close();
    canvas.save();
    canvas.translate(breakX, b.mid);
    canvas.rotate(side * 0.09 * t);
    canvas.translate(-breakX + side * b.beam * 0.07 * t, -b.mid);
    canvas.clipPath(half);
    _paintAfloat(canvas, b, look, accent, wake: false);
    canvas.restore();
  }
  canvas.restore();
  // Water over the deck, and a dark seam where it broke.
  canvas.drawPath(b.hull, _fill(look.seaBottom.withValues(alpha: 0.38 * t)));
  canvas.drawLine(
    Offset(breakX, b.top - b.w * 0.15),
    Offset(breakX, b.bot + b.w * 0.15),
    _line(look.seaBottom.withValues(alpha: 0.9 * t), b.beam * 0.08),
  );
}

/// A miss: a white ring on the water where the shell went in.
void paintMiss(
  Canvas canvas,
  Offset c,
  double cell,
  SeaLook look, {
  double appear = 1,
}) {
  if (appear <= 0) return;
  final a = appear.clamp(0.0, 1.0);
  canvas.drawCircle(
    c,
    cell * 0.30,
    _line(look.foam.withValues(alpha: 0.35 * a), cell * 0.025),
  );
  canvas.drawCircle(
    c,
    cell * 0.17 * (0.6 + 0.4 * a),
    _line(look.foam.withValues(alpha: 0.9 * a), cell * 0.06),
  );
  canvas.drawCircle(c, cell * 0.055, _fill(look.foam.withValues(alpha: a)));
}

/// A hit: a scorch with a flame in it, or smoke once the ship is gone.
void paintHit(
  Canvas canvas,
  Offset c,
  double cell, {
  bool burnt = false,
  double appear = 1,
}) {
  if (appear <= 0) return;
  final a = appear.clamp(0.0, 1.0);
  canvas.drawCircle(
    c,
    cell * 0.30,
    Paint()
      ..color = Colors.black.withValues(alpha: 0.32 * a)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.07),
  );
  if (burnt) {
    canvas.drawCircle(
      c.translate(-cell * 0.08, -cell * 0.1),
      cell * 0.16,
      _fill(_smoke.withValues(alpha: 0.55 * a)),
    );
    canvas.drawCircle(
      c.translate(cell * 0.1, -cell * 0.18),
      cell * 0.11,
      _fill(_smoke.withValues(alpha: 0.4 * a)),
    );
    canvas.drawCircle(
      c.translate(0, cell * 0.06),
      cell * 0.06,
      _fill(_flameOuter),
    );
    return;
  }
  final s = cell * (0.7 + 0.3 * _ease(a));
  Path flame(double scale) {
    final h = s * 0.55 * scale;
    final w = s * 0.24 * scale;
    final base = c.dy + s * 0.2;
    final tip = base - h;
    return Path()
      ..moveTo(c.dx, tip)
      ..cubicTo(
        c.dx + w * 0.4,
        tip + h * 0.3,
        c.dx + w * 1.1,
        base - h * 0.35,
        c.dx + w * 0.75,
        base - h * 0.08,
      )
      ..cubicTo(
        c.dx + w * 0.5,
        base + h * 0.06,
        c.dx - w * 0.5,
        base + h * 0.06,
        c.dx - w * 0.75,
        base - h * 0.08,
      )
      ..cubicTo(
        c.dx - w * 1.1,
        base - h * 0.35,
        c.dx - w * 0.4,
        tip + h * 0.3,
        c.dx,
        tip,
      )
      ..close();
  }

  canvas.drawCircle(
    c.translate(cell * 0.1, -cell * 0.28),
    cell * 0.1,
    _fill(_smoke.withValues(alpha: 0.35 * a)),
  );
  canvas.drawPath(flame(1), _fill(_flameOuter.withValues(alpha: a)));
  canvas.drawPath(flame(0.7), _fill(_flameMid.withValues(alpha: a)));
  canvas.drawPath(flame(0.4), _fill(_flameCore.withValues(alpha: a)));
}

/// A shell landing on a ship: a flash, a fireball, a shock ring and
/// shards, over [t] 0 to 1. [scale] is larger for the shot that sinks it.
void paintExplosion(
  Canvas canvas,
  Offset c,
  double cell,
  double t, {
  double scale = 1,
}) {
  if (t <= 0 || t >= 1) return;
  final e = _ease(t);
  final fade = 1 - t;
  canvas.drawCircle(
    c,
    cell * 0.8 * scale * e,
    Paint()
      ..color = _flameCore.withValues(alpha: 0.85 * fade * fade)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.12),
  );
  canvas.drawCircle(
    c,
    cell * 0.48 * scale * _ease(math.min(1, t * 1.7)),
    _fill(_flameMid.withValues(alpha: 0.85 * fade)),
  );
  canvas.drawCircle(
    c,
    cell * (0.3 + 0.85 * e) * scale,
    _line(Colors.white.withValues(alpha: 0.8 * fade), cell * 0.06 * fade + 0.5),
  );
  final shard = _line(_flameOuter.withValues(alpha: fade), cell * 0.05);
  for (var i = 0; i < 8; i++) {
    final angle = i * math.pi / 4 + 0.3;
    final dir = Offset(math.cos(angle), math.sin(angle));
    final r1 = cell * (0.25 + 0.6 * e) * scale;
    final r2 = r1 + cell * 0.2 * fade * scale;
    canvas.drawLine(c + dir * r1, c + dir * r2, shard);
  }
}

/// A shell into open water: rings spreading and droplets thrown up.
void paintSplash(Canvas canvas, Offset c, double cell, double t, SeaLook look) {
  if (t <= 0 || t >= 1) return;
  final e = _ease(t);
  final fade = 1 - t;
  canvas.drawCircle(
    c,
    cell * (0.12 + 0.5 * e),
    _line(look.foam.withValues(alpha: fade), cell * 0.05 * fade + 0.5),
  );
  final t2 = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
  if (t2 > 0) {
    canvas.drawCircle(
      c,
      cell * (0.1 + 0.38 * _ease(t2)),
      _line(look.foam.withValues(alpha: 1 - t2), cell * 0.035 + 0.4),
    );
  }
  // The column of water standing up, then falling.
  final rise = math.sin(math.pi * t);
  canvas.drawOval(
    Rect.fromCenter(
      center: c.translate(0, -cell * 0.22 * rise),
      width: cell * 0.2 * (1 - 0.4 * t),
      height: cell * 0.5 * rise,
    ),
    _fill(look.foam.withValues(alpha: 0.75 * fade)),
  );
  for (var i = 0; i < 6; i++) {
    final angle = -math.pi / 2 + (i - 2.5) * 0.45;
    final d = cell * 0.48 * e;
    final p =
        c +
        Offset(math.cos(angle) * d, math.sin(angle) * d * 0.4) -
        Offset(0, cell * 0.3 * rise);
    canvas.drawCircle(p, cell * 0.045 * fade + 0.3, _fill(look.foam));
  }
}

int _hash(int i) {
  var x = (i * 374761393 + 668265263) & 0x7fffffff;
  x = ((x ^ (x >> 13)) * 1274126177) & 0x7fffffff;
  return x ^ (x >> 16);
}

/// One ship as a board draws it.
class ShipSprite {
  const ShipSprite(
    this.spec,
    this.at, {
    required this.accent,
    this.sunk = false,
    this.sinkStart,
  });
  final ShipSpec spec;
  final Placement at;
  final Color accent;
  final bool sunk;

  /// When the sinking began on the board clock, to play it in.
  final int? sinkStart;
}

/// One shot as a board draws it.
class ShotMark {
  const ShotMark(this.cell, this.hit, {this.burnt = false, this.start});
  final int cell;
  final bool hit;

  /// The hit is on a ship that has gone down: smoke, not flame.
  final bool burnt;

  /// When it landed on the board clock; null for an old shot.
  final int? start;
}

enum FxKind { explode, sink, splash }

class ShotFx {
  const ShotFx(this.cell, this.kind, this.start);
  final int cell;
  final FxKind kind;
  final int start;

  int get duration => switch (kind) {
    FxKind.explode => 650,
    FxKind.sink => 900,
    FxKind.splash => 800,
  };
}

/// A dragged ship's footprint while placing: where it would land, and
/// whether it may.
class Ghost {
  const Ghost(this.cells, this.ok);
  final List<int> cells;
  final bool ok;
}

/// The sea, the grid, ships, shot marks and their animations for one
/// 10 by 10 board. [clock] is the board's millisecond clock; it ticks only
/// while something is animating, so a still board costs nothing.
class BoardPainter extends CustomPainter {
  BoardPainter({
    required this.look,
    required this.clock,
    this.ships = const [],
    this.marks = const [],
    this.fx = const [],
    this.ghost,
    this.ghostColor = Colors.blue,
    this.badColor = Colors.red,
  }) : super(repaint: clock);

  final SeaLook look;
  final ValueListenable<int> clock;
  final List<ShipSprite> ships;
  final List<ShotMark> marks;
  final List<ShotFx> fx;
  final Ghost? ghost;
  final Color ghostColor;
  final Color badColor;

  static const markDelay = 120;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / gridSize;
    final now = clock.value;
    final board = Offset.zero & size;
    final clip = RRect.fromRectAndRadius(board, Radius.circular(cell * 0.45));
    canvas.save();
    canvas.clipRRect(clip);
    canvas.drawRect(
      board,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [look.seaTop, look.seaBottom],
        ).createShader(board),
    );
    _paintWaves(canvas, cell);
    _paintGrid(canvas, size, cell);
    if (ghost case final g?) _paintGhost(canvas, g, cell);

    Rect rectOf(ShipSprite s) {
      final row = s.at.origin ~/ gridSize;
      final col = s.at.origin % gridSize;
      return Rect.fromLTWH(
        col * cell,
        row * cell,
        (s.at.vertical ? 1 : s.spec.length) * cell,
        (s.at.vertical ? s.spec.length : 1) * cell,
      );
    }

    for (final s in ships.where((s) => s.sunk)) {
      final t = s.sinkStart == null
          ? 1.0
          : ((now - s.sinkStart!) / 700).clamp(0.0, 1.0);
      paintShip(
        canvas,
        rectOf(s),
        s.spec,
        s.at.vertical,
        look,
        accent: s.accent,
        sunk: math.max(0.001, _ease(t)),
      );
    }
    for (final s in ships.where((s) => !s.sunk)) {
      paintShip(
        canvas,
        rectOf(s),
        s.spec,
        s.at.vertical,
        look,
        accent: s.accent,
      );
    }
    for (final m in marks) {
      final c = Offset(
        (m.cell % gridSize + 0.5) * cell,
        (m.cell ~/ gridSize + 0.5) * cell,
      );
      final appear = m.start == null
          ? 1.0
          : ((now - m.start! - markDelay) / 260).clamp(0.0, 1.0);
      if (m.hit) {
        paintHit(canvas, c, cell, burnt: m.burnt, appear: appear);
      } else {
        paintMiss(canvas, c, cell, look, appear: appear);
      }
    }
    canvas.restore();
    // Animations may spill past the sea's edge a little.
    for (final f in fx) {
      final t = (now - f.start) / f.duration;
      final c = Offset(
        (f.cell % gridSize + 0.5) * cell,
        (f.cell ~/ gridSize + 0.5) * cell,
      );
      switch (f.kind) {
        case FxKind.explode:
          paintExplosion(canvas, c, cell, t);
        case FxKind.sink:
          paintExplosion(canvas, c, cell, t, scale: 1.6);
        case FxKind.splash:
          paintSplash(canvas, c, cell, t, look);
      }
    }
  }

  void _paintWaves(Canvas canvas, double cell) {
    final wave = _line(look.wave, math.max(0.7, cell * 0.04));
    for (var i = 0; i < gridSize * gridSize; i++) {
      final h = _hash(i);
      if (h % 3 != 0) continue;
      final x = (i % gridSize + 0.15 + (h >> 4) % 50 / 100) * cell;
      final y = (i ~/ gridSize + 0.25 + (h >> 10) % 50 / 100) * cell;
      final w = cell * 0.18;
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..quadraticBezierTo(x + w * 0.5, y - w * 0.45, x + w, y)
          ..quadraticBezierTo(x + w * 1.5, y + w * 0.45, x + w * 2, y),
        wave,
      );
    }
  }

  void _paintGrid(Canvas canvas, Size size, double cell) {
    final grid = Paint()
      ..color = look.grid
      ..strokeWidth = 1;
    for (var i = 1; i < gridSize; i++) {
      canvas.drawLine(Offset(i * cell, 0), Offset(i * cell, size.height), grid);
      canvas.drawLine(Offset(0, i * cell), Offset(size.width, i * cell), grid);
    }
  }

  void _paintGhost(Canvas canvas, Ghost g, double cell) {
    final color = g.ok ? ghostColor : badColor;
    for (final c in g.cells) {
      final r = Rect.fromLTWH(
        (c % gridSize) * cell,
        (c ~/ gridSize) * cell,
        cell,
        cell,
      ).deflate(1.5);
      final rr = RRect.fromRectAndRadius(r, Radius.circular(cell * 0.16));
      canvas.drawRRect(rr, _fill(color.withValues(alpha: g.ok ? 0.20 : 0.26)));
      canvas.drawRRect(rr, _line(color.withValues(alpha: 0.9), 1.6));
      if (!g.ok) {
        canvas.save();
        canvas.clipRRect(rr);
        final hatch = _line(color.withValues(alpha: 0.55), 1.4);
        for (var d = -cell; d < cell * 2; d += cell * 0.22) {
          canvas.drawLine(
            Offset(r.left + d, r.top),
            Offset(r.left + d - cell, r.bottom),
            hatch,
          );
        }
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(BoardPainter old) => true;
}

/// A single ship on its own canvas: the dock, a dragged ship, the roster.
class ShipPainter extends CustomPainter {
  const ShipPainter(
    this.spec, {
    required this.look,
    required this.accent,
    this.vertical = false,
    this.sunk = false,
    this.lifted = false,
  });
  final ShipSpec spec;
  final SeaLook look;
  final Color accent;
  final bool vertical;
  final bool sunk;
  final bool lifted;

  @override
  void paint(Canvas canvas, Size size) => paintShip(
    canvas,
    Offset.zero & size,
    spec,
    vertical,
    look,
    accent: accent,
    sunk: sunk ? 1 : 0,
    lifted: lifted,
  );

  @override
  bool shouldRepaint(ShipPainter old) =>
      old.spec != spec ||
      old.vertical != vertical ||
      old.sunk != sunk ||
      old.lifted != lifted ||
      old.accent != accent ||
      old.look != look;
}

/// The aiming reticle over one square: corner brackets, a ring and a
/// cross, in the colour of whoever is aiming. [locked] once the shot is
/// away.
class ReticlePainter extends CustomPainter {
  const ReticlePainter(this.color, {this.locked = false});
  final Color color;
  final bool locked;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width;
    final c = size.center(Offset.zero);
    final shade = _line(Colors.black.withValues(alpha: 0.22), 4);
    final ink = _line(color, 2.2);
    void both(void Function(Paint p) draw) {
      draw(shade);
      draw(ink);
    }

    final l = cell * 0.22;
    final r = Offset.zero & size;
    final box = r.deflate(1.5);
    both((p) {
      for (final (corner, dx, dy) in [
        (box.topLeft, 1.0, 1.0),
        (box.topRight, -1.0, 1.0),
        (box.bottomLeft, 1.0, -1.0),
        (box.bottomRight, -1.0, -1.0),
      ]) {
        canvas.drawLine(corner, corner.translate(dx * l, 0), p);
        canvas.drawLine(corner, corner.translate(0, dy * l), p);
      }
      canvas.drawCircle(c, cell * 0.27, p);
      for (final dir in const [
        Offset(1, 0),
        Offset(-1, 0),
        Offset(0, 1),
        Offset(0, -1),
      ]) {
        canvas.drawLine(c + dir * cell * 0.14, c + dir * cell * 0.38, p);
      }
    });
    if (locked) {
      canvas.drawCircle(c, cell * 0.27, _fill(color.withValues(alpha: 0.3)));
    }
    canvas.drawCircle(c, 1.8, _fill(color));
  }

  @override
  bool shouldRepaint(ReticlePainter old) =>
      old.color != color || old.locked != locked;
}
