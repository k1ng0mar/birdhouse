import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:birdhouse/games/charades.dart';

/// Charades gained an optional two-phone seat; the shared-screen game must
/// still build and reach its prompt board with no link at all.
void main() {
  testWidgets('pass and play still builds with no link', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: CharadesPage()));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CharadesPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
