import 'package:integration_test/integration_test.dart';

import '../../test/native_bridge_test.dart' as native_bridge;

// Run the same bridge checks against the library packaged in the Android app.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  native_bridge.main();
}
