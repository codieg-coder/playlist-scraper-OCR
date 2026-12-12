/// Check song guesses against a real music catalog (Apple's free iTunes Search API).
/// Port of songscraper/verify.py.
///
/// OCR and captions give rough text like "Vis Jackson" or "inthe end". Looking each one up
/// fixes the spelling ("Ms. Jackson"), fills in the artist ("Outkast"), and lets us drop
/// text that isn't a song at all.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'models.dart';
import 'similarity.dart';

class CatalogUnavailable implements Exception {
  CatalogUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

final _junk = RegExp(
    r'karaoke|tribute|cover|instrumental|made famous|in the style of|originally performed|'
    r'lullaby|piano version|8[- ]?bit|workout|remake|sped up|slowed|nightcore|parody',
    caseSensitive: false);
const _variantWords = ['remix', 'lo fi', 'live', 'acoustic', 'mashup', 'sped up', 'slowed',
    'rework', 'bootleg', 'vip', 'extended'];
// "Turning 27 years old in 2027" / "songs from 2000" -> release-year hint
final _yearOld = RegExp(r'(\d{1,2})\s*years?\s*old\s*in\s*((?:19|20)\d\d)', caseSensitive: false);
final _songsFrom = RegExp(r'\b(?:songs?|hits)\s+(?:from|of)\s+((?:19|20)\d\d)\b', caseSensitive: false);

int? yearHint(Iterable<String> texts) {
  for (final t in texts) {
    if (t.isEmpty) continue;
    final m = _yearOld.firstMatch(t);
    if (m != null) return int.parse(m.group(2)!) - int.parse(m.group(1)!);
    final s = _songsFrom.firstMatch(t);
    if (s != null) return int.parse(s.group(1)!);
  }
  return null;
}

String norm(String s) {
  s = s.toLowerCase().replaceAll('&', ' and ');
  s = s.replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' '); // (Radio Mix), [Remastered]
  s = s.replaceAll(RegExp(r'\s+-\s+.*(remaster|version|edit|mix|live).*$'), ' ');
  s = s.replaceAll(RegExp(r'\b(feat|ft)\b\.?.*'), ' ');
  s = s.replaceAll("'", '').replaceAll('’', '');
  s = s.replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Similarity that forgives OCR gluing words together ("inthe end").
double sim(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0.0;
  return math.max(ratio(a, b), ratio(a.replaceAll(' ', ''), b.replaceAll(' ', '')));
}

/// Drop edition tags: "One More Time (Short Radio Edit)" -> "One More Time".
String tidyTitle(String title) {
  title = title.replaceAll(
      RegExp(
          r'\s*[(\[][^)\]]*\b(edit|version|remaster(ed)?|mono|stereo|single|'
          r'album|explicit|clean|radio)\b[^)\]]*[)\]]',
          caseSensitive: false),
      '');
  title = title.replaceAll(
      RegExp(r'\s+-\s+.*\b(remaster(ed)?|version|edit)\b.*$', caseSensitive: false), '');
  return title.trim();
}

class Catalog {
  Catalog({http.Client? client, this.cacheFile}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Optional file to keep lookups between app launches.
  final File? cacheFile;
  Map<String, List<Map<String, dynamic>>>? _cache;
  Future<void> _queue = Future.value();
  DateTime _lastCall = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, List<Map<String, dynamic>>> _loadCache() {
    if (_cache != null) return _cache!;
    _cache = {};
    try {
      final f = cacheFile;
      if (f != null && f.existsSync()) {
        final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        data.forEach((k, v) => _cache![k] = (v as List).cast<Map<String, dynamic>>());
      }
    } catch (_) {/* a broken cache is just an empty cache */}
    return _cache!;
  }

  void _saveCache() {
    try {
      cacheFile?.parent.createSync(recursive: true);
      cacheFile?.writeAsStringSync(jsonEncode(_cache));
    } catch (_) {}
  }

  /// iTunes search with caching, spacing and back-off (Apple rate-limits bursts).
  /// Calls are queued so only one request is in flight at a time.
  Future<List<Map<String, dynamic>>> search(String term) {
    final result = _queue.then((_) => _searchNow(term));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<List<Map<String, dynamic>>> _searchNow(String term) async {
    final key = term.toLowerCase().trim();
    final cache = _loadCache();
    if (cache.containsKey(key)) return cache[key]!;
    final url = Uri.https('itunes.apple.com', '/search',
        {'term': term, 'entity': 'song', 'limit': '25', 'media': 'music'});
    var delay = const Duration(seconds: 2);
    for (var attempt = 0; attempt < 5; attempt++) {
      final wait = const Duration(milliseconds: 350) - DateTime.now().difference(_lastCall);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      _lastCall = DateTime.now();
      http.Response r;
      try {
        r = await _client
            .get(url, headers: {'User-Agent': 'songscraper/1.0'})
            .timeout(const Duration(seconds: 10));
      } on Exception catch (e) {
        throw CatalogUnavailable('iTunes search unreachable: $e');
      }
      if (r.statusCode == 200) {
        final results = ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['results'] as List? ?? [])
            .cast<Map<String, dynamic>>();
        cache[key] = results;
        _saveCache();
        return results;
      }
      if (const [403, 429, 503].contains(r.statusCode) && attempt < 4) {
        await Future<void>.delayed(delay);
        delay *= 2;
        continue;
      }
      throw CatalogUnavailable('iTunes search failed: HTTP ${r.statusCode}');
    }
    throw CatalogUnavailable('iTunes search kept refusing requests');
  }

  static double _score(Map<String, dynamic> r, String title, String artist) {
    final t = norm('${r['trackName'] ?? ''}'), a = norm('${r['artistName'] ?? ''}');
    final nt = norm(title), na = norm(artist);
    if (nt.isEmpty) return 0.0;
    if (na.isNotEmpty) {
      // partial names are fine ("Earth Wind Fire"), strangers are not
      bool artistOk(String x) => a.isNotEmpty && (a.contains(x) || x.contains(a) || sim(x, a) >= 0.6);
      final straight = 0.6 * sim(nt, t) + 0.4 * (a.contains(na) ? 1.0 : sim(na, a));
      final swapped = 0.6 * sim(na, t) + 0.4 * (a.contains(nt) ? 1.0 : sim(nt, a)); // "Artist - Song"
      // the artist alone must not carry it: "Redbone" is not their "Real Love"
      bool titleOk(String x) => t.contains(x) || sim(x, t) >= 0.65;
      return math.max(artistOk(na) && titleOk(nt) ? straight : 0.0,
          artistOk(nt) && titleOk(na) ? swapped : 0.0);
    }
    // No separator: the text may be "Song Artist" run together (OCR often loses the dash).
    return [sim(nt, t), sim(nt, '$t $a'), sim(nt, '$a $t')].reduce(math.max);
  }

  static int _ryear(Map<String, dynamic> r) =>
      int.tryParse('${r['releaseDate'] ?? ''}'.padRight(4).substring(0, 4)) ?? 9999;

  static bool _isJunk(Map<String, dynamic> r) =>
      _junk.hasMatch('${r['artistName'] ?? ''} ${r['trackName'] ?? ''} ${r['collectionName'] ?? ''}');

  /// Best catalog match for a (possibly misspelled) song, or null if nothing fits.
  Future<Song?> lookup(String title, {String artist = '', int? year}) async {
    title = title.trim();
    artist = artist.trim();
    if (norm(title).length < 2) return null;
    final need = artist.isNotEmpty ? 0.72 : 0.8;

    List<(double, int, Map<String, dynamic>)> candidates(List<Map<String, dynamic>> results) => [
          for (var i = 0; i < results.length; i++)
            if (_score(results[i], title, artist) case final s when s >= need) (s, i, results[i]),
        ];

    var scored = candidates(await search('$title $artist'.trim()));
    // Nothing usable (or only covers/karaoke, whose titles often name the original artist):
    // search by title alone, which also survives a misread artist name.
    if (artist.isNotEmpty && scored.every((x) => _isJunk(x.$3))) {
      final seen = {for (final x in scored) x.$3['trackId']};
      scored = [
        ...scored,
        ...candidates(await search(title)).where((x) => !seen.contains(x.$3['trackId'])),
      ];
    }
    if (scored.isEmpty) return null;
    final best = scored.map((x) => x.$1).reduce(math.max);
    var close = scored.where((x) => x.$1 >= best - 0.08).toList();
    final clean = close.where((x) => !_isJunk(x.$3)).toList();
    if (clean.isNotEmpty) close = clean;
    // prefer the original over remixes / live / acoustic versions unless asked for one
    final asked = norm('$title $artist');
    final plain = close.where((x) {
      final text = norm('${x.$3['trackName'] ?? ''} ${x.$3['collectionName'] ?? ''}');
      return !_variantWords.any((w) => text.contains(w) && !asked.contains(w));
    }).toList();
    if (plain.isNotEmpty) close = plain;
    if (year != null) {
      final near = close.where((x) => (_ryear(x.$3) - year).abs() <= 1).toList();
      if (near.isNotEmpty) close = near;
    }
    // The original artist usually shows up several times (album, single, deluxe...);
    // covers mostly show up once. Then prefer the earliest release.
    final counts = <String, int>{};
    for (final x in close) {
      final k = norm('${x.$3['artistName'] ?? ''}');
      counts[k] = (counts[k] ?? 0) + 1;
    }
    close.sort((x, y) {
      final cx = counts[norm('${x.$3['artistName'] ?? ''}')]!;
      final cy = counts[norm('${y.$3['artistName'] ?? ''}')]!;
      if (cx != cy) return cy.compareTo(cx);
      final yx = _ryear(x.$3), yy = _ryear(y.$3);
      if (yx != yy) return yx.compareTo(yy);
      return x.$2.compareTo(y.$2);
    });
    final r = close.first;
    final ry = _ryear(r.$3);
    return Song(
      title: tidyTitle('${r.$3['trackName'] ?? ''}'),
      artist: '${r.$3['artistName'] ?? ''}',
      cover: '${r.$3['artworkUrl100'] ?? ''}'.replaceAll('100x100', '300x300'),
      year: ry == 9999 ? null : ry,
      album: '${r.$3['collectionName'] ?? ''}',
      verified: true,
    );
  }
}
