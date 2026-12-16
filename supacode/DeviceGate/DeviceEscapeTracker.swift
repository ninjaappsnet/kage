import Foundation

nonisolated struct DeviceEscapeTracker: Hashable, Sendable {
  nonisolated enum Certainty: Int, Comparable, Sendable {
    case unknown
    case likely
    case probable
    case certain

    static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
  }

  private nonisolated enum State: Hashable, Sendable {
    case unknown
    case ground
    case character(missing: Int)
    case escape
    case escapeIntermediate
    case control
    case systemCommand
    case deviceHeader
    case deviceData
    case application
  }

  static let longestReplay = 4096
  private static let alternateScreenModes = ["47", "1047", "1049"]
  private static let resetAndRestore: [UInt8] = [0x6C, 0x72]

  private(set) var certainty = Certainty.unknown
  private(set) var leftAlternateScreen = false
  private(set) var unfinished = Data()
  private var state = State.unknown

  mutating func consume(_ data: Data) {
    leftAlternateScreen = false
    for byte in data { consume(byte) }
  }

  private mutating func consume(_ byte: UInt8) {
    switch byte {
    case 0x18, 0x1A:
      certainty = .certain
      finish()
    case 0x1B:
      certainty = .certain
      begin(.escape, byte)
    case 0x07 where certainty < .probable:
      certainty = .probable
      finish()
    default:
      advance(byte)
    }
  }

  private mutating func advance(_ byte: UInt8) {
    switch state {
    case .unknown: advanceUnknown(byte)
    case .ground: startCharacter(byte)
    case .character(let missing): continueCharacter(byte, missing)
    case .escape: advanceEscape(byte)
    case .escapeIntermediate: advanceEscapeIntermediate(byte)
    case .control: advanceControl(byte)
    case .systemCommand: if byte == 0x07 { finish() } else { hold(byte) }
    case .deviceHeader: advanceDeviceHeader(byte)
    case .deviceData: hold(byte)
    case .application: if byte < 0x80 { hold(byte) } else { advanceHighByte(byte) }
    }
  }

  private mutating func advanceUnknown(_ byte: UInt8) {
    switch byte {
    case 0x40...0x7E, 0xC0...:
      certainty = certainty == .unknown ? .likely : .probable
      startCharacter(byte)
    case 0x30...0x3F, 0x80...0xBF: certainty = .likely
    default: break
    }
  }

  private mutating func startCharacter(_ byte: UInt8) {
    switch byte {
    case 0xC2...0xDF: begin(.character(missing: 1), byte)
    case 0xE0...0xEF: begin(.character(missing: 2), byte)
    case 0xF0...0xF4: begin(.character(missing: 3), byte)
    default: finish()
    }
  }

  private mutating func continueCharacter(_ byte: UInt8, _ missing: Int) {
    guard continues(byte) else { return startCharacter(byte) }
    if missing == 1 { return finish() }
    hold(byte)
    state = .character(missing: missing - 1)
  }

  private func continues(_ byte: UInt8) -> Bool {
    guard unfinished.count == 1, let lead = unfinished.first else { return (0x80...0xBF).contains(byte) }
    switch lead {
    case 0xE0: return (0xA0...0xBF).contains(byte)
    case 0xED: return (0x80...0x9F).contains(byte)
    case 0xF0: return (0x90...0xBF).contains(byte)
    case 0xF4: return (0x80...0x8F).contains(byte)
    default: return (0x80...0xBF).contains(byte)
    }
  }

  private mutating func advanceEscape(_ byte: UInt8) {
    switch byte {
    case 0x5B: move(.control, byte)
    case 0x5D: move(.systemCommand, byte)
    case 0x50: move(.deviceHeader, byte)
    case 0x58, 0x5E, 0x5F: move(.application, byte)
    case 0x20...0x2F: move(.escapeIntermediate, byte)
    case 0x30...0x7E: finish()
    case 0x80...: advanceHighByte(byte)
    default: break
    }
  }

  private mutating func advanceEscapeIntermediate(_ byte: UInt8) {
    switch byte {
    case 0x20...0x2F: hold(byte)
    case 0x30...0x7E: finish()
    case 0x80...: advanceHighByte(byte)
    default: break
    }
  }

  private mutating func advanceControl(_ byte: UInt8) {
    switch byte {
    case 0x20...0x3F: hold(byte)
    case 0x40...0x7E:
      leftAlternateScreen = leftAlternateScreen || (Self.resetAndRestore.contains(byte) && namesAlternateScreen)
      finish()
    case 0x80...: advanceHighByte(byte)
    default: break
    }
  }

  private var namesAlternateScreen: Bool {
    let modes = unfinished.drop { $0 != 0x3F }.dropFirst().split(separator: 0x3B)
    return modes.contains { Self.alternateScreenModes.contains(String(bytes: $0, encoding: .utf8) ?? "") }
  }

  private mutating func advanceDeviceHeader(_ byte: UInt8) {
    switch byte {
    case 0x3A: move(.deviceData, byte)
    case 0x3C...0x3F: move(isHeaderEmpty ? .deviceHeader : .deviceData, byte)
    case 0x30...0x3F: move(hasIntermediate ? .deviceData : .deviceHeader, byte)
    case 0x20...0x2F: hold(byte)
    case 0x40...0x7E: move(.deviceData, byte)
    case 0x80...: advanceHighByte(byte)
    default: break
    }
  }

  private var isHeaderEmpty: Bool { unfinished.last == 0x50 || unfinished.last == 0x90 }

  private var hasIntermediate: Bool { unfinished.last.map { (0x20...0x2F).contains($0) } ?? false }

  private mutating func advanceHighByte(_ byte: UInt8) {
    switch byte {
    case 0x90: move(.deviceHeader, byte)
    case 0x98, 0x9E, 0x9F: move(.application, byte)
    case 0x9B: move(.control, byte)
    case 0x9D: move(.systemCommand, byte)
    case 0x80...0x9F: finish()
    default: break
    }
  }

  private mutating func begin(_ next: State, _ byte: UInt8) {
    unfinished = Data([byte])
    state = next
  }

  private mutating func move(_ next: State, _ byte: UInt8) {
    hold(byte)
    state = next
  }

  private mutating func hold(_ byte: UInt8) {
    guard unfinished.count < Self.longestReplay else { return }
    unfinished.append(byte)
  }

  private mutating func finish() {
    unfinished = Data()
    state = .ground
  }
}
