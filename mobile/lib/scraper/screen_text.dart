/// Turn the text read from video frames into song guesses.
/// Port of the voting and filtering in songscraper/ocr.py; the reading itself is done on
/// the phone by ML Kit (see ../platform/text_reader.dart), which replaces Tesseract.
///
/// The same overlay is read in many frames, so readings are grouped and voted on. Lines
/// that flicker in only a few frames, headings ("Songs turning 27 years old in 2027") and
/// pieces of longer lines ("my life" while "It's my life" is on screen) are dropped.
library;

import 'dart:math' as math;

import 'models.dart';
import 'similarity.dart';
import 'textparse.dart';

/// A word as the text recognizer returned it. [confidence] is 0..1, or null if the
/// recognizer doesn't give one (ML Kit on iOS), in which case the word is trusted.
class OcrWord {
  const OcrWord(this.text, {this.confidence});
  final String text;
  final double? confidence;
}

class OcrLine {
  const OcrLine(this.words, {this.top = 0});
  final List<OcrWord> words;

  /// Distance from the top of the frame, to put lines in reading order.
  final double top;
}

const _shortOk = {
  'i', 'a', 'im', 'in', 'it', 'my', 'me', 'we', 'oh', 'do', 'be', 'go', 'no', 'so',
  'up', 'on', 'to', 'of', 'or', 'is', 'if', 'u', 'you', 'the', 'all', 'one', 'two',
  'why', 'who', 'how', 'hey', 'bad', 'out', 'her', 'his', 'she', 'he', 'and', 'not',
  'love', 'say', 'got', 'get', 'let', 'can', 'mr', 'ms', 'mrs', 'dr', 'big', 'old',
  'new', 'way', 'day', 'boy', 'man', 'run', 'fun', 'sun', 'sky', 'car', 'ice', 'hot',
};

String cleanWord(String w) {
  if (w == '|') return 'I'; // capital I is often read as a bar
  if (const ['-', '–', '—', '~'].contains(w)) return '-'; // "Song - Artist": keep it
  w = w.replaceAll(RegExp(r'[.:;=_~|]+(?=\w)'), ' '); // "the.dogs:out" -> "the dogs out"
  w = w.replaceAll(RegExp(r'[=>—–_~|«»“”"(){}\[\]<]+'), '');
  return stripChars(w, ' .,:;!?-');
}

/// One frame's recognized lines -> cleaned text lines, top to bottom.
List<String> cleanFrameLines(List<OcrLine> lines) {
  final sorted = [...lines]..sort((a, b) => a.top.compareTo(b.top));
  final out = <String>[];
  for (final line in sorted) {
    final words = <(String, double)>[];
    for (final w in line.words) {
      if (w.text.trim().isEmpty) continue;
      final cleaned = cleanWord(w.text);
      if (cleaned.isEmpty) continue;
      words.add((cleaned, (w.confidence ?? 1.0) * 100));
    }
    // Short low-confidence bits are almost always list numbers, emoji or edges.
    final kept = words
        .where((x) =>
            x.$2 >= 60 ||
            (x.$1.length > 3 && x.$2 >= 25) ||
            (_shortOk.contains(x.$1.toLowerCase()) && x.$2 >= 40))
        .toList();
    // a leading list number ("4 Ms Jackson") is not part of the title
    while (kept.isNotEmpty && RegExp(r'^\d{1,2}[.)]?$').hasMatch(kept.first.$1)) {
      kept.removeAt(0);
    }
    if (kept.isEmpty) continue;
    if (kept.map((x) => x.$2).reduce((a, b) => a + b) / kept.length < 60) continue;
    out.add(kept.map((x) => x.$1).join(' '));
  }
  return out;
}

// Video titles, not songs: "Songs turning 27 years old in 2027", "Part 2", "Guess the song"
final _heading = RegExp(
    r'\bsongs\b|years?\s*old|playlist|\bpart\s*\d|guess|challenge|\btop\s*\d+|\bthrowback|\bhits\b',
    caseSensitive: false);

String _squash(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// True if [short] is (roughly) a piece of [long]: "my life" in "it's my life".
/// How well [short] matches the best same-length piece of [long] (0..1).
double closeness(String short, String long) {
  final a = _squash(short), b = _squash(long);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a.length >= b.length) return ratio(a, b);
  if (b.contains(a)) return 1;
  final n = a.length;
  var best = 0.0;
  for (var i = 0; i <= b.length - n; i++) {
    best = math.max(best, ratio(a, b.substring(i, i + n)));
  }
  return best;
}

