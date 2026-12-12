// End-to-end: recorded on-screen text of the real TikTok -> real iTunes catalog -> playlist.
// Needs internet (itunes.apple.com).
@Tags(['network'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_scraper/scraper/catalog.dart';
import 'package:playlist_scraper/scraper/models.dart';
import 'package:playlist_scraper/scraper/pipeline.dart';

List<List<String>> recordedFrames() => [
      for (final f in jsonDecode(File('test/fixtures/tiktok_9_songs_frames.json').readAsStringSync())
          as List)
        (f as List).cast<String>()
    ];

/// Pretends to be ShazamKit: hears the songs at the given times.
class FakeAudio implements AudioRecognizer {
  FakeAudio(this.hears);
  final List<Song> hears;
  final askedAbout = <String, bool>{};

  @override
  Future<(List<Song>, String?)> recognize(String videoPath,
      {bool Function(String, String)? isKnown,
      required Duration timeLimit,
      required Progress progress}) async {
    for (final s in hears) {
      askedAbout[s.title] = isKnown?.call(s.title, s.artist) ?? false;
    }
    return (hears, null);
  }
}

void main() {
  const expected = [
    'Bye Bye Bye — *NSYNC',
    'Kryptonite — 3 Doors Down',
    'Oops!…I Did It Again — Britney Spears',
    'Ms. Jackson — Outkast',
    'Who Let the Dogs Out — Baha Men',
    'The Real Slim Shady — Eminem',
    'In the End — LINKIN PARK',
    "It's My Life — Bon Jovi",
    'One More Time — Daft Punk',
  ];

  test('on-screen text of the real TikTok gives all 9 songs, right artists, no junk', () async {
    final pipeline = Pipeline(
      readFrames: (path, fps, progress) async => recordedFrames(),
      catalog: Catalog(),
    );
    final r = await pipeline.run('video.mp4', useAudio: false, progress: (m, [f]) {});
    expect(r.songs.map((s) => s.toString()), expected);
    expect(r.songs.every((s) => s.verified == true && s.sources.contains('on-screen')), isTrue);
    expect(r.yearHint, 2000); // worked out from the songs themselves (themed list)
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('audio is told which songs are already known, and catalog names win', () async {
    final audio = FakeAudio([
      Song(title: 'Bye Bye Bye', artist: '*NSYNC', time: 0),
      Song(title: 'One More Time (Non Stop Remix Part Ⅱ)', artist: 'Daft Punk (다프트 펑크)',
          time: 90, shazamUrl: 'https://www.shazam.com/x'),
      Song(title: 'Mr. Brightside', artist: 'The Killers', time: 45), // not on the screen list
    ]);
    final pipeline = Pipeline(
      readFrames: (path, fps, progress) async => recordedFrames(),
      catalog: Catalog(),
      audio: audio,
    );
    final r = await pipeline.run('video.mp4', progress: (m, [f]) {});
    expect(audio.askedAbout, {
      'Bye Bye Bye': true,
      'One More Time (Non Stop Remix Part Ⅱ)': true,
      'Mr. Brightside': false,
    });
    final omt = r.songs.firstWhere((s) => s.title.startsWith('One More Time'));
    expect(omt.toString(), 'One More Time — Daft Punk');
    expect(omt.sources, ['on-screen', 'audio']);
    expect(omt.shazamUrl, 'https://www.shazam.com/x');
    expect(r.songs.length, 10); // 9 from the screen + the extra song audio heard
    expect(r.songs.map((s) => s.title).toList().indexOf('Mr. Brightside'), 4); // in time order
  }, timeout: const Timeout(Duration(minutes: 3)));
}
