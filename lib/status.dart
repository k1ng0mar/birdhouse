/// Canonical status vocabulary (spec Flow B, rulings R-6/R-21c): every
/// waiting label derives from the server's state, so it clears the moment
/// that state changes — never a locally guessed timer or a label that
/// outlives the thing it describes.
///
/// The server reveals the partner's answer only when both have answered
/// (R-16), so "results ready" and "revealed" arrive in the same state and
/// read as one here; no client-side inference from local timestamps.
library;

import 'api_client.dart';
import 'ui_kit.dart';

/// The four Daily Spark states the server can actually report.
enum SparkStatus {
  /// Neither phone has answered.
  notAnswered,

  /// The partner answered; mine is the one that opens both.
  yourTurn,

  /// Mine is sealed; the partner has not answered yet.
  waiting,

  /// Both answers are open (the server sent the partner's answer).
  revealed,
}

/// Maps the server's Spark state to its canonical status. Read as data:
/// the partner's answer existing at all means the server revealed it.
SparkStatus sparkStatus(Spark spark) {
  if (spark.partnerAnswer != null) return SparkStatus.revealed;
  if (spark.myAnswer != null) return SparkStatus.waiting;
  if (spark.partnerAnswered) return SparkStatus.yourTurn;
  return SparkStatus.notAnswered;
}

/// The label of record for each state. [partner] is the partner's display
/// name; an empty name falls back so no sentence renders with a gap.
String sparkStatusText(SparkStatus status, String partner) {
  final p = partner.isEmpty ? 'your partner' : partner;
  return switch (status) {
    SparkStatus.notAnswered => "Today's Spark is waiting.",
    SparkStatus.yourTurn => '$p answered. Add yours to open both.',
    SparkStatus.waiting => 'Sealed. Waiting for $p.',
    SparkStatus.revealed => 'Both answers are open.',
  };
}

/// The pill tone of record for each state: attention only where this
/// phone can act, done only where the wait is genuinely over.
StatusTone sparkStatusTone(SparkStatus status) => switch (status) {
  SparkStatus.notAnswered => StatusTone.neutral,
  SparkStatus.yourTurn => StatusTone.attention,
  SparkStatus.waiting => StatusTone.neutral,
  SparkStatus.revealed => StatusTone.done,
};
