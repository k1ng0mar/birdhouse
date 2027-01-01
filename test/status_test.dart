import 'package:birdhouse/api_client.dart';
import 'package:birdhouse/status.dart';
import 'package:birdhouse/ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const partner = 'Sam';

  test('neither answered maps to notAnswered', () {
    const spark = Spark('Prompt?', null, false, null);
    expect(sparkStatus(spark), SparkStatus.notAnswered);
    expect(
      sparkStatusText(sparkStatus(spark), partner),
      "Today's Spark is waiting.",
    );
    expect(sparkStatusTone(sparkStatus(spark)), StatusTone.neutral);
  });

  test('partner answered first maps to yourTurn', () {
    const spark = Spark('Prompt?', null, true, null);
    expect(sparkStatus(spark), SparkStatus.yourTurn);
    expect(
      sparkStatusText(sparkStatus(spark), partner),
      'Sam answered. Add yours to open both.',
    );
    expect(sparkStatusTone(sparkStatus(spark)), StatusTone.attention);
  });

  test('mine sealed and partner waiting maps to waiting', () {
    const spark = Spark('Prompt?', 'my answer', false, null);
    expect(sparkStatus(spark), SparkStatus.waiting);
    expect(
      sparkStatusText(sparkStatus(spark), partner),
      'Sealed. Waiting for Sam.',
    );
    expect(sparkStatusTone(sparkStatus(spark)), StatusTone.neutral);
  });

  test('server-revealed partner answer maps to revealed', () {
    const spark = Spark('Prompt?', 'my answer', true, 'their answer');
    expect(sparkStatus(spark), SparkStatus.revealed);
    expect(
      sparkStatusText(sparkStatus(spark), partner),
      'Both answers are open.',
    );
    expect(sparkStatusTone(sparkStatus(spark)), StatusTone.done);
  });

  test('revealed wins even when my answer is missing (read as data)', () {
    // The server only sends partner_answer once both answered; if it is
    // present the state is revealed, never inferred from local flags.
    const spark = Spark('Prompt?', null, true, 'their answer');
    expect(sparkStatus(spark), SparkStatus.revealed);
  });

  test('an empty partner name leaves no gap in the sentence', () {
    expect(
      sparkStatusText(SparkStatus.yourTurn, ''),
      'your partner answered. Add yours to open both.',
    );
    expect(
      sparkStatusText(SparkStatus.waiting, ''),
      'Sealed. Waiting for your partner.',
    );
  });

  test('every waiting label is distinct, so a stale one is noticeable', () {
    final labels = SparkStatus.values
        .map((s) => sparkStatusText(s, partner))
        .toSet();
    expect(labels.length, SparkStatus.values.length);
  });
}
