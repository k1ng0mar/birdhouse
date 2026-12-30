import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'theme.dart';
import 'ui_kit.dart';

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

/// One of the four characters a partner can pick in first-run. The [id] is
/// stored by the server (users.character), so keep the list in step with
/// server/src/handlers.rs.
class BirdhouseCharacter {
  final String id;
  final String name;
  final String blurb;
  final IconData icon;
  final Color color;

  const BirdhouseCharacter(
    this.id,
    this.name,
    this.blurb,
    this.icon,
    this.color,
  );
}

const characters = <BirdhouseCharacter>[
  BirdhouseCharacter(
    'robin',
    'Robin',
    'Bright and early',
    Icons.flutter_dash,
    Color(0xFFE4572E),
  ),
  BirdhouseCharacter(
    'sparrow',
    'Sparrow',
    'Small and steady',
    Icons.emoji_nature,
    Color(0xFFC28A1E),
  ),
  BirdhouseCharacter(
    'owl',
    'Owl',
    'Up late with you',
    Icons.nightlight_round,
    Color(0xFF6C63A8),
  ),
  BirdhouseCharacter(
    'swan',
    'Swan',
    'Calm on the water',
    Icons.water,
    Color(0xFF3E8E9E),
  ),
];

BirdhouseCharacter? characterById(String? id) {
  for (final c in characters) {
    if (c.id == id) return c;
  }
  return null;
}

/// The character a partner picked, or the initial circle when there is none
/// (an account set up before first-run, or a server without the pick).
class CharacterAvatar extends StatelessWidget {
  final String? character;
  final String initial;
  final Color color;
  final Color? textColor;
  final double size;
  final bool ring;
  final double ringWidth;

  const CharacterAvatar({
    super.key,
    this.character,
    required this.initial,
    required this.color,
    this.textColor,
    this.size = 40,
    this.ring = false,
    this.ringWidth = 2.5,
  });

  @override
  Widget build(BuildContext context) {
    final picked = characterById(character);
    if (picked == null) {
      return InitialAvatar(
        initial: initial,
        color: color,
        textColor: textColor,
        size: size,
        ring: ring,
        ringWidth: ringWidth,
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: picked.color,
        shape: BoxShape.circle,
        border: ring
            ? Border.all(
                color: context.theme.colors.background,
                width: ringWidth,
              )
            : null,
      ),
      alignment: Alignment.center,
      child: Icon(picked.icon, size: size * 0.5, color: Nest.n0),
    );
  }
}

/// A short message in the house style (ui_kit.dart): one place builds it, so every
/// screen shows the same thing.
void showToast(BuildContext context, String message) =>
    showAppToast(context, message);
