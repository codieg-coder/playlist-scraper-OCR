/// Run every source on one video and merge the results into one playlist.
/// Port of songscraper/pipeline.py (OCR-first build): text is read and checked first, and
/// audio (ShazamKit, added next) only looks for songs the text didn't already find.
library;

import 'catalog.dart';
import 'models.dart';
import 'screen_text.dart';
import 'textparse.dart';

typedef Progress = void Function(String message, [double? fraction]);

/// Reads a video's frames and returns each frame's cleaned text lines (see
/// [cleanFrameLines]). Implemented on the phone with native frame grabbing + ML Kit.
typedef FrameReader = Future<List<List<String>>> Function(String videoPath, double fps,
    Progress progress);

/// Audio recognition (ShazamKit). [isKnown] says whether a song is already on the list
/// found in the video's text, so audio can skip those parts.
abstract class AudioRecognizer {
  Future<(List<Song>, String?)> recognize(String videoPath,
      {bool Function(String title, String artist)? isKnown,
      required Duration timeLimit,
      required Progress progress});
}

class ScrapeResult {
  ScrapeResult({
    required this.songs,
    required this.notes,
    required this.bySource,
    required this.screenText,
    this.yearHint,
  });
  final List<Song> songs;

  /// Things the user should know (partial audio, catalog unreachable...).
  final List<String> notes;
  final Map<String, int> bySource;

  /// What was read on screen, for the "what the app read" view.
  final ScreenText screenText;
  final int? yearHint;
}

bool sameSong(Song a, Song b) {
  final ta = norm(a.title), tb = norm(b.title);
  final aa = norm(a.artist), ab = norm(b.artist);
  // straight match, or title/artist written the other way round
  if (sim(ta, tb) > 0.85 && (aa.isEmpty || ab.isEmpty || sim(aa, ab) > 0.6)) return true;
  if (aa.isNotEmpty && ab.isNotEmpty && sim(ta, ab) > 0.85 && sim(aa, tb) > 0.85) return true;
  return false;
}

// Higher = more trustworthy when the same song comes from several places
const _sourceRank = {'audio': 3, 'metadata': 2, 'caption': 1, 'on-screen': 0};

/// Copy [s]'s non-empty fields over [m] (Python's `m.update({k: v ... if v})`).
void _absorb(Song m, Song s) {
  if (s.title.isNotEmpty) m.title = s.title;
  if (s.artist.isNotEmpty) m.artist = s.artist;
  if (s.raw.isNotEmpty) m.raw = s.raw;
  if (s.time != null && s.time != 0) m.time = s.time;
  if (s.verified == true) m.verified = true;
  if (s.cover.isNotEmpty) m.cover = s.cover;
  if (s.year != null) m.year = s.year;
  if (s.album.isNotEmpty) m.album = s.album;
  if (s.shazamUrl.isNotEmpty) m.shazamUrl = s.shazamUrl;
}

List<Song> merge(Map<String, List<Song>> groups) {
  final merged = <Song>[];
  groups.forEach((source, songs) {
    for (final orig in songs) {
      final s = orig.copy()..sources = [source];
      Song? m;
      for (final x in merged) {
        if (sameSong(x, s)) {
          m = x;
          break;
        }
      }
      if (m == null) {
        merged.add(s);
        continue;
      }
      if (m.sources.contains(source)) continue;
      // Show the catalog's clean spelling when we have it; otherwise the spelling from the
      // most reliable source.
      final keepTime = m.time, keepShazam = m.shazamUrl;
      if (s.verified == true && m.verified != true) {
        _absorb(m, s);
      } else if (m.verified != true &&
          _sourceRank[source]! > m.sources.map((x) => _sourceRank[x]!).reduce((a, b) => a > b ? a : b)) {
        _absorb(m, s);
      }
      if (keepTime != null) m.time = keepTime;
      if (keepShazam.isNotEmpty) m.shazamUrl = keepShazam;
      // fill in whatever the kept entry is still missing (e.g. audio's Shazam link)
      if (m.time == null && s.time != null) m.time = s.time;
      if (m.shazamUrl.isEmpty) m.shazamUrl = s.shazamUrl;
      if (m.cover.isEmpty) m.cover = s.cover;
      m.sources.add(source);
    }
  });
  // keep the order songs appear in the video; untimed ones (caption) go last
  final indexed = merged.asMap().entries.toList()
    ..sort((x, y) {
      final ux = x.value.time == null, uy = y.value.time == null;
      if (ux != uy) return ux ? 1 : -1;
      final c = (x.value.time ?? 0).compareTo(y.value.time ?? 0);
      return c != 0 ? c : x.key.compareTo(y.key); // stable, like Python's sort
    });
  return [for (final e in indexed) e.value];
}

class _Checked {
  _Checked(this.song, this.variants);
  Song song;
  final List<Song> variants;
}

class Pipeline {
  Pipeline({required this.readFrames, required this.catalog, this.audio, this.fps = 1.0});

  final FrameReader readFrames;
  final Catalog catalog;
  final AudioRecognizer? audio;
  final double fps;

