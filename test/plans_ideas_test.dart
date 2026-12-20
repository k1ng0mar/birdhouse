import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'package:birdhouse/plans_page.dart';
import 'package:birdhouse/theme.dart';

const _ideas = [
  'Cook the same recipe, cameras on, the loser washes up on call.',
  'Same film, press play on three. Stay on call, no pausing without asking.',
  'One of you walks, the other picks every turn. End where the road decides.',
  'Show each other one street, one market or one view on video, narrated '
      'like a tour only you get.',
  'Send each other a song a week and listen together on call once.',
];

void main() {
  testWidgets('without a server the deck browses and casts no votes', (tester) async {
    addTearDown(tester.view.reset);
    // One screen tall, so the deck and its buttons are all hit-testable.
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;

    // Same shell as main.dart: material_ui's MaterialApp, then FTheme.
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FTheme(
          data: Nest.themeData(Brightness.light),
          child: child!,
        ),
        home: const PlansPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(_ideas.first), findsOneWidget);
    expect(find.text('5 left'), findsOneWidget);
    expect(find.textContaining('likes need a server'), findsOneWidget);
    expect(find.text('Matches'), findsNothing);

    // No server, no votes: the Like button is dead and the deck holds still.
    await tester.tap(find.byIcon(Icons.favorite));
    await tester.pumpAndSettle();
    expect(find.text('5 left'), findsOneWidget);

    // Swiping is how the list is browsed without a server.
    for (var i = 0; i < _ideas.length; i++) {
      await tester.drag(find.text(_ideas[i]), const Offset(-400, 0));
      await tester.pumpAndSettle();
      if (i < _ideas.length - 1) {
        expect(find.text('${_ideas.length - i - 1} left'), findsOneWidget);
      }
    }

    expect(find.text('That is all the ideas.'), findsOneWidget);

    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(find.text(_ideas.first), findsOneWidget);
    expect(find.text('5 left'), findsOneWidget);
  });
}
