/// Reads the text in a video's frames on the phone: native frame grabbing
/// (MainActivity.kt / VideoFramesPlugin.swift) + Google ML Kit text recognition.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../scraper/pipeline.dart';
import '../scraper/screen_text.dart';

class VideoFrames {
  static const _channel = MethodChannel('playlist_scraper/video');

  /// Opens the video; returns its length in seconds.
  Future<double> open(String path) async =>
      (await _channel.invokeMethod<num>('open', {'path': path}))?.toDouble() ?? 0;

  /// JPEG of the frame at [seconds], or null if there is none.
  Future<String?> frame(double seconds, {int maxWidth = 1080}) =>
      _channel.invokeMethod<String>('frame', {'seconds': seconds, 'maxWidth': maxWidth});

  Future<void> close() => _channel.invokeMethod<void>('close');
}

/// Samples [fps] frames per second (up to [maxFrames]) and reads each with ML Kit.
FrameReader mlKitFrameReader({int maxFrames = 180}) => (videoPath, fps, progress) async {
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final video = VideoFrames();
      final out = <List<String>>[];
      try {
        final duration = await video.open(videoPath);
        final count = math.min(maxFrames, math.max(1, (duration * fps).ceil()));
        for (var i = 0; i < count; i++) {
          final path = await video.frame(i / fps);
          if (path == null) {
            out.add(const []);
            continue;
          }
          final text = await recognizer.processImage(InputImage.fromFilePath(path));
          out.add(cleanFrameLines([
            for (final block in text.blocks)
              for (final line in block.lines)
                OcrLine(
                  [for (final e in line.elements) OcrWord(e.text, confidence: e.confidence)],
                  top: line.boundingBox.top,
                ),
          ]));
          File(path).delete().ignore();
          progress('Reading on-screen text (${i + 1}/$count)', (i + 1) / count);
        }
      } finally {
        await recognizer.close();
        await video.close();
      }
      return out;
    };
