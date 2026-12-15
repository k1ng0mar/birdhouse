import 'package:flutter_test/flutter_test.dart';
import 'package:birdhouse/main.dart';

void main() {
  testWidgets('Birdhouse home renders the pinned first viewport',
      (WidgetTester tester) async {
    await tester.pumpWidget(const BirdhouseApp());
    await tester.pumpAndSettle();
    expect(find.text('Together'), findsOneWidget);
    expect(find.text('347 days'), findsOneWidget);
    expect(find.text('47 day streak'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
  });
}
