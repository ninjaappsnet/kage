import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Gives the system's player the bytes of one video as it asks for them, and does what ``VideoFeed`` says. Nothing
/// is kept: a piece that arrived goes to the player and is forgotten.
actor VideoLoader {
  /// What is open on the Mac over one connection.
  struct Link: Sendable {
    var generation: Int
    var pieces: MacFiles.Pieces
  }

  static let pause = Duration.seconds(1)

  nonisolated let queue = DispatchSerialQueue(label: "net.ninjaapps.kage.mobile.video")
  nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

  nonisolated let path: String
  /// Yields once, when the video stops although nobody closed it.
  nonisolated let ends: AsyncStream<VideoEnd>
  private let end: AsyncStream<VideoEnd>.Continuation
  private let clock: any Clock<Duration>
  private var feed: VideoFeed
  private var generation = 0
  private var pieces: MacFiles.Pieces?
  private var requests: [VideoFeed.RangeID: AVAssetResourceLoadingRequest] = [:]
  private var requestsSeen = 0
  private var asking: Task<Void, Never>?

  init(_ path: String, size: Int64, version: String, clock: any Clock<Duration> = ContinuousClock()) {
    self.path = path
    self.clock = clock
    feed = VideoFeed(size: size, version: version)
    (ends, end) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(1))
  }

  var isOver: Bool { feed.isOver }

  func connected(_ link: Link) {
    if link.generation > generation { (generation, pieces) = (link.generation, link.pieces) }
    take(.connected(link.generation))
  }

  func disconnected(_ generation: Int) { take(.disconnected(generation)) }

  /// Nothing is asked of the Mac after this.
  nonisolated func close() {
    queue.async { self.assumeIsolated { $0.take(.closed) } }
  }

  fileprivate func wants(_ request: AVAssetResourceLoadingRequest) {
    if let information = request.contentInformationRequest {
      information.contentType = FileVideo.type(of: path).identifier
      information.contentLength = feed.size
      information.isByteRangeAccessSupported = true
    }
    guard let wanted = request.dataRequest else { return request.finishLoading() }
    requestsSeen += 1
    requests[requestsSeen] = request
    let end = wanted.requestsAllDataToEndOfResource ? feed.size : wanted.requestedOffset + Int64(wanted.requestedLength)
    take(.wanted(requestsSeen, wanted.requestedOffset..<max(wanted.requestedOffset, end)))
  }

  fileprivate func givesUp(_ request: AVAssetResourceLoadingRequest) {
    guard let id = requests.first(where: { $0.value === request })?.key else { return }
    requests[id] = nil
    take(.givenUp(id))
  }

  private func take(_ event: VideoFeed.Event) {
    for step in feed.take(event) { perform(step) }
    if feed.isOver { asking?.cancel() }
  }

  private func perform(_ step: VideoFeed.Step) {
    switch step {
    case .ask(let ask): send(ask)
    case .handOver(let id, let data): requests[id]?.dataRequest?.respond(with: data)
    case .finish(let id): requests.removeValue(forKey: id)?.finishLoading()
    case .refuse(let id): requests.removeValue(forKey: id)?.finishLoading(with: URLError(.cancelled))
    case .pause:
      asking = Task { [weak self, clock] in
        guard (try? await clock.sleep(for: Self.pause)) != nil else { return }
        await self?.take(.pauseOver)
      }
    case .end(let reason):
      end.yield(reason)
      end.finish()
    }
  }

  private func send(_ ask: VideoFeed.Ask) {
    asking?.cancel()
    guard let pieces else { return }
    asking = Task { [weak self, path, version = feed.version] in
      let start = ContinuousClock.now
      do {
        let piece = try await pieces(path, ask.bytes, version)
        await self?.take(.arrived(number: ask.number, piece, took: ContinuousClock.now - start))
      } catch {
        await self?.take(.failed(number: ask.number, error))
      }
    }
  }
}

/// What the system's player asks: the only way from it to a ``VideoLoader``.
final class VideoLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate {
  private let loader: VideoLoader

  init(_ loader: VideoLoader) { self.loader = loader }

  /// The address is Kage's own, so the system asks here and nowhere else.
  func asset() -> AVURLAsset {
    var address = URLComponents()
    (address.scheme, address.host, address.path) = (
      "kage-video", "mac", "/" + (loader.path as NSString).lastPathComponent
    )
    let asset = AVURLAsset(url: address.url ?? URL(filePath: "/"))
    asset.resourceLoader.setDelegate(self, queue: loader.queue)
    return asset
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
  ) -> Bool {
    loader.assumeIsolated { $0.wants(loadingRequest) }
    return true
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest
  ) {
    loader.assumeIsolated { $0.givesUp(loadingRequest) }
  }
}
