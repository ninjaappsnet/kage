import Testing
import UIKit

@testable import KageMobileKit

/// Whether iOS counts a hardware keyboard as attached. It outlives the app, so whoever changes it puts it back.
@MainActor
enum HardwareKeyboard {
  private typealias Attach = @convention(c) (Bool, Int32) -> Void
  private typealias IsAttached = @convention(c) () -> Bool

  static func isAttached() throws -> Bool {
    unsafeBitCast(try symbol("GSEventIsHardwareKeyboardAttached"), to: IsAttached.self)()
  }

  static func with(_ isAttached: Bool, _ body: () async throws -> Void) async throws {
    let before = try Self.isAttached()
    try await attach(isAttached)
    do {
      try await body()
    } catch {
      try await attach(before)
      throw error
    }
    try await attach(before)
  }

  static func attach(_ isAttached: Bool) async throws {
    unsafeBitCast(try symbol("GSEventSetHardwareKeyboardAttached"), to: Attach.self)(isAttached, 0)
    let deadline = ContinuousClock.now + .seconds(5)
    while try Self.isAttached() != isAttached, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(try Self.isAttached() == isAttached)
  }

  private static func symbol(_ name: String) throws -> UnsafeMutableRawPointer {
    let library = "/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices"
    return try #require(dlsym(dlopen(library, RTLD_NOW), name), "\(name) isn't there")
  }
}
