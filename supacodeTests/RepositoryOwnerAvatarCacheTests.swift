import AppKit
import Foundation
import Kingfisher
import Testing

@testable import supacode

@MainActor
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
