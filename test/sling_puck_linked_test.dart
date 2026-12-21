import 'package:birdhouse/games/sling_puck.dart';
import 'package:birdhouse/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the board builds and paints before the invite is out', (
    tester,
  ) async {
    // A phone-sized surface: the shell is laid out for one.
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: Nest.themeData(Brightness.light),
          child: const SlingPuckPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Sling Puck'), findsOneWidget);
    expect(
      find.text('Versus, live. First to clear your side wins the round.'),
      findsOneWidget,
    );
    expect(find.text('On your side'), findsOneWidget);

    // The board is on screen, not just the chrome around it.
    final board = find.byWidgetPredicate(
      (w) =>
          w is CustomPaint &&
          w.painter.runtimeType.toString().endsWith('SlingPainter'),
    );
    expect(board, findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);

    // A fling from the bottom row still reaches the shared pointer path.
    final rect = tester.getRect(board);
    await tester.dragFrom(
      Offset(rect.center.dx, rect.bottom - rect.height * 0.18),
      const Offset(0, -70),
    );
    await tester.pump();
    expect(find.text('LIVE'), findsOneWidget);

    // Leave the page so its ticker is disposed before the test ends.
    await tester.pumpWidget(const SizedBox());
  });
}
