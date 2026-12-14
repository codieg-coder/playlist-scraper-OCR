// The clip scheduling for audio recognition, on a simulated soundtrack.
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_scraper/scraper/audio.dart';

/// A soundtrack made of (title, seconds) songs back to back; a clip "hears" the song
/// playing at its middle. busyFor: how many first requests are refused as busy.
class FakeMatcher implements ClipMatcher {
  FakeMatcher(this.songs, {this.busyFor = 0, this.silentFrom});
  final List<(String, double)> songs;
  final double? silentFrom;
  int busyFor;
  final asked = <double>[];

  double get length => songs.fold(0.0, (t, s) => t + s.$2);

  @override
  Future<double> open(String videoPath) async => length;

  @override
  Future<AudioMatch?> match(double start, double len) async {
    if (busyFor > 0) {
      busyFor--;
      throw MatcherBusy();
    }
    asked.add(start);
    final mid = start + len / 2;
    if (silentFrom != null && mid >= silentFrom!) return null;
    var t = 0.0;
    for (final (title, secs) in songs) {
      if (mid < t + secs) return AudioMatch(title: title, artist: 'Artist');
      t += secs;
    }
    return null;
  }

  @override
  Future<void> close() async {}
}

Future<List<String>> run(ChunkedAudioRecognizer r, {Set<String>? known, int seconds = 150}) async {
  final (songs, note) = await r.recognize('v.mp4',
      isKnown: known == null ? null : (t, a) => known.contains(t),
      timeLimit: Duration(seconds: seconds),
      progress: (m, [f]) {});
  return [for (final s in songs) s.title];
}

void main() {
  // a 100-second montage: nine songs of ~11 seconds, like the real TikTok
  final montage = [for (var i = 1; i <= 9; i++) ('Song $i', 11.0)];

  test('one song over the whole video costs only the coarse sample', () async {
    final m = FakeMatcher([('Only song', 95)]);
    final r = ChunkedAudioRecognizer(m);
    expect(await run(r), ['Only song']);
    expect(r.clips, 10);
    expect(m.asked.length, 4); // clips 0, 3, 6 and 9 (the last)
  });

  test('a montage without a text list gets every clip it needs', () async {
    final m = FakeMatcher(montage);
    final r = ChunkedAudioRecognizer(m);
    final heard = await run(r);
    expect(heard.length, greaterThanOrEqualTo(8));
    expect(m.asked.length, r.clips); // neighbours always differ, so all get checked
  });

  test('with the full list known from the screen, audio only spot-checks', () async {
    final m = FakeMatcher(montage);
    final r = ChunkedAudioRecognizer(m);
    await run(r, known: {for (final s in montage) s.$1}, seconds: 45);
    expect(m.asked.length, 4); // the coarse sample, no gap filling
  });

  test('a sampled clip hearing a song missing from the screen list looks around it', () async {
    final songs = [...montage]..[3] = ('Not on screen', 11); // plays at 33-44s, clip 3 hears it
    final m = FakeMatcher(songs);
    final r = ChunkedAudioRecognizer(m);
    final heard =
        await run(r, known: {for (final s in montage) s.$1}..remove('Song 4'), seconds: 45);
    expect(heard, contains('Not on screen'));
    expect(m.asked, containsAll([10.0, 40.0])); // the gaps on both sides
    expect(m.asked.length, lessThan(r.clips));
  });

  test('known limit: an unlisted song played only between two sampled clips is missed', () {
    // The price of asking less: clips 3 and 6 both hear listed songs, so 44-55s is
    // never checked. The desktop OCR-first build has the same trade-off.
    final songs = [...montage]..[4] = ('Not on screen', 11);
    final m = FakeMatcher(songs);
    final r = ChunkedAudioRecognizer(m);
    expect(run(r, known: {for (final s in montage) s.$1}, seconds: 45),
        completion(isNot(contains('Not on screen'))));
  });

  test('busy answers are waited out and retried', () async {
    final waits = <Duration>[];
    final m = FakeMatcher([('Only song', 40)], busyFor: 2);
    final r = ChunkedAudioRecognizer(m, sleep: (d) async => waits.add(d));
    expect(await run(r), ['Only song']);
    expect(waits, [const Duration(seconds: 5), const Duration(seconds: 10)]);
  });

  test('when recognition stays busy past the time limit, a note says so', () async {
    final m = FakeMatcher([('Only song', 40)], busyFor: 1000);
    final r = ChunkedAudioRecognizer(m, sleep: (d) async {});
    await expectLater(run(r, seconds: 1), throwsException); // nothing at all came back
  });

  test('no soundtrack: nothing to do', () async {
    final m = FakeMatcher([]);
    final r = ChunkedAudioRecognizer(m);
    expect(await run(r), isEmpty);
    expect(m.asked, isEmpty);
  });

  test('songs come back in order, each once, with the time first heard', () async {
    final m = FakeMatcher([('A', 30), ('B', 30), ('A', 30)]);
    final r = ChunkedAudioRecognizer(m);
    final (songs, _) = await r.recognize('v.mp4',
        timeLimit: const Duration(seconds: 150), progress: (m, [f]) {});
    expect([for (final s in songs) s.title], ['A', 'B']);
    expect(songs.first.time, 0);
    expect(songs.every((s) => s.sources.contains('audio') && s.verified == true), isTrue);
  });
}
