import AVFoundation
import Foundation
import Testing

/// Videos made on the spot: noise, so that they are as large as their bit rate says.
struct TestVideo: Sendable {
  private struct NotMade: Error {}

  var codec = AVVideoCodecType.h264
  var type = AVFileType.mp4
  var seconds = 20
  var bitsPerSecond = 2_000_000
  /// The index comes first, as in a file made for the web; otherwise it is the file's last part.
  var indexComesFirst = false

  private static let framesPerSecond = 10
  private static let (width, height) = (320, 180)

  @concurrent
  func data() async throws -> Data {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let writer = try AVAssetWriter(outputURL: file, fileType: type)
    writer.shouldOptimizeForNetworkUse = indexComesFirst
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: codec, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: bitsPerSecond, AVVideoMaxKeyFrameIntervalKey: Self.framesPerSecond,
        ],
      ])
    let frames = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Self.width, kCVPixelBufferHeightKey as String: Self.height,
      ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? NotMade() }
    writer.startSession(atSourceTime: .zero)
    try await append(to: frames)
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? NotMade() }
    return try Data(contentsOf: file)
  }

  private func append(to frames: AVAssetWriterInputPixelBufferAdaptor) async throws {
    nonisolated(unsafe) let frames = frames
    nonisolated(unsafe) var next = 0
    let count = seconds * Self.framesPerSecond
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
      frames.assetWriterInput.requestMediaDataWhenReady(on: DispatchQueue(label: "TestVideo")) {
        while frames.assetWriterInput.isReadyForMoreMediaData, next <= count {
          guard next < count else {
            next += 1
            return done.resume()
          }
          let time = CMTime(value: CMTimeValue(next), timescale: CMTimeScale(Self.framesPerSecond))
          guard let frame = Self.noise(from: frames.pixelBufferPool), frames.append(frame, withPresentationTime: time)
          else {
            next = count + 1
            return done.resume(throwing: NotMade())
          }
          next += 1
        }
      }
    }
  }

  private static func noise(from pool: CVPixelBufferPool?) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
      return nil
    }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    if let pixels = CVPixelBufferGetBaseAddress(buffer) { arc4random_buf(pixels, CVPixelBufferGetDataSize(buffer)) }
    return buffer
  }
}
