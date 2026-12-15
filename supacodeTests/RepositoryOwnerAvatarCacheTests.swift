import AppKit
import ComposableArchitecture
import Foundation
import Kingfisher
import SupacodeSettingsFeature
import SwiftUI
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct GitHubOwnerAvatarCacheTests {
  private let url = URL(string: "https://github.com/ninjaappsnet.png?size=64")!

  private func temporaryCache() throws -> ImageCache {
    let directory = FileManager.default.temporaryDirectory.appending(path: "owner-avatar-\(UUID().uuidString)")
    return try ImageCache(name: "owner-avatar-tests", cacheDirectoryURL: directory)
  }

  private func pixel() throws -> (NSImage, Data) {
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(rep.representation(using: .png, properties: [:]))
    return (try #require(NSImage(data: data)), data)
  }

  private func expiry(of key: String, in cache: ImageCache) throws -> Date {
    let path = cache.diskStorage.cacheFileURL(forKey: key).path(percentEncoded: false)
    return try #require(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)
  }

  @Test func aDownloadedAvatarExpiresOneDayLater() async throws {
    let cache = try temporaryCache()
    let (image, data) = try pixel()
    let key = GitHubOwnerAvatar.source(for: url).cacheKey

    try await cache.store(
      image, original: data, forKey: key, options: GitHubOwnerAvatar.cacheOptions)

    let oneDay = Date().addingTimeInterval(24 * 60 * 60)
    #expect(abs(try expiry(of: key, in: cache).timeIntervalSince(oneDay)) < 120)
  }

  @Test func showingAnAvatarDoesNotPushItsExpiryOut() {
    let options = GitHubOwnerAvatar.cacheOptions

    guard case .none = options.diskCacheAccessExtendingExpiration else {
      Issue.record("disk reads extend the avatar's expiry: \(options.diskCacheAccessExtendingExpiration)")
      return
    }
    guard case .none = options.memoryCacheAccessExtendingExpiration else {
      Issue.record("memory reads extend the avatar's expiry: \(options.memoryCacheAccessExtendingExpiration)")
      return
    }
  }

  @Test func anAvatarCachedByAnEarlierBuildIsNotShown() async throws {
    let cache = try temporaryCache()
    let (image, data) = try pixel()
    try await cache.store(image, original: data, forKey: url.absoluteString, options: KingfisherParsedOptionsInfo([]))

    let key = GitHubOwnerAvatar.source(for: url).cacheKey

    #expect(key != url.absoluteString)
    #expect(!cache.isCached(forKey: key))
  }

  @Test func theImageCarriesTheAvatarCachePolicy() {
    let image = GitHubOwnerAvatar.image(url)
    let options = image.options

    guard case .days(1)? = options.diskCacheExpiration else {
      Issue.record("the avatar image keeps its disk copy for \(String(describing: options.diskCacheExpiration))")
      return
    }
    guard case .none = options.diskCacheAccessExtendingExpiration else {
      Issue.record("the avatar image extends its expiry on every display")
      return
    }
  }

  @Test func theImageStillShowsADiskCachedAvatarWithoutAPlaceholderFlash() {
    #expect(GitHubOwnerAvatar.image(url).options.loadDiskFileSynchronously)
  }

  @Test func theImageLoadsUnderTheVersionedKey() throws {
    let source = try #require(Self.firstSource(in: GitHubOwnerAvatar.image(url)))

    #expect(source.cacheKey == GitHubOwnerAvatar.source(for: url).cacheKey)
  }

  @Test(.timeLimit(.minutes(1)))
  func theToolbarAvatarLoadsWithoutExtendingItsExpiry() async throws {
    let rootURL = FileManager.default.temporaryDirectory.appending(path: "owner-avatar-root-\(UUID().uuidString)")
    let load = try await firstLoad(rootURL: rootURL) {
      WorktreeToolbarTitleView(
        content: .git(
          .init(
            displayTitle: "main",
            branchName: "main",
            repositoryName: "repo",
            repositoryColor: nil,
            worktreeSubtitle: nil,
            worktreeTint: nil,
            accent: .main,
            rootURL: rootURL,
            hostInfo: nil
          )
        )
      )
    }

    Self.expectNoExpiryExtension(load)
  }

  @Test(.timeLimit(.minutes(1)))
  func theSettingsSidebarAvatarLoadsWithoutExtendingItsExpiry() async throws {
    let path = FileManager.default.temporaryDirectory.appending(path: "owner-avatar-root-\(UUID().uuidString)")
      .path(percentEncoded: false)
    let repository = SettingsRepositorySummary(id: path, name: "repo")
    var state = AppFeature.State()
    state.settings.repositorySummaries = [repository]
    let store: StoreOf<AppFeature> = Store(initialState: state) { EmptyReducer() }

    let load = try await firstLoad(rootURL: repository.rootURL) { SettingsView(store: store) }

    Self.expectNoExpiryExtension(load)
  }

  private func firstLoad(rootURL: URL, view: () -> some View) async throws -> AvatarLoad {
    var gitClient = GitClientDependency.testValue
    let owner = "owner-avatar-\(UUID().uuidString)"
    gitClient.remoteInfo = { _ in GithubRemoteInfo(host: "github.com", owner: owner, repo: "repo") }
    let avatarURL = try #require(await GitHubOwnerAvatar.url(for: rootURL, gitClient: gitClient))

    let directory = FileManager.default.temporaryDirectory.appending(path: "owner-avatar-\(UUID().uuidString)")
    let key = GitHubOwnerAvatar.source(for: avatarURL).cacheKey
    let cache = try AvatarLoadRecorder(name: "owner-avatar-view-tests", cacheDirectoryURL: directory)
    let (image, data) = try pixel()
    try await cache.store(
      image, original: data, forKey: key,
      options: GitHubOwnerAvatar.cacheOptions)

    let defaultOptions = KingfisherManager.shared.defaultOptions
    KingfisherManager.shared.defaultOptions = defaultOptions + [.targetCache(cache), .onlyFromCache]
    defer { KingfisherManager.shared.defaultOptions = defaultOptions }

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 1400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    withDependencies {
      $0[GitClientDependency.self] = gitClient
    } operation: {
      window.contentView = NSHostingView(rootView: view())
      window.contentView?.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }

    return try #require(await cache.firstLoad(forKey: key))
  }

  private static func expectNoExpiryExtension(_ load: AvatarLoad) {
    if case .none = load.diskCacheAccessExtendingExpiration {
    } else {
      Issue.record(
        "the view's load extends the disk expiry on every display: \(load.diskCacheAccessExtendingExpiration)")
    }
    if case .none = load.memoryCacheAccessExtendingExpiration {
    } else {
      Issue.record(
        "the view's load extends the memory expiry on every display: \(load.memoryCacheAccessExtendingExpiration)")
    }
  }

  private static func firstSource(in value: Any, depth: Int = 0) -> Source? {
    if let source = value as? Source { return source }
    guard depth < 6 else { return nil }
    for child in Mirror(reflecting: value).children {
      if let source = firstSource(in: child.value, depth: depth + 1) { return source }
    }
    return nil
  }

  @Test(arguments: [
    "supacode/Features/Repositories/Views/WorktreeDetailTitleView.swift",
    "supacode/Features/Settings/Views/SettingsView.swift",
  ])
  func everyOwnerAvatarViewUsesTheSharedImage(path: String) throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let source = try String(contentsOf: root.appending(path: path), encoding: .utf8)

    #expect(source.contains("GitHubOwnerAvatar.image("))
    #expect(!source.contains("KFImage(avatarURL)"))
    #expect(!source.contains("CacheExpiration"))
  }
}

private nonisolated struct AvatarLoad: Sendable {
  let diskCacheAccessExtendingExpiration: ExpirationExtending
  let memoryCacheAccessExtendingExpiration: ExpirationExtending
}

private nonisolated final class AvatarLoadRecorder: ImageCache, @unchecked Sendable {
  private let loads = AsyncStream.makeStream(of: (key: String, load: AvatarLoad).self)

  override func retrieveImage(
    forKey key: String,
    options: KingfisherParsedOptionsInfo,
    callbackQueue: CallbackQueue = .mainCurrentOrAsync,
    completionHandler: (@Sendable (Result<ImageCacheResult, KingfisherError>) -> Void)?
  ) {
    loads.continuation.yield(
      (
        key,
        AvatarLoad(
          diskCacheAccessExtendingExpiration: options.diskCacheAccessExtendingExpiration,
          memoryCacheAccessExtendingExpiration: options.memoryCacheAccessExtendingExpiration,
        )
      ))
    super.retrieveImage(
      forKey: key, options: options, callbackQueue: callbackQueue, completionHandler: completionHandler)
  }

  func firstLoad(forKey key: String) async -> AvatarLoad? {
    await loads.stream.first { $0.key == key }?.load
  }
}
