// Native audio cutting on a device/emulator, on a video whose soundtrack is a 440 Hz tone
// for 10 s and then 880 Hz (made by tool/make_test_videos.py). Bundling the videos: see
// app_test.dart.
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:playlist_scraper/platform/audio_clips.dart';

Future<String> bundled(String name) async {
  final data = await rootBundle.load('integration_test/videos/$name');
  final file = File('${(await getTemporaryDirectory()).path}/$name');
  await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
  return file.path;
}

/// (sample rate, channels, bits, samples) of a PCM WAV file.
(int, int, int, Int16List) readWav(String path) {
  final b = File(path).readAsBytesSync();
  final d = ByteData.sublistView(b);
  expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF');
  expect(String.fromCharCodes(b.sublist(8, 12)), 'WAVE');
  final channels = d.getUint16(22, Endian.little);
  final rate = d.getUint32(24, Endian.little);
  final bits = d.getUint16(34, Endian.little);
  final size = d.getUint32(40, Endian.little);
  final samples = Int16List(size ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = d.getInt16(44 + 2 * i, Endian.little);
  }
  return (rate, channels, bits, samples);
}

/// Pitch from zero crossings, in Hz.
double pitch(Int16List s, int rate) {
  var crossings = 0;
  for (var i = 1; i < s.length; i++) {
    if ((s[i - 1] < 0) != (s[i] < 0)) crossings++;
  }
  return crossings / 2 / (s.length / rate);
}

double rms(Int16List s) {
  var sum = 0.0;
  for (final v in s) {
    sum += v * v.toDouble();
  }
  return s.isEmpty ? 0 : (sum / s.length) / 32768 / 32768;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('audio clips come out 16 kHz mono, the right length, from the right time',
      (tester) async {
    await tester.runAsync(() async {
      final video = await bundled('tones.mp4');
      final duration = await AudioClips.duration(video);
      print('tones.mp4 soundtrack: ${duration}s');
      expect(duration, closeTo(20, 0.3));

      for (final (start, hz) in [(2.0, 440.0), (12.0, 880.0)]) {
        final (rate, channels, bits, s) = readWav((await AudioClips.clip(video, start, 3))!);
        final p = pitch(s, rate);
        print('clip at ${start}s: $rate Hz, $channels ch, $bits bit, '
            '${s.length / rate}s, pitch ${p.toStringAsFixed(1)} Hz, power ${rms(s)}');
        expect((rate, channels, bits), (16000, 1, 16));
        expect(s.length / rate, closeTo(3, 0.1));
        expect(p, closeTo(hz, hz * 0.03));
        expect(rms(s), greaterThan(0.001)); // not silence (the test tone is quiet: ~0.004)
      }

      // a clip running past the end is cut short, not padded
      final (rate, _, _, tail) = readWav((await AudioClips.clip(video, 17, 12))!);
      expect(tail.length / rate, closeTo(3, 0.15));
    });
  });

  testWidgets('a video without a soundtrack gives no clips', (tester) async {
    await tester.runAsync(() async {
      final video = await bundled('title_list.mp4');
      expect(await AudioClips.duration(video), 0);
      expect(await AudioClips.clip(video, 0, 12), isNull);
    });
  });
}
