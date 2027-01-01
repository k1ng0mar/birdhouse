/// Canonical copy as data (design-system contract): strings of record
/// keyed by screen, element and state, shared by every surface that shows
/// them. Copy here is a promise about behaviour — each string is checked
/// against the code that backs it (claims must match the code).
library;

abstract final class Copy {
  /// R-3, every offline surface: sync bar, date-idea deck, join sheet.
  static const offlineMessage =
      'Offline. Nothing is sent until you reconnect.';

  /// Notes composer: a draft while the phone is offline.
  static const notesComposerNotSentOffline =
      'Not sent — offline. Nothing is sent until you reconnect.';

  /// Notes composer: a draft after a failed send.
  static const notesComposerNotSentRetry = 'Not sent. Tap send to try again.';
}
