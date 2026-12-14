/// Finding the songs in a video's soundtrack, a clip at a time.
///
/// Same plan as the desktop version (songscraper/audio.py): the soundtrack is cut into
/// 12-second clips every 10 seconds, but only a coarse sample is checked first (every
/// third clip and the last). The gaps in between are filled in only where the clips on
/// either side heard different songs, or nothing. When the video's text already gave a
/// confirmed song list (isKnown), a gap between two clips that both heard songs from that
/// list is skipped: the list already accounts for what plays in between.
///
/// What recognizes a clip is a [ClipMatcher]: ShazamKit on the phone, a fake in tests.
library;

import 'dart:math' as math;

import 'models.dart';
import 'pipeline.dart';

/// A song recognized in one clip.
class AudioMatch {
  AudioMatch({required this.title, required this.artist, this.shazamUrl, this.cover, String? id})
      : id = id ?? '${title.toLowerCase()}|${artist.toLowerCase()}';
  final String title, artist;
  final String? shazamUrl, cover;

  /// Same id = same recording (Shazam's track id when there is one).
  final String id;
}

/// The recognizer asked to slow down; retry later.
class MatcherBusy implements Exception {
  MatcherBusy([this.message = 'busy']);
  final String message;
  @override
  String toString() => message;
}

/// Recognizes the song in a stretch of a video's soundtrack.
abstract class ClipMatcher {
  /// Opens [videoPath]; returns the soundtrack's length in seconds (0 = no audio).
  Future<double> open(String videoPath);

  /// The song playing from [start] for [length] seconds, or null if none was recognized.
  /// Throws [MatcherBusy] to be retried later; any other error counts as a failed clip.
  Future<AudioMatch?> match(double start, double length);

  Future<void> close();
}

class ChunkedAudioRecognizer implements AudioRecognizer {
  ChunkedAudioRecognizer(this.matcher,
      {this.window = 12, this.step = 10, this.maxClips = 40, this.sleep = _sleep});

  final ClipMatcher matcher;
  final double window, step;
  final int maxClips;

  /// Waiting between retries (replaced in tests).
  final Future<void> Function(Duration) sleep;

  /// After the last run: clips the soundtrack was cut into, and how many were checked.
  int clips = 0, checked = 0;

  static Future<void> _sleep(Duration d) => Future.delayed(d);

  @override
  Future<(List<Song>, String?)> recognize(String videoPath,
      {bool Function(String title, String artist)? isKnown,
      required Duration timeLimit,
      required Progress progress}) async {
    clips = checked = 0;
    final duration = await matcher.open(videoPath);
    try {
      final starts = <double>[];
      for (var t = 0.0; t < duration && starts.length < maxClips; t += step) {
        if (duration - t < 3) break; // too short to recognize
        starts.add(t);
      }
      clips = starts.length;
      if (starts.isEmpty) return (<Song>[], null);
      return await _run(starts, duration, isKnown, timeLimit, progress);
    } finally {
      await matcher.close();
    }
  }

  Future<(List<Song>, String?)> _run(List<double> starts, double duration,
      bool Function(String, String)? isKnown, Duration timeLimit, Progress progress) async {
    final results = <int, AudioMatch?>{};
    final deadline = DateTime.now().add(timeLimit);
    var failures = 0;
    Object? lastError;

    /// Recognizes clip i. False when time ran out.
    Future<bool> check(int i) async {
      var wait = const Duration(seconds: 5);
      while (true) {
        progress('Listening to audio (${results.length} of ${starts.length} clips checked)',
            results.length / starts.length);
        try {
          final len = window < duration - starts[i] ? window : duration - starts[i];
          results[i] = await matcher.match(starts[i], len);
          return true;
        } on MatcherBusy catch (e) {
          lastError = e;
          if (DateTime.now().add(wait).isAfter(deadline)) return false;
          progress('Song recognition is busy, waiting ${wait.inSeconds}s');
          await sleep(wait);
          wait = wait * 2 > const Duration(seconds: 40) ? const Duration(seconds: 40) : wait * 2;
        } catch (e) {
          lastError = e;
          failures++;
          results[i] = null;
          return true;
        }
      }
    }

    bool explained(int i) {
      final m = results[i];
      return m != null && isKnown != null && isKnown(m.title, m.artist);
    }

    final n = starts.length;
    var stopped = false;
    // coarse pass: every 3rd clip plus the last one
    final todo = {for (var i = 0; i < n; i += 3) i, n - 1}.toList()..sort();
    for (final i in todo) {
      if (!await check(i)) {
        stopped = true;
        break;
      }
    }
    // fill in gaps where the neighbours disagree or found nothing
    while (!stopped) {
      final known = results.keys.toList()..sort();
      final gaps = <int>[];
      for (var k = 0; k + 1 < known.length; k++) {
        final a = known[k], b = known[k + 1];
        if (b - a <= 1) continue;
        if (isKnown != null) {
          if (explained(a) && explained(b)) continue;
          gaps.add((a + b) ~/ 2);
        } else if (results[a] == null || results[a]!.id != results[b]?.id) {
          gaps.add((a + b) ~/ 2);
        }
      }
      if (gaps.isEmpty) break;
      for (final i in gaps) {
        if (!await check(i)) {
          stopped = true;
          break;
        }
      }
    }
    checked = results.length;

    if (failures > 0 && failures >= math.max(1, results.length - 1)) {
      throw Exception("couldn't recognize the audio ($lastError)");
    }
    if (results.isEmpty && lastError != null) {
      throw Exception('song recognition refused every clip ($lastError)');
    }
    final note = stopped
        ? 'Song recognition was busy, so only ${results.length} of $n audio clips were '
            'checked. Try again in a few minutes for the rest.'
        : null;

    final songs = <Song>[];
    final seen = <String>{};
    for (final i in results.keys.toList()..sort()) {
      final m = results[i];
      if (m == null || !seen.add(m.id)) continue;
      songs.add(Song(
        title: m.title,
        artist: m.artist,
        raw: '${m.title} - ${m.artist}',
        time: (starts[i] * 10).round() / 10,
        sources: ['audio'],
        verified: true,
        shazamUrl: m.shazamUrl ?? '',
        cover: m.cover ?? '',
      ));
    }
    return (songs, note);
  }
}
