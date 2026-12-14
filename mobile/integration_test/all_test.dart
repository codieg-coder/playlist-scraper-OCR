// Everything that runs on the emulator in CI, in one app build.
import 'package:flutter_test/flutter_test.dart';

import 'app_test.dart' as app;
import 'audio_test.dart' as audio;

void main() {
  group('audio clips', audio.main);
  group('scraping', app.main);
}
