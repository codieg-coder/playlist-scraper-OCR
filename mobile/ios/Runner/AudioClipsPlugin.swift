import AVFoundation
import Flutter

/// Cuts stretches of a video's soundtrack into 16 kHz mono 16-bit WAV files, the format
/// song recognition (ShazamKit) takes.
///
/// Channel "playlist_scraper/audio" (same as Android's AudioClips):
///   duration(path)             -> soundtrack length in seconds (0 = no audio)
///   clip(path, start, length)  -> path of a WAV of that stretch, or nil if no audio
final class AudioClipsPlugin: NSObject, FlutterPlugin {
  static let rate = 16000
  private let queue = DispatchQueue(label: "playlist_scraper.audio")

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "playlist_scraper/audio", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(AudioClipsPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let path = args["path"] as? String else {
      result(FlutterError(code: "audio", message: "No path given", details: nil))
      return
    }
    queue.async {
      do {
        let value: Any?
        switch call.method {
        case "duration":
          value = Self.duration(path)
        case "clip":
          let start = (args["start"] as? NSNumber)?.doubleValue ?? 0
          let length = (args["length"] as? NSNumber)?.doubleValue ?? 12
          value = try Self.clip(path, start: start, length: length)
        default:
          DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
          return
        }
        DispatchQueue.main.async { result(value) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "audio", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  static func duration(_ path: String) -> Double {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .audio).first else { return 0 }
    return CMTimeGetSeconds(track.timeRange.end)
  }

  static func clip(_ path: String, start: Double, length: Double) throws -> String? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: start, preferredTimescale: 44100),
      duration: CMTime(seconds: length, preferredTimescale: 44100))
    // The reader decodes, mixes down to mono and resamples for us.
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: rate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ])
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? Failure("Couldn't read the video's audio")
    }
    var pcm = Data()
    while let sample = output.copyNextSampleBuffer() {
      if let block = CMSampleBufferGetDataBuffer(sample) {
        let n = CMBlockBufferGetDataLength(block)
        var chunk = Data(count: n)
        chunk.withUnsafeMutableBytes { raw in
          _ = CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: n, destination: raw.baseAddress!)
        }
        pcm.append(chunk)
      }
    }
    if reader.status == .failed {
      throw reader.error ?? Failure("Couldn't read the video's audio")
    }

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clips")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(String(format: "clip%07d.wav", Int(start * 1000)))
    try (wavHeader(dataBytes: pcm.count) + pcm).write(to: url)
    return url.path
  }

  private static func wavHeader(dataBytes: Int) -> Data {
    var d = Data()
    func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
    u32(rate); u32(rate * 2); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
    return d
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
}
