// The Dart port must behave exactly like the desktop Python code it was ported from.
// Fixtures were recorded from the Python version (see test/fixtures/README.md).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_scraper/scraper/screen_text.dart';
import 'package:playlist_scraper/scraper/similarity.dart';
import 'package:playlist_scraper/scraper/textparse.dart';

dynamic fixture(String name) => jsonDecode(File('test/fixtures/$name').readAsStringSync());

void main() {
  test('similarity ratio matches Python difflib exactly', () {
    final cases = fixture('difflib_ratios.json') as List;
    for (final c in cases) {
      expect(ratio(c[0] as String, c[1] as String), closeTo((c[2] as num).toDouble(), 1e-12),
          reason: '${c[0]} vs ${c[1]}');
    }
  });

  test('caption parsing', () {
    final songs = songsFromText('''Road trip playlist 🚗🔥 #fyp #roadtrip
1. Mr. Brightside - The Killers
2. Dancing Queen by ABBA
3) “Africa” – Toto
follow for part 2 @someone https://x.co''');
    expect(songs.map((s) => '${s.title}|${s.artist}'),
        ['Mr. Brightside|The Killers', 'Dancing Queen|ABBA', 'Africa|Toto']);
    expect(songsFromText('songs: 1. Yellow - Coldplay 2. Creep - Radiohead 3. Hey Ya - Outkast')
        .map((s) => s.title), ['Yellow', 'Creep', 'Hey Ya']);
  });

  for (final (name, what) in [
    ('tiktok_9_songs', 'the real TikTok'),
    ('title_list', 'the synthetic title list'),
  ]) {
    test('on-screen voting and filtering matches Python on $what', () {
      final frames = [
        for (final f in fixture('${name}_frames.json') as List) (f as List).cast<String>()
      ];
      final expected = fixture('${name}_clusters.json') as List;
      final got = clusterFrames(frames);
      expect(got.clusters.map((c) => c.variants.first.raw).toList(),
          [for (final e in expected) (e as Map)['variants'][0]]);
      for (var i = 0; i < expected.length; i++) {
        final e = expected[i] as Map, c = got.clusters[i];
        expect(c.variants.map((v) => v.raw).toList(), e['variants'], reason: 'cluster $i');
        expect(c.time, (e['time'] as num).toDouble());
        expect(c.frames, e['frames']);
      }
    });
  }

  test('word cleaning and line filtering', () {
    final lines = cleanFrameLines([
      const OcrLine([OcrWord('8', confidence: .61), OcrWord('Kryptonite', confidence: .96)], top: 20),
      const OcrLine([OcrWord('wm', confidence: .22), OcrWord('Bye', confidence: .95),
          OcrWord('bye', confidence: .95), OcrWord('bye', confidence: .96)], top: 10),
      const OcrLine([OcrWord('Oops', confidence: .95), OcrWord('|', confidence: .91),
          OcrWord('did', confidence: .96)], top: 30),
      const OcrLine([OcrWord('Who', confidence: .96), OcrWord('the.dogs:out=>—', confidence: .32)], top: 40),
      const OcrLine([OcrWord('Midnight'), OcrWord('City'), OcrWord('-'), OcrWord('M83')], top: 50),
    ]);
    expect(lines, ['Bye bye bye', 'Kryptonite', 'Oops I did', 'Who the dogs out', 'Midnight City - M83']);
  });
}
