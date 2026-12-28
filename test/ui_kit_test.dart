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
  testWidgets('a confirm sheet returns the choice', (tester) async {
    bool? result;
    await tester.pumpWidget(
      _app(
        material.Builder(
          builder: (context) => material.Center(
            child: AppButton(
              'open',
              onTap: () async {
                result = await confirmSheet(
                  context,
                  title: 'Delete this note?',
                  confirm: 'Delete',
                  destructive: true,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this note?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('a prompt sheet returns the text typed', (tester) async {
    String? result;
    await tester.pumpWidget(
      _app(
        material.Builder(
          builder: (context) => material.Center(
            child: AppButton(
              'open',
              onTap: () async {
                result = await promptSheet(
                  context,
                  title: 'Add text',
                  action: 'Place',
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(material.TextField), 'hello');
    await tester.pump();
    await tester.tap(find.text('Place'));
    await tester.pumpAndSettle();
    expect(result, 'hello');
  });

  testWidgets('a pressed AppButton compresses and settles back', (
    tester,
  ) async {
    await tester.pumpWidget(_app(AppButton('Go', onTap: () {})));
    double scaleOf() {
      final t = tester.widget<material.Transform>(
        find.descendant(
          of: find.byType(AppButton),
          matching: find.byType(material.Transform),
        ),
      );
      return t.transform.storage[0];
    }

    expect(scaleOf(), moreOrLessEquals(1.0));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(AppButton)),
    );
    // pumpAndSettle, not a single timed pump: the ticker resets its start
    // time on the first frame after a direction change, so one pump would
    // measure elapsed zero.
    await tester.pumpAndSettle();
    expect(scaleOf(), moreOrLessEquals(0.97, epsilon: 0.001));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scaleOf(), moreOrLessEquals(1.0, epsilon: 0.001));
  });
}