  /// Swap each guess for its catalog match. Unmatched guesses are dropped, or kept and
  /// flagged verified=false when [keepUnmatched] is "all", or "structured" (only clear
  /// "Song - Artist" lines). Throws [CatalogUnavailable].
  Future<List<_Checked>> _verify(List<List<Song>> cands, double? Function(int) timeOf, int? year,
      {String keepUnmatched = 'none'}) async {
    final out = <_Checked>[];
    for (var ci = 0; ci < cands.length; ci++) {
      final variants = cands[ci];
      Song? match;
      for (final v in variants.take(3)) {
        match = await catalog.lookup(v.title, artist: v.artist, year: year);
        if (match != null) break;
      }
      if (match != null) {
        out.add(_Checked(match..raw = variants.first.raw..time = timeOf(ci), variants));
      } else if (keepUnmatched == 'all' ||
          (keepUnmatched == 'structured' && variants.first.artist.isNotEmpty)) {
        out.add(_Checked(variants.first.copy()..verified = false..time = timeOf(ci), variants));
      }
    }
    return out;
  }

  /// If most matched songs come from one year (a themed list), return that year.
  static int? _themedYear(Iterable<Song> songs) {
    final years = [for (final s in songs) if (s.year != null) s.year!]..sort();
    if (years.length < 4) return null;
    final mid = years[years.length ~/ 2];
    final near = years.where((y) => (y - mid).abs() <= 1).length;
    return near >= 0.6 * years.length ? mid : null;
  }

  /// Look up songs that don't fit the theme again, preferring versions from that year
  /// ("One More Time" -> Daft Punk 2000, not blink-182 2023).
  Future<void> _recheckOutliers(List<_Checked> checked, int year) async {
    for (final c in checked) {
      final s = c.song;
      if (s.verified != true || s.year == null || (s.year! - year).abs() <= 1) continue;
      for (final v in c.variants.take(3)) {
        final m = await catalog.lookup(v.title, artist: v.artist, year: year);
        if (m != null && m.year != null && (m.year! - year).abs() <= 1) {
          c.song = m
            ..raw = s.raw
            ..time = s.time;
          break;
        }
      }
    }
  }

  Future<ScrapeResult> run(String videoPath,
      {String caption = '', bool useAudio = true, required Progress progress}) async {
    final notes = <String>[];

    // 1) Text first: on-screen text and caption. All on the phone or catalog lookups,
    //    none of it touches Shazam.
    progress('Reading on-screen text', 0);
    final frames = await readFrames(videoPath, fps, progress);
    final screen = clusterFrames(frames, fps: fps);
    final capSongs = songsFromText(caption);
    var year = yearHint([caption, ...screen.frameTexts]);

    var onScreen = <Song>[], capChecked = <Song>[];
    if (screen.clusters.isNotEmpty || capSongs.isNotEmpty) {
      progress('Checking songs against the music catalog');
      try {
        final cap = await _verify([for (final s in capSongs) [s]], (_) => null, year,
            keepUnmatched: 'all');
        final scr = await _verify([for (final c in screen.clusters) c.variants],
            (i) => screen.clusters[i].time, year,
            keepUnmatched: 'structured');
        if (year == null) {
          year = _themedYear([...cap, ...scr].map((c) => c.song));
          if (year != null) {
            await _recheckOutliers(cap, year);
            await _recheckOutliers(scr, year);
          }
        }
        capChecked = [for (final c in cap) c.song];
        onScreen = [for (final c in scr) c.song];
      } on CatalogUnavailable catch (e) {
        notes.add("Couldn't check songs against the music catalog, so on-screen results are "
            'unchecked and may contain misreadings ($e).');
        capChecked = capSongs;
        onScreen = [
          for (final c in screen.clusters) c.variants.first.copy()..time = c.time,
        ];
      }
    }

    // 2) Audio second, only looking beyond the songs the text already confirmed.
    final groups = <String, List<Song>>{'caption': capChecked, 'on-screen': onScreen};
    final rec = audio;
    if (useAudio && rec != null) {
      final known = [...onScreen, ...capChecked].where((s) => s.verified == true).toList();
      progress(known.isEmpty
          ? 'Listening to audio'
          : 'Listening for songs beyond the ${known.length} found on screen');
      try {
        final (songs, note) = await rec.recognize(videoPath,
            isKnown: known.isEmpty
                ? null
                : (t, a) => known.any((k) => sameSong(k, Song(title: t, artist: a))),
            timeLimit: Duration(seconds: known.isEmpty ? 150 : 45),
            progress: progress);
        groups['audio'] = songs;
        if (note != null) {
          notes.add(known.isNotEmpty
              ? 'Shazam was limiting requests, so audio only double-checked part of the '
                  "video. The song list from the video's text covers the rest."
              : note);
        }
      } catch (e) {
        notes.add('Audio recognition failed: $e');
      }
    }

    progress('Merging results', 1);
    return ScrapeResult(
      songs: merge({for (final e in groups.entries) if (e.value.isNotEmpty) e.key: e.value}),
      notes: notes,
      bySource: {for (final e in groups.entries) e.key: e.value.length},
      screenText: screen,
      yearHint: year,
    );
  }
}
