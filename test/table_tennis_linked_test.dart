import 'package:birdhouse/games/table_tennis.dart';
import 'package:birdhouse/session.dart';
import 'package:birdhouse/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// Table Tennis gained an optional two-phone seat; with no link at all the
/// shared-screen game must still build, paint and keep its old names.
void main() {
  testWidgets('pass and play still builds and paints the table', (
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
      find.text('Versus, live on this screen. Fast hands, faster mouths.'),
      findsOneWidget,
    );
    // Bottom end is this phone, top end the partner, as before.
    expect(find.text('Bird'), findsWidgets);
    expect(find.text('Cat'), findsWidgets);
    expect(find.text('Serve'), findsOneWidget);
    expect(
      find.text('Bird serves. Drag your paddle, Cat, get ready.'),
      findsOneWidget,
    );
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
