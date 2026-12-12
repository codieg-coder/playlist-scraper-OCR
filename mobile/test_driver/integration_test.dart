// Lets `flutter drive` run integration_test/ in profile mode, which (like release)
// shrinks the Android code. See .github/workflows/android-emulator.yml.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
