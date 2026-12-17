import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// First letter up: usernames are handles ("bird"), avatars say "B".
/// Empty or missing names show a question mark instead of throwing.
String initialOf(String name) => name.isEmpty ? '?' : name[0].toUpperCase();

/// A circle with the first letter of a name. Colour marks the person and
/// the letter always goes with it (colour is never the only signal).
class InitialAvatar extends StatelessWidget {
  final String initial;
  final Color color;
  final Color? textColor;
  final double size;

  /// A ring in the page colour, for avatars that sit on top of a card or
  /// another avatar (the couple pair on Home and Profile).
  final bool ring;
  final double ringWidth;

  const InitialAvatar({
    super.key,
    required this.initial,
    required this.color,
    this.textColor,
    this.size = 40,
    this.ring = false,
    this.ringWidth = 2.5,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: ring
            ? Border.all(
                color: context.theme.colors.background,
                width: ringWidth,
              )
            : null,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Nest.ui(
          size * 0.42,
          size * 0.5,
          FontWeight.w700,
          color: textColor ?? Nest.n0,
        ),
      ),
    );
  }
}

/// A floating snack bar in the house style: one place builds it, so every
/// screen shows the same thing.
void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}
