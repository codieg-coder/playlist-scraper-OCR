// Runs the real phone pipeline (native frame grabbing + ML Kit text recognition + the
// iTunes catalog) on an Android emulator or a device, on short test videos.
//
// The videos are only bundled for this test (CI adds them as assets, see
// .github/workflows/android-emulator.yml), so the store app stays small. To run it
// yourself on a connected phone:
//   1. add under `flutter:` in pubspec.yaml:   assets: [integration_test/videos/]
//   2. flutter test integration_test
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:playlist_scraper/platform/text_reader.dart';
import 'package:playlist_scraper/scraper/catalog.dart';
import 'package:playlist_scraper/scraper/models.dart';
import 'package:playlist_scraper/scraper/pipeline.dart';

/// (title, artist) the video shows; artist null = any artist the catalog picks.
typedef Expected = (String, String?);

/// Shown in a video, but fine to miss: "Redbone - Childish Gambin" is cut off, and ML Kit
/// reads it without the dash, so neither the catalog nor the "Song - Artist" rule can
/// vouch for it.
const optional = {'Redbone'};

const videos = <String, List<Expected>>{
  // titles only, numbered list growing over time, like the real TikTok montages
  'title_list.mp4': [
    ('Bye Bye Bye', '*NSYNC'),
    ('Kryptonite', '3 Doors Down'),
    ('Oops!…I Did It Again', 'Britney Spears'),
    ('Ms. Jackson', 'Outkast'),
    ('Who Let the Dogs Out', 'Baha Men'),
    ('The Real Slim Shady', 'Eminem'),
    ('In the End', 'LINKIN PARK'),
    ("It's My Life", 'Bon Jovi'),
    ('One More Time', 'Daft Punk'),
  ],
  // "Song - Artist" lines in four different caption styles
  'four_styles.mp4': [
    ('Sunday Morning', 'Maroon 5'),
    ('Electric Feel', 'MGMT'),
    ('Ribs', null),
    ('Dreams', 'Fleetwood Mac'),
    ('Pink + White', 'Frank Ocean'),
    ('Heat Waves', 'Glass Animals'),
    ('Feels Like We Only Go Backwards', 'Tame Impala'),
    ("Don't Stop Me Now", 'Queen'),
    ('September', 'Earth, Wind & Fire'),
    ('Kids', 'MGMT'),
  ],
  // plain list; "Redbone - Childish Gambin" is cut off on screen
  'simple.mp4': [
    ('Midnight City', 'M83'),
    ('Nightcall', 'Kavinsky'),
    ('Redbone', null),
    ('Electric Feel', 'MGMT'),
  ],
};

String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final MapEntry(key: name, value: expected) in videos.entries) {
    testWidgets('finds the songs in $name', (tester) async {
      final data = await rootBundle.load('integration_test/videos/$name');
      final dir = await getTemporaryDirectory();
      final video = File('${dir.path}/$name');
      await video.writeAsBytes(data.buffer.asUint8List(), flush: true);

      final pipeline = Pipeline(readFrames: mlKitFrameReader(), catalog: Catalog());
      final watch = Stopwatch()..start();
      // runAsync: real platform channels and HTTP, not the test's fake clock
      final result = (await tester.runAsync(() => pipeline.run(video.path,
          useAudio: false, progress: (message, [fraction]) {})))!;

      // Everything goes to the log, so a CI failure shows what the phone actually read.
      print('=== $name: ${result.songs.length} songs in ${watch.elapsed.inSeconds}s');
      for (final c in result.screenText.clusters) {
        print('  read ${c.frames}x: ${c.variants.map((v) => v.raw).join(' | ')}');
      }
      for (final Song s in result.songs) {
        print('  -> ${s.listLine}  ${s.verified == true ? '' : '(unverified)'} ${s.sources}');
      }
      for (final n in result.notes) {
        print('  note: $n');
      }

      final missing = <String>[];
      for (final (title, artist) in expected) {
        final hit = result.songs.where((s) => norm(s.title) == norm(title));
        if (hit.isEmpty) {
          if (!optional.contains(title)) missing.add(title);
        } else if (artist != null && norm(hit.first.artist) != norm(artist)) {
          missing.add('$title (got artist ${hit.first.artist})');
        }
      }
      final extra = [
        for (final s in result.songs)
          if (!expected.any((e) => norm(e.$1) == norm(s.title))) s.listLine
      ];
      expect(missing, isEmpty, reason: 'songs not found');
      expect(extra, isEmpty, reason: 'songs that are not in the video');
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
