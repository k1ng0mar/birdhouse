import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

/// Birdhouse design tokens.
/// "Black and white interface. Colour comes from the couple."
abstract final class Nest {
  // Neutral ramp
  static const n0 = Color(0xFFFFFFFF);
  static const n50 = Color(0xFFF6F6F7);
  static const n100 = Color(0xFFEDEDEF);
  static const n200 = Color(0xFFDEDEE2);
  static const n300 = Color(0xFFC4C4CA);
  static const n400 = Color(0xFF9A9AA3);
  static const n500 = Color(0xFF6E6E77);
  static const n600 = Color(0xFF515159);
  static const n700 = Color(0xFF38383F);
  static const n800 = Color(0xFF232327);
  static const n900 = Color(0xFF161619);
  static const n950 = Color(0xFF0C0C0E);

  // Partner accents — mark WHO did something. Never chrome.
  static const cobalt = Color(0xFF2F55F5); // partner A (light)
  static const cobaltDark = Color(0xFF7D97FF);
  static const cobaltDeep = Color(0xFF1B37B0);
  static const tangerineBase = Color(0xFFFF6A2B); // partner B (light)
  static const tangerineDark = Color(0xFFFF8A55);
  static const tangerineDeep = Color(0xFFA83A08);

  // Citron: the streak's alone.
  static const citron = Color(0xFFF2DC1D);
  static const citronDark = Color(0xFFF7E54A);
  static const citronDeep = Color(0xFF6B6000);

  // Status semantics.
  static const green = Color(0xFF14995A);
  static const greenDark = Color(0xFF3FCB87);
  static const red = Color(0xFFD92D43);
  static const redDark = Color(0xFFFF6B7D);

  static Color partnerA(BuildContext context) =>
      _dark(context) ? cobaltDark : cobalt;
  static Color partnerB(BuildContext context) =>
      _dark(context) ? tangerineDark : tangerineBase;

  /// Text-specific accent variants (spec §17: Deep is the text ramp in light).
  static Color partnerAText(BuildContext context) =>
      _dark(context) ? cobaltDark : cobaltDeep;
  static Color partnerBText(BuildContext context) =>
      _dark(context) ? tangerineDark : tangerineDeep;
  static Color streakColor(BuildContext context) =>
      _dark(context) ? citronDark : citron;
  static Color online(BuildContext context) =>
      _dark(context) ? greenDark : green;

  static bool _dark(BuildContext context) =>
      MediaQuery.platformBrightnessOf(context) == Brightness.dark;

  static FColors nestColors(Brightness brightness) => brightness == .light
      ? const FColors(
          brightness: .light,
          systemOverlayStyle: .dark,
          barrier: Color(0x33000000),
          background: n0,
          foreground: n900,
          primary: n900,
          primaryForeground: n0,
          secondary: n50,
          secondaryForeground: n900,
          muted: n50,
          mutedForeground: n500,
          destructive: red,
          destructiveForeground: n0,
          error: red,
          errorForeground: n0,
          border: n100,
        )
      : const FColors(
          brightness: .dark,
          systemOverlayStyle: .light,
          barrier: Color(0x7A000000),
          background: n950,
          foreground: n50,
          primary: n50,
          primaryForeground: n950,
          secondary: n900,
          secondaryForeground: n50,
          muted: n900,
          mutedForeground: n400,
          destructive: redDark,
          destructiveForeground: n950,
          error: redDark,
          errorForeground: n950,
          border: n800,
        );

  static FThemeData themeData(Brightness brightness) {
    final colors = nestColors(brightness);
    return FThemeData(
      debugLabel: 'Birdhouse ${brightness.name}',
      colors: colors,
      typography: FTypography.inherit(
        colors: colors,
        defaultFontFamily: 'Switzer',
      ),
    );
  }

  /// Cabinet Grotesk, the display voice: counter (56/60/800), titles, questions.
  static TextStyle display(
    double size,
    double height,
    FontWeight weight, {
    Color? color,
  }) => TextStyle(
    fontFamily: 'Cabinet Grotesk',
    fontSize: size,
    height: height / size,
    fontWeight: weight,
    color: color,
  );

  /// Switzer, the UI voice.
  static TextStyle ui(
    double size,
    double height,
    FontWeight weight, {
    Color? color,
  }) => TextStyle(
    fontFamily: 'Switzer',
    fontSize: size,
    height: height / size,
    fontWeight: weight,
    color: color,
  );
}

/// Metric tokens (design-system contract): the numbers every screen
/// shares, named once. Additive — nothing existing is renamed.
abstract final class NestTargets {
  /// The smallest touch target anywhere in the app (WCAG 2.5.8).
  static const minTouch = 48.0;

  /// The docked navigation bar's height, without the system inset.
  static const navBar = 64.0;

  /// The tucked navigation circle.
  static const navTucked = 54.0;
}

abstract final class NestRadii {
  static const pill = 999.0;
  static const card = 24.0;
  static const block = 8.0;
}

abstract final class NestMotion {
  static const fast = Duration(milliseconds: 200);
  static const settle = Duration(milliseconds: 350);
  static const tuck = Duration(milliseconds: 280);
}
