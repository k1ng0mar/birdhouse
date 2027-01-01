import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:birdhouse/main.dart';
import 'package:birdhouse/ui_kit.dart';

/// The collapsed bar must cost less room than the full bar, and the page
/// must keep its height when the bar collapses. Guards the Align footer
/// swallowing the whole scaffold (page vanished, icon sat mid-screen).
void main() {
  testWidgets('collapsed nav costs less room and keeps the page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: BirdhouseShell(onSignOut: ({bool everywhere = false}) {}),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final pageFull = tester.getSize(find.byType(IndexedStack)).height;

    // idle timer (4s) collapses the bar
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));

    final pageCollapsed = tester.getSize(find.byType(IndexedStack)).height;

    expect(
      find
          .byWidgetPredicate((w) => w is NestNavBar && !w.tucked)
          .hitTestable(),
      findsNothing,
      reason: 'the full bar must be clipped away and inert when collapsed',
    );
    expect(
      pageCollapsed,
      greaterThan(0),
      reason: 'the page must not disappear when the bar collapses',
    );
    expect(
      pageCollapsed,
      greaterThan(pageFull),
      reason: 'the collapsed bar must leave the page more room, not less',
    );
  });
}
