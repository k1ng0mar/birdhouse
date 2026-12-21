import 'package:birdhouse/seasonal.dart';
import 'package:flutter_test/flutter_test.dart';

// The spec's four door kinds, counted in adventDoors below.
const _specKinds = {
  'Mini quiz',
  'Small gesture',
  'Date idea',
  'Game challenge',
};

void main() {
  group('adventDoors', () {
    test('has twenty-four doors in day order', () {
      expect(adventDoors, hasLength(24));
    });

    test('every door carries a spec kind and real text', () {
      for (final (kind, text) in adventDoors) {
        expect(_specKinds, contains(kind), reason: 'unexpected kind "$kind"');
        expect(text.trim(), isNotEmpty, reason: 'door with empty text');
      }
    });

    test('uses all four kinds', () {
      final seen = adventDoors.map((d) => d.$1).toSet();
      expect(seen, _specKinds);
    });
  });

  group('Seasonal.inSeason', () {
    test('is December and only December', () {
      expect(Seasonal.inSeason(DateTime(2026, 12, 1)), isTrue);
      expect(Seasonal.inSeason(DateTime(2026, 12, 31)), isTrue);
      expect(Seasonal.inSeason(DateTime(2026, 11, 30)), isFalse);
      expect(Seasonal.inSeason(DateTime(2027, 1, 1)), isFalse);
      expect(Seasonal.inSeason(DateTime(2026, 7, 18)), isFalse);
    });
  });

  group('Advent.canOpen', () {
    // In season: doors 1..24 that are today or earlier.
    test('opens today and any earlier door', () {
      final now = DateTime(2026, 12, 18);
      expect(Advent.canOpen(1, now), isTrue);
      expect(Advent.canOpen(17, now), isTrue);
      expect(Advent.canOpen(18, now), isTrue);
    });

    test('holds a door whose day has not arrived', () {
      final now = DateTime(2026, 12, 18);
      expect(Advent.canOpen(19, now), isFalse);
      expect(Advent.canOpen(24, now), isFalse);
    });

    test('refuses days outside the twenty-four', () {
      final now = DateTime(2026, 12, 31);
      expect(Advent.canOpen(0, now), isFalse);
      expect(Advent.canOpen(25, now), isFalse);
      expect(Advent.canOpen(-1, now), isFalse);
    });

    test('refuses every door out of season', () {
      final july = DateTime(2026, 7, 18);
      expect(Advent.canOpen(1, july), isFalse);
      expect(Advent.canOpen(18, july), isFalse);
    });

    test('opens the last door once its day has passed', () {
      expect(Advent.canOpen(24, DateTime(2026, 12, 24)), isTrue);
      // The 25th is still December, so door 24 is simply in the past.
      expect(Advent.canOpen(24, DateTime(2026, 12, 25)), isTrue);
      // There is no twenty-fifth door to open.
      expect(Advent.canOpen(25, DateTime(2026, 12, 25)), isFalse);
    });
  });
}
