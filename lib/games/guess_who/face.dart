/// Guess Who's faces, drawn in code from each character's attributes so
/// every trait a question can ask about is visible on the tile: hair style
/// and colour, eye colour, skin, beard or moustache, glasses, a hat and
/// earrings. Nothing here is a photo or an emoji.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../api_client.dart';

/// A character's portrait, filling whatever box it is given. The drawing
/// keeps its proportions and sits on the bottom edge, shoulders cut off
/// by the tile the way a printed card is.
class GwFace extends StatelessWidget {
  const GwFace({super.key, required this.character});
  final GuessWhoCharacter character;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _FacePainter(character),
    child: const SizedBox.expand(),
  );
}

/// Tile backdrop behind a face. A fixed light grey in both themes: the
/// tiles read as printed cards, and dark skin and black hair need a light
/// ground to show their edges.
const gwFaceBackdrop = Color(0xFFE4E4E8);

class _FacePainter extends CustomPainter {
  _FacePainter(this.c);
  final GuessWhoCharacter c;

  // The drawing is laid out on a 100 x 110 grid.
  static const _w = 100.0;
  static const _h = 110.0;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width / _w, size.height / _h);
    if (s <= 0) return;
    canvas.save();
    canvas.translate((size.width - _w * s) / 2, size.height - _h * s);
    canvas.scale(s);

    final female = c.gender == 'female';
    final skin = _skin(c.skin);
    final skinShade = Color.lerp(skin, const Color(0xFF3A1E10), 0.2)!;
    final skinDeep = Color.lerp(skin, const Color(0xFF2A140A), 0.42)!;
    final hair = _hair(c.hairColour);
    final hairShade = Color.lerp(hair, const Color(0xFF000000), 0.22)!;
    final brow = Color.lerp(
      hair,
      const Color(0xFF2A1A12),
      c.hairColour == 'blond' || c.hairColour == 'grey' ? 0.35 : 0.1,
    )!;
    final fill = Paint()..isAntiAlias = true;
    final line = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Hair that sits behind everything: a bun, curls framing the face.
    if (c.hair == 'bun') {
      canvas.drawCircle(const Offset(50, 15), 10, fill..color = hair);
      line
        ..color = hairShade
        ..strokeWidth = 1.4;
      canvas.drawArc(
        Rect.fromCircle(center: const Offset(50, 15), radius: 6),
        math.pi * 1.1,
        math.pi * 0.8,
        false,
        line,
      );
    }
    if (c.hair == 'curly') {
      fill.color = hairShade;
      // Down the sides: to the ears for the men, to the jaw for the women.
      final low = female ? 1.0 : 0.15;
      final r = female ? 8.5 : 7.0;
      for (var a = math.pi + 0.5; a >= math.pi - low; a -= 0.22) {
        final p = _on(a, 27, 26);
        canvas.drawCircle(p, r, fill);
        canvas.drawCircle(Offset(_w - p.dx, p.dy), r, fill);
      }
    }

    // Shoulders and shirt.
    final shirt = _shirt(c.id);
    canvas.drawPath(
      Path()
        ..moveTo(4, _h)
        ..cubicTo(6, 97, 19, 88, 36, 86)
        ..lineTo(64, 86)
        ..cubicTo(81, 88, 94, 97, 96, _h)
        ..close(),
      fill..color = shirt,
    );

    // Long hair falls in front of the shoulders and behind the neck.
    if (c.hair == 'long') {
      canvas.drawPath(
        Path()
          ..moveTo(26, 40)
          ..cubicTo(18, 58, 18, 82, 15, 100)
          ..quadraticBezierTo(23, 104, 33, 99)
          ..lineTo(67, 99)
          ..quadraticBezierTo(77, 104, 85, 100)
          ..cubicTo(82, 82, 82, 58, 74, 40)
          ..close(),
        fill..color = hairShade,
      );
    }

    // Neck and neckline.
    canvas.drawRRect(
      RRect.fromLTRBR(42, 68, 58, 92, const Radius.circular(6)),
      fill..color = skinShade,
    );
    canvas.drawPath(
      Path()
        ..moveTo(female ? 37 : 40, 86)
        ..quadraticBezierTo(50, female ? 99 : 96, female ? 63 : 60, 86)
        ..close(),
      fill..color = skinShade,
    );

    // Ears, unless long hair covers them.
    if (c.hair != 'long') {
      for (final x in const [27.0, 73.0]) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, 55), width: 9, height: 13),
          fill..color = skin,
        );
        line
          ..color = skinShade
          ..strokeWidth = 1.2;
        canvas.drawArc(
          Rect.fromCenter(center: Offset(x, 55), width: 4.5, height: 7),
          x < 50 ? math.pi * 0.5 : -math.pi * 0.5,
          math.pi,
          false,
          line,
        );
      }
    }

    // Head: a softer, narrower jaw for the women, a squarer one for the men.
    final jaw = female
        ? const Radius.elliptical(21, 25)
        : const Radius.elliptical(16, 19);
    canvas.drawRRect(
      RRect.fromLTRBAndCorners(
        28,
        24,
        72,
        80,
        topLeft: const Radius.elliptical(22, 24),
        topRight: const Radius.elliptical(22, 24),
        bottomLeft: jaw,
        bottomRight: jaw,
      ),
      fill..color = skin,
    );

    // Hair over the forehead.
    fill.color = hair;
    switch (c.hair) {
      case 'long':
        canvas.drawPath(
          Path()
            ..moveTo(26.5, 62)
            ..cubicTo(22, 33, 35, 19, 50, 19)
            ..cubicTo(65, 19, 78, 33, 73.5, 62)
            ..cubicTo(71, 48, 67, 35, 52, 30)
            ..lineTo(50, 26)
            ..lineTo(48, 30)
            ..cubicTo(33, 35, 29, 48, 26.5, 62)
            ..close(),
          fill,
        );
      case 'short' when female:
        canvas.drawPath(
          Path()
            ..moveTo(26.5, 58)
            ..cubicTo(22, 30, 36, 18, 51, 18)
            ..cubicTo(67, 18, 79, 31, 73.5, 56)
            ..cubicTo(72, 47, 70, 41, 67, 37)
            ..cubicTo(58, 43, 44, 44, 31, 46)
            ..cubicTo(29.5, 50, 28, 54, 26.5, 58)
            ..close(),
          fill,
        );
      case 'short':
        canvas.drawPath(
          Path()
            ..moveTo(27, 52)
            ..cubicTo(24, 29, 36, 18, 51, 18)
            ..cubicTo(66, 18, 77, 29, 73, 52)
            ..cubicTo(72, 43, 70, 38, 67, 35)
            ..cubicTo(58, 37, 46, 35, 37, 31)
            ..cubicTo(32, 37, 29.5, 44, 27, 52)
            ..close(),
          fill,
        );
      case 'curly':
        canvas.drawPath(
          Path()
            ..moveTo(28, 46)
            ..cubicTo(26, 28, 38, 20, 50, 20)
            ..cubicTo(62, 20, 74, 28, 72, 46)
            ..cubicTo(64, 36, 36, 36, 28, 46)
            ..close(),
          fill,
        );
        for (var i = 0; i <= 8; i++) {
          final a = math.pi + i * math.pi / 8;
          canvas.drawCircle(_on(a, 23, 19, cy: 38), 7, fill);
        }
      case 'bun':
        canvas.drawPath(
          Path()
            ..moveTo(28, 50)
            ..cubicTo(25, 30, 37, 21, 50, 21)
            ..cubicTo(63, 21, 75, 30, 72, 50)
            ..cubicTo(69, 38, 61, 32, 50, 32)
            ..cubicTo(39, 32, 31, 38, 28, 50)
            ..close(),
          fill,
        );
        line
          ..color = hairShade
          ..strokeWidth = 1;
        canvas.drawLine(const Offset(50, 22), const Offset(50, 31), line);
      case 'bald':
        canvas.drawOval(
          Rect.fromCenter(center: const Offset(41, 32), width: 11, height: 5),
          fill..color = const Color(0x40FFFFFF),
        );
    }

    // Brows.
    line
      ..color = brow
      ..strokeWidth = female ? 1.6 : 2.6;
    canvas.drawPath(
      Path()
        ..moveTo(34, 46.5)
        ..quadraticBezierTo(39.5, 43.2, 45, 45.4),
      line,
    );
    canvas.drawPath(
      Path()
        ..moveTo(55, 45.4)
        ..quadraticBezierTo(60.5, 43.2, 66, 46.5),
      line,
    );

    // Eyes: white, a coloured iris big enough to read on a small tile, a
    // pupil and a catch light.
    final iris = _eye(c.eyes);
    for (final x in const [40.0, 60.0]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, 53), width: 11, height: 7.5),
        fill..color = const Color(0xFFFFFFFF),
      );
      canvas.drawCircle(Offset(x, 53.2), 3.3, fill..color = iris);
      canvas.drawCircle(
        Offset(x, 53.2),
        1.5,
        fill..color = const Color(0xFF121214),
      );
      canvas.drawCircle(
        Offset(x + 1.1, 52.2),
        0.8,
        fill..color = const Color(0xFFFFFFFF),
      );
      line
        ..color = female ? const Color(0xFF1A1416) : skinDeep
        ..strokeWidth = female ? 1.5 : 1.1;
      canvas.drawArc(
        Rect.fromCenter(center: Offset(x, 53), width: 11, height: 7.5),
        math.pi * 1.05,
        math.pi * 0.9,
        false,
        line,
      );
      if (female) {
        final out = x < 50 ? -1.0 : 1.0;
        canvas.drawLine(
          Offset(x + out * 5.2, 51.6),
          Offset(x + out * 7, 50.2),
          line,
        );
      }
    }

    // Nose.
    line
      ..color = skinDeep
      ..strokeWidth = 1.5;
    canvas.drawPath(
      Path()
        ..moveTo(50.5, 56)
        ..quadraticBezierTo(47, 62.5, 48.8, 63.6)
        ..quadraticBezierTo(51, 64.6, 53, 63.4),
      line,
    );

    // Cheeks.
    if (female) {
      fill.color = const Color(0x33E0605F);
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(35.5, 63.5),
          width: 8,
          height: 4.5,
        ),
        fill,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(64.5, 63.5),
          width: 8,
          height: 4.5,
        ),
        fill,
      );
    }

    // Beard and moustache, in the hair colour.
    if (c.facialHair == 'beard') {
      canvas.drawPath(
        Path()
          ..moveTo(28, 54)
          ..cubicTo(28, 74, 37, 88, 50, 88)
          ..cubicTo(63, 88, 72, 74, 72, 54)
          ..lineTo(69, 54)
          ..cubicTo(67, 63, 62, 67, 56, 67)
          ..quadraticBezierTo(50, 64.5, 44, 67)
          ..cubicTo(38, 67, 33, 63, 31, 54)
          ..close(),
        fill..color = hair,
      );
    }
    if (c.facialHair == 'beard' || c.facialHair == 'moustache') {
      canvas.drawPath(
        Path()
          ..moveTo(50, 66)
          ..cubicTo(46, 63.5, 40, 64, 37.5, 69.5)
          ..cubicTo(41, 67.5, 46, 68.6, 50, 68.2)
          ..cubicTo(54, 68.6, 59, 67.5, 62.5, 69.5)
          ..cubicTo(60, 64, 54, 63.5, 50, 66)
          ..close(),
        fill..color = c.facialHair == 'beard' ? hairShade : hair,
      );
    }

    // Mouth: a small smile. On a beard it is drawn as lips so it still
    // shows against black or brown hair.
    if (female || c.facialHair == 'beard') {
      canvas.drawPath(
        Path()
          ..moveTo(44, 70.5)
          ..quadraticBezierTo(50, 76.5, 56, 70.5)
          ..quadraticBezierTo(50, 72.4, 44, 70.5)
          ..close(),
        fill
          ..color = female
              ? Color.lerp(const Color(0xFFC0505E), skin, 0.15)!
              : const Color(0xFFB8737A),
      );
    } else {
      line
        ..color = skinDeep
        ..strokeWidth = 1.7;
      canvas.drawPath(
        Path()
          ..moveTo(44.5, 71)
          ..quadraticBezierTo(50, 75, 55.5, 71),
        line,
      );
    }

    // Glasses.
    if (c.glasses) {
      fill.color = const Color(0x2EFFFFFF);
      line
        ..color = const Color(0xFF1C1C20)
        ..strokeWidth = 1.8;
      for (final r in const [
        Rect.fromLTRB(33, 47.5, 47, 58.5),
        Rect.fromLTRB(53, 47.5, 67, 58.5),
      ]) {
        final lens = RRect.fromRectAndRadius(r, const Radius.circular(4.5));
        canvas.drawRRect(lens, fill);
        canvas.drawRRect(lens, line);
      }
      canvas.drawPath(
        Path()
          ..moveTo(47, 51.5)
          ..quadraticBezierTo(50, 49.6, 53, 51.5),
        line,
      );
      canvas.drawLine(const Offset(33, 51), const Offset(28.5, 50), line);
      canvas.drawLine(const Offset(67, 51), const Offset(71.5, 50), line);
    }

    // A knitted hat with a folded band.
    if (c.headwear) {
      final hat = _hat(c.id);
      final hatShade = Color.lerp(hat, const Color(0xFF000000), 0.25)!;
      canvas.drawCircle(
        const Offset(50, 10),
        4.5,
        fill..color = Color.lerp(hat, const Color(0xFFFFFFFF), 0.25)!,
      );
      canvas.drawPath(
        Path()
          ..moveTo(25, 40)
          ..cubicTo(25, 19, 37, 12, 50, 12)
          ..cubicTo(63, 12, 75, 19, 75, 40)
          ..close(),
        fill..color = hat,
      );
      canvas.drawRRect(
        RRect.fromLTRBR(23, 33, 77, 44, const Radius.circular(5)),
        fill..color = hatShade,
      );
      line
        ..color = Color.lerp(hatShade, const Color(0xFF000000), 0.25)!
        ..strokeWidth = 0.9;
      for (var x = 28.0; x < 75; x += 4.5) {
        canvas.drawLine(Offset(x, 35.5), Offset(x, 41.5), line);
      }
    }

    // Gold hoops.
    if (c.earrings) {
      line
        ..color = const Color(0xFFD3A03A)
        ..strokeWidth = 1.6;
      final y = c.hair == 'long' ? 66.0 : 64.5;
      canvas.drawCircle(Offset(c.hair == 'long' ? 26 : 27, y), 2.8, line);
      canvas.drawCircle(Offset(c.hair == 'long' ? 74 : 73, y), 2.8, line);
    }

    canvas.restore();
  }

  /// A point on an ellipse around the head, for curls.
  static Offset _on(double a, double rx, double ry, {double cy = 48}) =>
      Offset(50 + rx * math.cos(a), cy + ry * math.sin(a));

  static Color _skin(String v) => switch (v) {
    'light' => const Color(0xFFF6D3B3),
    'medium' => const Color(0xFFD9A06E),
    'dark' => const Color(0xFF9E6642),
    _ => const Color(0xFF603B25),
  };

  static Color _hair(String v) => switch (v) {
    'brown' => const Color(0xFF6E4327),
    'blond' => const Color(0xFFE5BE62),
    'grey' => const Color(0xFFB4B4BC),
    'red' => const Color(0xFFBD4A1E),
    _ => const Color(0xFF1E191B),
  };

  static Color _eye(String v) => switch (v) {
    'blue' => const Color(0xFF3F86DB),
    'green' => const Color(0xFF3C9A5A),
    'brown' => const Color(0xFF7A4A24),
    _ => const Color(0xFF231C1C),
  };

  /// Shirts stay in greys so the colour on a tile is the person's own.
  static Color _shirt(String id) => const [
    Color(0xFF2B2B31),
    Color(0xFF5A5A63),
    Color(0xFF8C8C96),
    Color(0xFF3F3F47),
    Color(0xFFA9A9B3),
  ][_hash(id) % 5];

  static Color _hat(String id) => const [
    Color(0xFF7A2E3A),
    Color(0xFF2F5D4A),
    Color(0xFF3B4660),
    Color(0xFF34343B),
  ][_hash(id) % 4];

  static int _hash(String id) =>
      id.codeUnits.fold(7, (h, u) => (h * 31 + u) & 0x7fffffff);

  @override
  bool shouldRepaint(covariant _FacePainter old) => old.c.id != c.id;
}
