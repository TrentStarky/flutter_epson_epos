// This is a basic Flutter integration test.
//
// Since integration tests run in a full Flutter application, they can interact
// with the host side of a plugin implementation, unlike Dart unit tests.
//
// For more information about Flutter integration tests, please see
// https://docs.flutter.dev/cookbook/testing/integration/introduction


import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:epson_epos/epson_epos.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('discovery returns a list (may be empty)', (tester) async {
    final printers = await EpsonEPOS.onDiscovery(
      type: EpsonEPOSPortType.TCP,
      timeout: const Duration(seconds: 2),
    );
    expect(printers, isNotNull);
  });
}
