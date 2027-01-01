import 'package:birdhouse/ui_kit.dart';
import 'package:material_ui/material_ui.dart' as material;
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'package:birdhouse/theme.dart';

material.Widget _app(material.Widget child) => material.MaterialApp(
  builder: (context, c) =>
      FTheme(data: Nest.themeData(material.Brightness.light), child: c!),
  home: child,
);

void main() {
  testWidgets('a status pill renders its label as text', (tester) async {
    await tester.pumpWidget(
      _app(
        const material.Center(
          child: StatusPill(label: 'Your turn', tone: StatusTone.attention),
        ),
      ),
    );
    expect(find.text('Your turn'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is material.Semantics && w.properties.label == 'Your turn',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a presence dot exposes a semantics label per state', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const material.Center(
          child: material.Row(
            children: [
              PresenceDot(state: PresenceState.online),
              PresenceDot(state: PresenceState.offline),
              PresenceDot(state: PresenceState.unknown),
            ],
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Partner online'), findsOneWidget);
    expect(find.bySemanticsLabel('Partner offline'), findsOneWidget);
    expect(find.bySemanticsLabel('Presence unknown'), findsOneWidget);
  });

  testWidgets('the spinner spins by default and sits still when animations are disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const material.Center(child: NestSpinner())),
    );
    expect(
      find.byType(material.CircularProgressIndicator),
      findsOneWidget,
    );

    // Reduce-motion is a real MediaQuery flag: the static dot branch must
    // replace the spinner, not just coexist with it.
    await tester.pumpWidget(
      material.MaterialApp(
        builder: (context, c) => FTheme(
          data: Nest.themeData(material.Brightness.light),
          child: material.MediaQuery(
            data: const material.MediaQueryData(disableAnimations: true),
            child: c!,
          ),
        ),
        home: const material.Center(child: NestSpinner()),
      ),
    );
    expect(
      find.byType(material.CircularProgressIndicator),
      findsNothing,
    );
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
  });

  testWidgets('a skeleton is a static block with a loading label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const material.Center(
          child: NestSkeleton(width: 100, height: 20),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    expect(find.byType(material.CircularProgressIndicator), findsNothing);
    expect(
      find.descendant(
        of: find.byType(NestSkeleton),
        matching: find.byType(material.Container),
      ),
      findsOneWidget,
    );
  });
}
