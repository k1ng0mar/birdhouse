/// The stand-in couple, used only when no server is configured (and as the
/// value lib/session.dart falls back to before /v1/me answers). Every screen
/// reads real values through `Couple` in session.dart, not from here.
abstract final class Demo {
  static const selfName = 'Maya';
  static const partnerName = 'Leo';
  static const partnerCity = 'Accra';
  static const distanceKm = 403;
  static const daysTogether = 214;
  static const streak = 37;
  static const togetherSince = '15 May';
  static const sparkQuestion =
      'What is a small thing I do that you would miss if it stopped?';
  static const partnerNote = 'saved you the last mango';
  static const nextPlanTitle = 'Video call + cook the same thing';
  static const nextPlanWhen = 'Saturday · 19:00 · in 3 days';
  static const doodleCaption = 'our place, one day';
  static const gameStrip = 'Leo played. Your move, Maya.';
}
