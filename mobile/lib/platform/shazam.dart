import 'dart:io';

import 'package:flutter/services.dart';

import '../scraper/audio.dart';
import 'audio_clips.dart';

/// Recognizes clips of a video's soundtrack with Apple's ShazamKit.
///
/// iPhone: built into iOS (ios/Runner/ShazamPlugin.swift); needs ShazamKit enabled for
/// the app's ID at developer.apple.com. Android: needs Apple's ShazamKit library and a
/// developer token, not added yet.
class ShazamClipMatcher implements ClipMatcher {
  static const _channel = MethodChannel('playlist_scraper/shazam');

  /// Whether song recognition works on this platform yet.
  static bool get available => Platform.isIOS;

  String? _video;

  @override
  Future<double> open(String videoPath) async {
    _video = videoPath;
    return AudioClips.duration(videoPath);
  }

  @override
  Future<AudioMatch?> match(double start, double length) async {
    final wav = await AudioClips.clip(_video!, start, length);
    if (wav == null) return null;
    try {
      final m = await _channel.invokeMapMethod<String, String>('match', {'path': wav});
      if (m == null) return null;
      return AudioMatch(
        id: m['id'],
        title: m['title'] ?? '',
        artist: m['artist'] ?? '',
        shazamUrl: m['shazamUrl'],
        cover: m['cover'],
      );
    } finally {
      try {
        File(wav).deleteSync();
      } catch (_) {}
    }
  }

  @override
  Future<void> close() async => _video = null;
}
