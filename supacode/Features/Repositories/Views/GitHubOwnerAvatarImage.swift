import Foundation
import Kingfisher
import SwiftUI

extension GitHubOwnerAvatar {
  static var cacheOptions: KingfisherParsedOptionsInfo {
    applyingCachePolicy(to: KingfisherParsedOptionsInfo(nil))
  }

  /// Owner avatars change rarely but do change; Kingfisher's defaults keep a shown image forever.
  static func applyingCachePolicy(to options: KingfisherParsedOptionsInfo) -> KingfisherParsedOptionsInfo {
    var options = options
    options.diskCacheExpiration = .days(1)
    options.diskCacheAccessExtendingExpiration = .none
    options.memoryCacheAccessExtendingExpiration = .none
    return options
  }

  static func source(for url: URL) -> Source {
    .network(KF.ImageResource(downloadURL: url, cacheKey: "owner-avatar-v2:\(url.absoluteString)"))
  }

  static func image(_ url: URL?) -> KFImage {
    let image = KFImage(source: url.map(source(for:)))
    image.options = applyingCachePolicy(to: image.options)
    return image
  }
}
