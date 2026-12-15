import Testing
import UIKit

@testable import KageMobileKit

/// Keys of a hardware keyboard, pressed the way iOS gets them, so UIKit decides where they go.
@MainActor
enum KeyPresses {
  typealias Key = UIKeyboardHIDUsage

  /// The layout of the hardware keyboard, as iOS names it: "US" or "German".
  static func use(layout: String) {
    UIApplication.shared.perform(NSSelectorFromString("setHardwareKeyboardLayoutName:"), with: layout)
  }

  private typealias Create =
    @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, Bool, UInt32) -> Unmanaged<CFTypeRef>
  private typealias Address = @convention(c) (CFTypeRef, UInt32, Bool, Bool, CFString?, CFTimeInterval, Float) -> Void

  static func press(_ key: Key, holding modifier: Key? = nil, in window: UIWindow) throws {
    try press(key, holding: modifier.map { [$0] } ?? [], in: window)
  }

  static func press(_ key: Key, holding modifiers: [Key], in window: UIWindow) throws {
    for modifier in modifiers { try send(modifier, isDown: true, to: window) }
    try send(key, isDown: true, to: window)
    try send(key, isDown: false, to: window)
    for modifier in modifiers.reversed() { try send(modifier, isDown: false, to: window) }
  }

  static func hold(_ key: Key, in window: UIWindow) throws { try send(key, isDown: true, to: window) }

  static func release(_ key: Key, in window: UIWindow) throws { try send(key, isDown: false, to: window) }

  private static func send(_ key: Key, isDown: Bool, to window: UIWindow) throws {
    let keyboardPage: UInt32 = 7
    let create = unsafeBitCast(
      try symbol("IOHIDEventCreateKeyboardEvent", in: "Frameworks/IOKit.framework/IOKit"), to: Create.self)
    let address = unsafeBitCast(
      try symbol(
        "BKSHIDEventSetDigitizerInfo", in: "PrivateFrameworks/BackBoardServices.framework/BackBoardServices"),
      to: Address.self)
    let context = try #require(window.value(forKey: "_contextId") as? NSNumber).uint32Value
    let event = create(nil, mach_absolute_time(), keyboardPage, UInt32(key.rawValue), isDown, 0).takeRetainedValue()
    address(event, context, false, false, nil, 0, 0)
    UIApplication.shared.perform(NSSelectorFromString("_enqueueHIDEvent:"), with: event)
  }

  private static func symbol(_ name: String, in library: String) throws -> UnsafeMutableRawPointer {
    try #require(dlsym(dlopen("/System/Library/" + library, RTLD_NOW), name))
  }
}

extension HardwareKey {
  /// A key that writes the same with its modifiers as without.
  init(usage: UIKeyboardHIDUsage, unmodified: String, modifiers: UIKeyModifierFlags) {
    self.init(usage: usage, unmodified: unmodified, characters: unmodified, modifiers: modifiers)
  }
}

extension KeyPresses.Key {
  static let letterV = keyboardV
  static let one = keyboard1
  static let two = keyboard2
  static let enter = keyboardReturnOrEnter
  static let escape = keyboardEscape
  static let delete = keyboardDeleteOrBackspace
  static let tab = keyboardTab
  static let space = keyboardSpacebar
  static let minus = keyboardHyphen
  static let down = keyboardDownArrow
  static let command = keyboardLeftGUI
  static let shift = keyboardLeftShift
  static let option = keyboardLeftAlt
  static let control = keyboardLeftControl
}
