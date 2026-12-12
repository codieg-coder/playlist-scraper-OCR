/// One song guess or result, as it moves through the pipeline.
class Song {
  Song({
    required this.title,
    this.artist = '',
    String? raw,
    this.time,
    List<String>? sources,
    this.verified,
    this.cover = '',
    this.year,
    this.album = '',
    this.shazamUrl = '',
  })  : raw = raw ?? '$title - $artist',
        sources = sources ?? <String>[];

  String title;
  String artist;

  /// The text the guess came from (an OCR line, a caption line...).
  String raw;

  /// Seconds into the video where it was first seen or heard.
  double? time;
  List<String> sources;

  /// true: confirmed in the music catalog. false: kept, but not confirmed. null: not checked.
  bool? verified;
  String cover;
  int? year;
  String album;
  String shazamUrl;

  Song copy() => Song(
        title: title,
        artist: artist,
        raw: raw,
        time: time,
        sources: List.of(sources),
        verified: verified,
        cover: cover,
        year: year,
        album: album,
        shazamUrl: shazamUrl,
      );

  String get query => artist.isEmpty ? title : '$title $artist';

  Uri get spotify => Uri.parse('https://open.spotify.com/search/${Uri.encodeComponent(query)}');
  Uri get youtubeMusic => Uri.https('music.youtube.com', '/search', {'q': query});
  Uri get appleMusic => Uri.https('music.apple.com', '/us/search', {'term': query});

  /// "Artist - Title": the format TuneMyMusic / Soundiiz import.
  String get listLine => artist.isEmpty ? title : '$artist - $title';

  @override
  String toString() => '$title — $artist';
}

/// One piece of on-screen text, read in several frames ("variants", most common first).
class TextCluster {
  TextCluster(this.variants, this.time, this.frames);
  final List<Song> variants;
  final double time;
  final int frames;
}
