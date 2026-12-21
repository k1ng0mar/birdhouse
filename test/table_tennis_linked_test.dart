import 'package:birdhouse/games/table_tennis.dart';
import 'package:birdhouse/session.dart';
import 'package:birdhouse/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// Before the invite is out the table must still build and paint, name both
/// ends, and hold the serve instead of playing against nobody.
void main() {
  testWidgets('the table builds and paints before the invite is out', (
    tester,
  ) async {
    Couple.selfName = 'Bird';
    Couple.partnerName = 'Cat';
    addTearDown(() {
      Couple.selfName = '';
      Couple.partnerName = '';
    });
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: Nest.themeData(Brightness.light),
          child: const TableTennisPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Table Tennis'), findsOneWidget);
    expect(
      find.text('Versus, live. Fast hands, faster mouths.'),
      findsOneWidget,
    );
    // Bottom end is this phone, top end the partner.
    expect(find.text('Bird'), findsWidgets);
    expect(find.text('Cat'), findsWidgets);
    expect(find.text('Serve'), findsOneWidget);
    // No partner on the line yet: the table waits instead of serving.
    expect(find.text('Pair with your partner to play.'), findsOneWidget);
    // The board's own chip: the table is on screen, not just the chrome.
    expect(find.text('LIVE'), findsOneWidget);

    // A drag on the table still reaches the shared pointer path.
    await tester.dragFrom(const Offset(450, 700), const Offset(60, 0));
    await tester.pump();
    expect(find.text('LIVE'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Leave the page so its ticker and serve timer are disposed.
    await tester.pumpWidget(const SizedBox());
  });
}
