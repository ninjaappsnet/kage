import Foundation
import Kingfisher
import SwiftUI

extension GitHubOwnerAvatar {
  /// Owner avatars change rarely but do change; Kingfisher's defaults keep a shown image forever.
  static var cacheOptions: KingfisherOptionsInfo {
    [
      .diskCacheExpiration(.days(1)),
      .diskCacheAccessExtendingExpiration(.none),
      .memoryCacheAccessExtendingExpiration(.none),
    ]
  }

  static func source(for url: URL) -> Source {
    .network(KF.ImageResource(downloadURL: url, cacheKey: "owner-avatar-v2:\(url.absoluteString)"))
  }

  static func image(_ url: URL?) -> KFImage {
    let image = KFImage(source: url.map(source(for:)))
    image.options = KingfisherParsedOptionsInfo(cacheOptions)
    return image
  }
}
