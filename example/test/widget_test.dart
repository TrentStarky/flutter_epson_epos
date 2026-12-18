import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:epson_epos_example/main.dart';

void main() {
  testWidgets('shows discover controls', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrinterPage()));
    expect(find.text('Discover'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });
}
