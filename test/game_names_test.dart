import 'package:flutter_test/flutter_test.dart';

import 'package:birdhouse/games/game_shell.dart';
import 'package:birdhouse/session.dart';

/// Pairing can be skipped, which leaves the second seat with no name. The
/// accessor has to answer with a label instead of an empty string, or every
/// sentence built from it gains a gap (" flips next.").
void main() {
  tearDown(() {
    Couple.selfName = '';
    Couple.partnerName = '';
  });

  test('an empty seat gets a label rather than nothing', () {
    Couple.selfName = '';
    Couple.partnerName = '';
    expect(gamePlayerName(0), 'You');
    expect(gamePlayerName(1), 'Partner');
  });

  test('real names win over the fallback', () {
    Couple.selfName = 'Alex';
    Couple.partnerName = 'Faruk';
    expect(gamePlayerName(0), 'Alex');
    expect(gamePlayerName(1), 'Faruk');
  });

  test('one filled seat does not leak into the other', () {
    Couple.selfName = 'Alex';
    Couple.partnerName = '';
    expect(gamePlayerName(0), 'Alex');
    expect(gamePlayerName(1), 'Partner');
  });
}
