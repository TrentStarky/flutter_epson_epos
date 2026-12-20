import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:epson_epos_example/main.dart';

void main() {
  testWidgets('shows a tab per device and the discover controls', (WidgetTester tester) async {
    await tester.pumpWidget(const ExampleApp());
    for (final tab in ['Printer', 'Display', 'Scanner']) {
      expect(find.widgetWithText(Tab, tab), findsOneWidget);
    }
    expect(find.text('Discover'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Legacy'), findsNothing);
  });
}
