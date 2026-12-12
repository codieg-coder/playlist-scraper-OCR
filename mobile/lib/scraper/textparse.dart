/// Pull song names out of free text (captions, OCR'd on-screen text).
/// Port of songscraper/textparse.py.
library;

import 'models.dart';

final _url = RegExp(r'https?://\S+|www\.\S+', caseSensitive: false);
final _tag = RegExp(r'[#@][\w.]+');
final _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{1F900}-\u{1F9FF}\u{FE0F}\u{200D}]+',
    unicode: true);
// "1." "1)" "#1" "01 -" "1:" at the start of a line
final _numPrefix = RegExp(r'^\s*(?:#?\d{1,2}\s*[.,):\-–—]|[•\-*·]|\d{1,2}\s)\s*');
// Split one-line captions like "1. a - b 2. c - d 3. e - f"
final _inlineNums = RegExp(r'\s(?=\d{1,2}[.)]\s)');
final _separators = RegExp(r'\s+[-–—|~]\s+|\s+by\s+', caseSensitive: false);
final _letter = RegExp(r'\p{L}', unicode: true);
const _junkWords = {
  'follow', 'like', 'comment', 'share', 'subscribe', 'link in bio', 'part',
  'playlist', 'songs', 'song', 'fyp', 'foryou', 'foryoupage', 'viral',
  'original sound', 'save this', 'credit', 'tiktok', 'reels', 'repost',
};

/// Python's str.strip(chars).
String stripChars(String s, String chars) {
  var start = 0, end = s.length;
  while (start < end && chars.contains(s[start])) {
    start++;
  }
  while (end > start && chars.contains(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}

String cleanLine(String line) {
  line = line.replaceAll(_url, ' ').replaceAll(_tag, ' ').replaceAll(_emoji, ' ');
  line = line.replaceAll('“', '"').replaceAll('”', '"').replaceAll('’', "'");
  line = line.replaceAll(RegExp(r'["“”]'), '');
  line = line.replaceAll(RegExp(r'\s+'), ' ');
  return stripChars(line, ' .,:;|~*_-–—\t');
}

List<String> splitLines(String text) => [
      for (final raw in text.split(RegExp(r'[\r\n]+'))) ...raw.split(_inlineNums),
    ];

/// Turn "Song - Artist" / "Song by Artist" / "3. Song" into a [Song], or null.
Song? parseSongLine(String line, {bool requireSeparator = true}) {
  final hadNumber = _numPrefix.hasMatch(line);
  line = cleanLine(line.replaceFirst(_numPrefix, ''));
  if (line.length < 3 || line.length > 90) return null;
  final letters = _letter.allMatches(line).length;
  if (letters < 0.55 * line.replaceAll(' ', '').length) return null;
  if (_junkWords.contains(line.toLowerCase())) return null;

  final m = _separators.firstMatch(line);
  if (m != null) {
    final a = cleanLine(line.substring(0, m.start));
    final b = cleanLine(line.substring(m.end));
    if (a.isEmpty || b.isEmpty) return null;
    // "X by Y" and "X - Y": playlist posts almost always put the song first.
    return Song(title: a, artist: b, raw: line);
  }
  if (!requireSeparator || hadNumber) {
    // A bare item like "3. Bohemian Rhapsody": keep it, no artist.
    if (line.split(' ').length <= 8) return Song(title: line, raw: line);
  }
  return null;
}

List<Song> songsFromText(String text, {bool requireSeparator = true}) => [
      for (final line in splitLines(text))
        ?parseSongLine(line, requireSeparator: requireSeparator),
    ];
