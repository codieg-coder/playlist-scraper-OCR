import 'package:flutter/services.dart';

/// Native audio cutting (Android: AudioClips.kt, iOS: AudioClipsPlugin.swift).
class AudioClips {
  static const _channel = MethodChannel('playlist_scraper/audio');

  /// Length of the video's soundtrack in seconds; 0 if it has none.
  static Future<double> duration(String videoPath) async =>
      (await _channel.invokeMethod<double>('duration', {'path': videoPath})) ?? 0;

  /// A 16 kHz mono 16-bit WAV of [length] seconds from [start]; null if no audio.
  static Future<String?> clip(String videoPath, double start, double length) =>
      _channel.invokeMethod<String>(
          'clip', {'path': videoPath, 'start': start, 'length': length});
}
