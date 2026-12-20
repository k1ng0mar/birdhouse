import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Single source for brand identity. Screens read name, wordmark and logo
/// from here, never hardcode them, so a rename is a one-file change.
abstract final class AppConfig {
  static const name = 'Birdhouse';
  static const wordmark = 'birdhouse';
  static const tagline = 'Our little world.';

  /// Backend base URL, set at build time once the VPS hostname exists:
  /// flutter build apk --dart-define=BIRDHOUSE_SERVER=https://host
  /// Empty (the default) means no server: the app shows empty states instead
  /// of stand-in data.
  static const serverUrl = String.fromEnvironment('BIRDHOUSE_SERVER');
}

/// Logo B: black birdhouse silhouette, entrance hole split cobalt/tangerine,
/// white perch. Drawn, not an asset, so it recolours with the theme.
class BirdhouseMark extends StatelessWidget {
  final double size;
  final Color? houseColor;

  const BirdhouseMark({super.key, this.size = 72, this.houseColor});

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(
        house: houseColor ?? (dark ? Nest.n50 : Nest.n900),
        perch: dark ? Nest.n900 : Nest.n0,
        left: Nest.partnerA(context),
        right: Nest.partnerB(context),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final Color house;
  final Color perch;
  final Color left;
  final Color right;

  const _MarkPainter({
    required this.house,
    required this.perch,
    required this.left,
    required this.right,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    final paint = Paint()..color = house;
    // Roof and body as one silhouette.
    final body = Path()
      ..moveTo(50 * s, 6 * s)
      ..lineTo(88 * s, 40 * s)
      ..lineTo(78 * s, 40 * s)
      ..lineTo(78 * s, 92 * s)
      ..lineTo(22 * s, 92 * s)
      ..lineTo(22 * s, 40 * s)
      ..lineTo(12 * s, 40 * s)
      ..close();
    canvas.drawPath(body, paint);
    // Entrance hole, split between the two partner colours.
    final hole = Rect.fromCircle(
      center: Offset(50 * s, 56 * s),
      radius: 15 * s,
    );
    canvas.drawArc(hole, 1.5708, 3.1416, true, Paint()..color = left);
    canvas.drawArc(hole, -1.5708, 3.1416, true, Paint()..color = right);
    // Perch.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(38 * s, 78 * s, 24 * s, 5 * s),
        Radius.circular(2.5 * s),
      ),
      Paint()..color = perch,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      house != old.house || left != old.left || right != old.right;
}

/// Wordmark with the cobalt full stop.
class Wordmark extends StatelessWidget {
  final double size;
  const Wordmark({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return RichText(
      text: TextSpan(
        style: Nest.display(
          size,
          size * 1.15,
          FontWeight.w800,
          color: dark ? Nest.n50 : Nest.n900,
        ),
        children: [
          const TextSpan(text: AppConfig.wordmark),
          TextSpan(
            text: '.',
            style: TextStyle(color: Nest.partnerA(context)),
          ),
        ],
      ),
    );
  }
}
