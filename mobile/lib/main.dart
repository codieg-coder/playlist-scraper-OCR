import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'platform/shazam.dart';
import 'platform/text_reader.dart';
import 'scraper/audio.dart';
import 'scraper/catalog.dart';
import 'scraper/models.dart';
import 'scraper/pipeline.dart';

void main() => runApp(const PlaylistScraperApp());

const _accent = Color(0xFFFF3B6B);

class PlaylistScraperApp extends StatelessWidget {
  const PlaylistScraperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Playlist Scraper',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
            seedColor: _accent, brightness: Brightness.dark, primary: _accent),
        scaffoldBackgroundColor: const Color(0xFF0F0F12),
        cardTheme: const CardThemeData(color: Color(0xFF1A1A20), margin: EdgeInsets.zero),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _busy = false;
  String _status = '';
  double? _fraction;
  ScrapeResult? _result;
  String? _error;

  Future<void> _pickAndScan() async {
    final video = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (video == null) return;
    setState(() {
      _busy = true;
      _result = null;
      _error = null;
      _status = 'Starting';
      _fraction = null;
    });
    try {
      final support = await getApplicationSupportDirectory();
      final pipeline = Pipeline(
        readFrames: mlKitFrameReader(),
        catalog: Catalog(cacheFile: File('${support.path}/catalog.json')),
        // Song recognition from the audio: iPhone now, Android once ShazamKit is added.
        audio: ShazamClipMatcher.available ? ChunkedAudioRecognizer(ShazamClipMatcher()) : null,
      );
      final result = await pipeline.run(video.path, progress: (message, [fraction]) {
        if (mounted) {
          setState(() {
            _status = message;
            _fraction = fraction;
          });
        }
      });
      setState(() => _result = result);
    } catch (e) {
      setState(() => _error = 'Something went wrong reading that video: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _listText(List<Song> songs) => songs.map((s) => s.listLine).join('\n');

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 40),
          children: [
            Text('🎵 Playlist Scraper', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Find every song in a TikTok or Reels video.',
                style: TextStyle(color: Colors.white.withValues(alpha: .6))),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _busy ? null : _pickAndScan,
              icon: const Icon(Icons.video_library_outlined),
              label: Text(result == null ? 'Choose a saved video' : 'Scan another video'),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
            if (!_busy && result == null && _error == null) ...[
              const SizedBox(height: 16),
              const _Hint(),
            ],
            if (_busy) ...[
              const SizedBox(height: 20),
              LinearProgressIndicator(value: _fraction, color: _accent),
              const SizedBox(height: 8),
              Text('$_status…', style: TextStyle(color: Colors.white.withValues(alpha: .7))),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8A))),
            ],
            if (result != null) ..._results(result),
          ],
        ),
      ),
    );
  }

  List<Widget> _results(ScrapeResult r) {
    final songs = r.songs;
    return [
      const SizedBox(height: 20),
      Text(songs.isEmpty ? 'No songs found on screen.' : 'Found ${songs.length} song${songs.length == 1 ? '' : 's'}',
          style: Theme.of(context).textTheme.titleMedium),
      for (final note in r.notes)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(note, style: const TextStyle(color: Color(0xFFF2C46D), fontSize: 13)),
        ),
      if (songs.isNotEmpty) ...[
        const SizedBox(height: 10),
        Row(children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy list'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _listText(songs)));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Copied. Paste it into TuneMyMusic or Soundiiz to make a playlist.')));
              }
            },
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.share, size: 18),
            label: const Text('Share'),
            onPressed: () => SharePlus.instance.share(ShareParams(text: _listText(songs))),
          ),
        ]),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            for (var i = 0; i < songs.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: Color(0xFF2B2B33)),
              _SongTile(songs[i]),
            ],
          ]),
        ),
      ],
      const SizedBox(height: 16),
      _ReadText(r),
      const SizedBox(height: 12),
      Text(
          ShazamClipMatcher.available
              ? 'Songs come from the text on screen, checked against the music catalog, '
                  'and from listening to the audio with Shazam.'
              : 'This test version reads the text on screen. Listening to the audio '
                  '(Shazam) comes to Android next.',
          style: TextStyle(color: Colors.white.withValues(alpha: .45), fontSize: 12)),
    ];
  }
}

class _Hint extends StatelessWidget {
  const _Hint();

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 13, height: 1.4);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          'First save the video to your phone:\n'
          '• TikTok: tap Share, then Save video.\n'
          '• Instagram Reels: save the Reel, or screen-record it.\n\n'
          'Everything is read on your phone. Videos are never uploaded.',
          style: dim,
        ),
      ),
    );
  }
}

class _SongTile extends StatelessWidget {
  const _SongTile(this.song);
  final Song song;

  @override
  Widget build(BuildContext context) {
    final s = song;
    final dim = TextStyle(color: Colors.white.withValues(alpha: .6), fontSize: 13);
    Widget link(String label, Uri uri) => TextButton(
          onPressed: () => launchUrl(uri, mode: LaunchMode.externalApplication),
          style: TextButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              foregroundColor: Colors.white70,
              textStyle: const TextStyle(fontSize: 12)),
          child: Text(label),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 48,
            height: 48,
            child: s.cover.isEmpty
                ? const ColoredBox(color: Color(0xFF2B2B33))
                : Image.network(s.cover, fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF2B2B33))),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text([
              s.artist.isEmpty ? 'Unknown artist' : s.artist,
              if (s.time != null) '${s.time!.round()}s',
            ].join(' · '), style: dim),
            const SizedBox(height: 4),
            Wrap(spacing: 4, runSpacing: 4, children: [
              for (final src in s.sources) _Chip(src),
              if (s.verified == false) const _Chip('unverified', warn: true),
            ]),
            Wrap(children: [
              link('Spotify', s.spotify),
              link('YT Music', s.youtubeMusic),
              link('Apple Music', s.appleMusic),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.warn = false});
  final String label;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final color = warn ? const Color(0xFFF2C46D) : Colors.white54;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
          border: Border.all(color: warn ? const Color(0xFF6B5A2E) : const Color(0xFF2B2B33)),
          borderRadius: BorderRadius.circular(99)),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

/// What the app read on screen: handy for checking accuracy on real videos.
class _ReadText extends StatelessWidget {
  const _ReadText(this.result);
  final ScrapeResult result;

  @override
  Widget build(BuildContext context) {
    final clusters = result.screenText.clusters;
    return Card(
      child: ExpansionTile(
        title: Text('What the app read on screen (${clusters.length})',
            style: const TextStyle(fontSize: 14)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (clusters.isEmpty) const Text('No song-like text was found on screen.'),
          for (final c in clusters)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '${c.time.round()}s · seen in ${c.frames} frames\n'
                '${c.variants.map((v) => '“${v.raw}”').join('  ')}',
                style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 12),
              ),
            ),
          if (result.yearHint != null)
            Text('Year the songs seem to come from: ${result.yearHint}',
                style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 12)),
        ],
      ),
    );
  }
}
