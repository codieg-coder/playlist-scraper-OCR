import AVFoundation
import Flutter
import ShazamKit

/// Recognizes the song in a WAV clip (from AudioClipsPlugin) with Apple's ShazamKit.
/// Needs ShazamKit ticked under App Services for the app's ID at developer.apple.com.
///
/// Channel "playlist_scraper/shazam":
///   match(path) -> {id, title, artist, shazamUrl, cover} or nil when no song was found
final class ShazamPlugin: NSObject, FlutterPlugin {
  private let queue = DispatchQueue(label: "playlist_scraper.shazam")

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "playlist_scraper/shazam", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(ShazamPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "match" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let path = (call.arguments as? [String: Any])?["path"] as? String else {
      result(FlutterError(code: "shazam", message: "No path given", details: nil))
      return
    }
    queue.async {
      do {
        let signature = try Self.signature(of: path)
        Match(signature) { outcome in
          DispatchQueue.main.async {
            switch outcome {
            case .success(let item): result(item)
            case .failure(let error):
              result(FlutterError(
                code: "shazam", message: error.localizedDescription, details: nil))
            }
          }
        }.start()
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "shazam", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private static func signature(of path: String) throws -> SHSignature {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let buffer = AVAudioPCMBuffer(
      pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { throw Failure("Couldn't read the audio clip") }
    try file.read(into: buffer)
    let generator = SHSignatureGenerator()
    try generator.append(buffer, at: nil)
    return generator.signature()
  }

  /// One match request. Keeps itself alive until the session answers.
  private final class Match: NSObject, SHSessionDelegate {
    private let session = SHSession()
    private let signature: SHSignature
    private var done: ((Result<[String: Any]?, Error>) -> Void)?
    private var keepAlive: Match?

    init(_ signature: SHSignature, done: @escaping (Result<[String: Any]?, Error>) -> Void) {
      self.signature = signature
      self.done = done
      super.init()
      session.delegate = self
    }

    func start() {
      keepAlive = self
      session.match(signature)
    }

    func session(_ session: SHSession, didFind match: SHMatch) {
      let item = match.mediaItems.first
      finish(.success(item.map { item in
        [
          "id": item.shazamID ?? "\(item.title ?? "")|\(item.artist ?? "")",
          "title": item.title ?? "",
          "artist": item.artist ?? "",
          "shazamUrl": item.webURL?.absoluteString ?? "",
          "cover": item.artworkURL?.absoluteString ?? "",
        ]
      }))
    }

    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
      // no error: the clip simply isn't a song Shazam knows
      finish(error.map { .failure($0) } ?? .success(nil))
    }

    private func finish(_ outcome: Result<[String: Any]?, Error>) {
      done?(outcome)
      done = nil
      keepAlive = nil
    }
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
}
