import AVFoundation
import Flutter
import UIKit

/// Grabs still frames from a video for the on-screen text reader.
///
/// Channel "playlist_scraper/video" (same as Android's MainActivity):
///   open(path)                -> duration in seconds
///   frame(seconds, maxWidth)  -> path of a JPEG of the frame at that time
///   close()
final class VideoFramesPlugin: NSObject, FlutterPlugin {
  private let queue = DispatchQueue(label: "playlist_scraper.video")
  private var generator: AVAssetImageGenerator?
  private var frameDir: URL?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "playlist_scraper/video", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(VideoFramesPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    queue.async {
      do {
        let value: Any?
        switch call.method {
        case "open":
          guard let path = args["path"] as? String else { throw Failure("No path given") }
          value = try self.open(path)
        case "frame":
          let seconds = (args["seconds"] as? NSNumber)?.doubleValue ?? 0
          let maxWidth = (args["maxWidth"] as? NSNumber)?.intValue ?? 1080
          value = try self.frame(at: seconds, maxWidth: maxWidth)
        case "close":
          self.generator = nil
          value = nil
        default:
          DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
          return
        }
        DispatchQueue.main.async { result(value) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "video", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func open(_ path: String) throws -> Double {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true  // portrait videos come out upright
    // Exact frames, not the nearest keyframe: list overlays change between keyframes.
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    generator = gen
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("frames")
    try? FileManager.default.removeItem(at: dir)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    frameDir = dir
    return CMTimeGetSeconds(asset.duration)
  }

  private func frame(at seconds: Double, maxWidth: Int) throws -> String? {
    guard let gen = generator, let dir = frameDir else { throw Failure("No video open") }
    gen.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4)
    let time = CMTime(seconds: seconds, preferredTimescale: 600)
    let cg = try gen.copyCGImage(at: time, actualTime: nil)
    guard let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.92) else { return nil }
    let url = dir.appendingPathComponent(String(format: "f%07d.jpg", Int(seconds * 1000)))
    try jpeg.write(to: url)
    return url.path
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
}