/// True if [short] is (roughly) a piece of [long]: "my life" in "it's my life".
bool isFragment(String short, String long) =>
    _squash(short).length < _squash(long).length && closeness(short, long) >= 0.8;

/// Python's round(): halves go to the even neighbour.
int pyRound(double x) {
  final f = x.floorToDouble();
  final diff = x - f;
  if (diff > 0.5) return f.toInt() + 1;
  if (diff < 0.5) return f.toInt();
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

class _Cluster {
  _Cluster(this.first);
  final double first;
  final List<String> order = []; // readings in the order first seen
  final Map<String, int> counts = {};
  final Map<String, Song> parsed = {};
  final Set<int> frames = {};

  /// Readings by vote, ties to the one seen first (like Counter.most_common).
  List<String> mostCommon() {
    final idx = {for (var i = 0; i < order.length; i++) order[i]: i};
    return [...order]..sort((x, y) {
        final c = counts[y]!.compareTo(counts[x]!);
        return c != 0 ? c : idx[x]!.compareTo(idx[y]!);
      });
  }
}

class ScreenText {
  ScreenText(this.clusters, this.frameTexts);

  /// Song-like text found on screen, best reading first.
  final List<TextCluster> clusters;

  /// Each frame's text, top to bottom (used to spot hints like a year).
  final List<String> frameTexts;
}

/// Group per-frame lines into voted song guesses. [frames] holds each sampled frame's
/// lines (from [cleanFrameLines]); frames are [1/fps] seconds apart.
ScreenText clusterFrames(List<List<String>> frames, {double fps = 1.0, int minFrames = 2}) {
  final clusters = <_Cluster>[];
  final frameTexts = <String>{
    for (final f in frames)
      if (f.isNotEmpty) f.join('\n'),
  }.toList();

  for (var i = 0; i < frames.length; i++) {
    for (final line in frames[i]) {
      final song = parseSongLine(line, requireSeparator: false);
      if (song == null) continue;
      final key = cleanLine(song.raw).toLowerCase();
      _Cluster? c;
      for (final cand in clusters) {
        if (cand.order.any((v) => ratio(key, v) > 0.8)) {
          c = cand;
          break;
        }
      }
      if (c == null) {
        c = _Cluster(i / fps);
        clusters.add(c);
      }
      if (!c.counts.containsKey(key)) c.order.add(key);
      c.counts[key] = (c.counts[key] ?? 0) + 1;
      c.parsed.putIfAbsent(key, () => song);
      c.frames.add(i);
    }
  }

  // Real overlay lines stay on screen for a while; misreads flicker in a few frames.
  // Compare with the steadier lines (upper quartile), since junk drags a median down.
  final headings = clusters.where((c) => c.order.any(_heading.hasMatch)).toSet();
  final counts = [
    for (final c in clusters)
      if (c.frames.length >= minFrames && !headings.contains(c)) c.frames.length
  ]..sort();
  final typical = counts.isEmpty ? 0 : counts[(counts.length * 0.75).floor()];
  final floor = math.max(minFrames, pyRound(0.12 * typical));

  final out = <TextCluster>[];
  for (final c in clusters) {
    final n = c.frames.length;
    if (n < floor || headings.contains(c)) continue;
    final ranked = c.mostCommon();
    // very short readings ("Wis", "lite") are usually misread fragments, and easily match
    // some obscure song, so they need to be on screen for longer
    if (_squash(ranked.first).length < 5 && n < 0.3 * typical) continue;
    // drop pieces of a steadier line ("my life" when "it's my life" is on screen)
    final isPiece = clusters.any((o) =>
        !identical(o, c) &&
        o.frames.length >= n &&
        o.order.take(2).any((ot) => isFragment(c.order.first, ot)));
    if (isPiece) continue;
    // drop bad readings of a steadier line ("bys bys" while "bye bye bye" is on screen)
    final isMisreading = clusters.any((o) {
      if (identical(o, c) || o.frames.length < 2 * n) return false;
      final lo = o.frames.reduce(math.min), hi = o.frames.reduce(math.max);
      if (c.frames.where((f) => lo <= f && f <= hi).length < 0.8 * n) return false;
      return c.order.take(3).any(
          (t) => o.order.take(2).any((ot) => closeness(t, ot) >= 0.6));
    });
    if (isMisreading) continue;
    out.add(TextCluster(
      [for (final k in ranked.take(3)) c.parsed[k]!],
      (c.first * 10).round() / 10,
      n,
    ));
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  return ScreenText(out, frameTexts);
}
