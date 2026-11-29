import Foundation
import Testing

/// Pins how the vendored MarkdownUI is built.
///
/// A local `.package(path:)` in `Tuist/Package.swift` made Tuist's SwifterPM
/// resolver fail most fresh `tuist install` runs on the CI runners with "Could
/// not find Package.swift" (5 of 6 fresh clones on mini-2, 0 of 6 without the
/// local package, 2026-11-29), so MarkdownUI is a target in `Project.swift`
/// instead. Its `-Onone` must survive the move: at -O a Release build aborts on
/// the first rendered .md file (see `MarkdownRenderSmokeCheck`).
struct MarkdownUIBuildConfigurationTests {
  private static let repoRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // supacodeTests
    .deletingLastPathComponent()  // repo root

  private static func manifest(_ path: String) throws -> String {
    try String(contentsOf: repoRoot.appending(path: path), encoding: .utf8)
  }

  @Test func tuistPackageHasNoLocalPackages() throws {
    let package = try Self.manifest("Tuist/Package.swift")
    #expect(!package.contains(".package(path:"))
  }

  @Test func markdownUIIsAProjectTargetBuiltWithoutOptimization() throws {
    let project = try Self.manifest("Project.swift")
    let target = try #require(project.range(of: "name: \"MarkdownUI\",\n      destinations:"))
    let rest = project[target.upperBound...]
    let end = rest.range(of: "\n    ),\n")?.lowerBound ?? rest.endIndex
    let body = rest[..<end]
    #expect(body.contains("\"SWIFT_OPTIMIZATION_LEVEL\": \"-Onone\""))
    #expect(body.contains("ThirdParty/swift-markdown-ui/Sources/MarkdownUI"))
    #expect(!project.contains(".external(name: \"MarkdownUI\")"))
  }
}
