import 'dart:math';

import 'package:birdhouse/games/shikaku_logic.dart';
import 'package:flutter_test/flutter_test.dart';

// The generator partitions the board first, so its own solution must always
// win. These are the three boards the app actually offers.
const _difficulties = <(String, int, int, int, int)>[
  ('easy', 5, 6, 8, 4),
  ('medium', 7, 8, 12, 6),
  ('hard', 8, 9, 16, 8),
];

void main() {
  group('generateShikaku', () {
    for (final (label, w, h, maxArea, avgArea) in _difficulties) {
      test('$label boards are solvable by construction', () {
        final random = Random(20261218);
        for (var n = 0; n < 200; n++) {
          final puzzle = generateShikaku(w, h, maxArea, avgArea, random);
          final where = '$label puzzle $n';

          expect(puzzle.width, w, reason: where);
          expect(puzzle.height, h, reason: where);
          expect(puzzle.solution, isNotEmpty, reason: where);
          expect(
            puzzle.clues.length,
            puzzle.solution.length,
            reason: '$where: one clue per rectangle',
          );

          // The partition the generator built is itself a legal solution.
          expect(
            isShikakuSolved(puzzle.solution, puzzle.clues, w, h),
            isTrue,
            reason: where,
          );

          for (final rect in puzzle.solution) {
            expect(
              isLegalPlacement(rect, puzzle.clues),
              isTrue,
              reason: '$where: $rect holds exactly one matching clue',
            );
            expect(
              rect.x + rect.w,
              lessThanOrEqualTo(w),
              reason: '$where: $rect stays on the board',
            );
            expect(
              rect.y + rect.h,
              lessThanOrEqualTo(h),
              reason: '$where: $rect stays on the board',
            );
          }

          // Exact cover: no two rectangles share a cell.
          for (var i = 0; i < puzzle.solution.length; i++) {
            for (var j = i + 1; j < puzzle.solution.length; j++) {
              expect(
                puzzle.solution[i].overlaps(puzzle.solution[j]),
                isFalse,
                reason: '$where: ${puzzle.solution[i]} vs ${puzzle.solution[j]}',
              );
            }
          }
        }
      });
    }
  });

  group('isLegalPlacement', () {
    test('rejects a rectangle whose area does not match its clue', () {
      const clues = [ShikakuClue(0, 0, 6)];
      // Same single clue, but 2x3 covers it and 2x2 does not.
      expect(isLegalPlacement(const ShikakuRect(0, 0, 2, 3), clues), isTrue);
      expect(isLegalPlacement(const ShikakuRect(0, 0, 2, 2), clues), isFalse);
    });

    test('rejects a rectangle holding no clue', () {
      const clues = [ShikakuClue(4, 4, 4)];
      expect(isLegalPlacement(const ShikakuRect(0, 0, 2, 2), clues), isFalse);
    });

    test('rejects a rectangle holding two clues', () {
      const clues = [ShikakuClue(0, 0, 4), ShikakuClue(1, 1, 4)];
      expect(isLegalPlacement(const ShikakuRect(0, 0, 2, 2), clues), isFalse);
    });
  });

  group('isShikakuSolved', () {
    test('an empty board is not a solution', () {
      const clues = [ShikakuClue(0, 0, 4)];
      expect(isShikakuSolved(const [], clues, 2, 2), isFalse);
    });

    test('a board with a gap is not a solution', () {
      const clues = [ShikakuClue(0, 0, 4), ShikakuClue(2, 0, 2)];
      const placed = [ShikakuRect(0, 0, 2, 2)]; // right column uncovered
      expect(isShikakuSolved(placed, clues, 4, 2), isFalse);
    });
  });
}
