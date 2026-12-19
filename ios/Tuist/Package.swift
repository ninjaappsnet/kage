// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "KageMobile",
  dependencies: [
    .package(url: "https://github.com/apple/swift-nio-ssh.git", exact: "0.15.4"),
    .package(url: "https://github.com/apple/swift-nio.git", exact: "2.106.0"),
    .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.23.3"),
    .package(url: "https://github.com/gonzalezreal/NetworkImage", exact: "6.0.1"),
    .package(url: "https://github.com/swiftlang/swift-cmark", exact: "0.8.0"),
    .package(url: "https://github.com/apple/swift-collections", exact: "1.3.0"),
    .package(url: "https://github.com/pointfreeco/swift-case-paths", exact: "1.7.2"),
    .package(url: "https://github.com/pointfreeco/swift-clocks", exact: "1.0.6"),
    .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", exact: "1.3.2"),
    .package(url: "https://github.com/pointfreeco/swift-custom-dump", exact: "1.3.4"),
    .package(url: "https://github.com/pointfreeco/swift-dependencies", exact: "1.10.1"),
    .package(url: "https://github.com/pointfreeco/swift-identified-collections", exact: "1.1.1"),
    .package(url: "https://github.com/pointfreeco/swift-navigation", exact: "2.7.0"),
    .package(url: "https://github.com/pointfreeco/swift-perception", exact: "2.0.9"),
    .package(url: "https://github.com/pointfreeco/swift-sharing", exact: "2.8.1"),
    .package(url: "https://github.com/pointfreeco/xctest-dynamic-overlay", exact: "1.8.1"),
  ]
)
