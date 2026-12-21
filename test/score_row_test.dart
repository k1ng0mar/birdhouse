import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:birdhouse/games/game_shell.dart';

/// The score row splits its width between three cards, so a long username
/// used to be cut off mid-word. The label now scales down to fit instead,
/// which means the painted width must equal the text's intrinsic width: any
/// clipping or ellipsis would make it narrower.
void main() {
  testWidgets('a long name shrinks to fit instead of clipping', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const longName = 'Birdhousekingking pairs';

    await tester.pumpWidget(
      MaterialApp(
        home: GameShell(
          title: 'Find the Match',
          subtitle: 'Versus. Flip two, remember everything.',
          howToPlay: 'Flip two cards and remember where they were.',
          recentTurns: const [],
          scores: [
            (longName, '14'),
            ('Partner pairs', '12'),
            ('Left', '2'),
          ],
          bannerPlayer: 1,
          bannerText: 'Partner flips next.',
          gameOver: false,
          onPlayAgain: () {},
          onPassTurn: () => '',
          onResign: () => '',
          board: const SizedBox(height: 260),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull, reason: 'the row must not overflow');

    final paragraph =
        tester.renderObject<RenderParagraph>(find.text(longName));
    final painted = paragraph.size.width;
    final intrinsic = paragraph.getMaxIntrinsicWidth(double.infinity);

    expect(
      painted,
      closeTo(intrinsic, 1.0),
      reason: 'the label must render in full, not be cut off or ellipsised',
    );
    // Shrinking is the point: the label must be narrower than the screen.
    expect(painted, lessThan(412));
  });
}
