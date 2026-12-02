import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// A machine's sidebar colour as the user chose it: one of the predefined
/// colours, or none (drawn neutral). Stored as the colour's name or "none".
nonisolated enum SidebarMachineColor: Hashable, Sendable, Codable, RawRepresentable {
  case tint(RepositoryColor)
  case none

  init?(rawValue: String) {
    if rawValue == "none" {
      self = .none
      return
    }
    guard let color = RepositoryColor.parse(rawValue), RepositoryColor.predefined.contains(color) else { return nil }
    self = .tint(color)
  }

  var rawValue: String {
    switch self {
    case .tint(let color): color.rawValue
    case .none: "none"
    }
  }

  var color: RepositoryColor? {
    switch self {
    case .tint(let color): color
    case .none: nil
    }
  }
}

/// Where a machine's colour shows in the sidebar, each switched on its own.
nonisolated struct SidebarMachineVisuals: Equatable, Sendable {
  var headingColor = true
  var rowTint = true
  var guideColor = true
}

/// One machine's colour and the visuals it applies to.
nonisolated struct SidebarMachineStyle: Equatable, Sendable {
  var color: RepositoryColor?
  var visuals: SidebarMachineVisuals

  var headingTint: RepositoryColor? { visuals.headingColor ? color : nil }
  var guideTint: RepositoryColor? { visuals.guideColor ? color : nil }
}

/// The fill behind a row inside a project.
nonisolated enum SidebarRowFill: Equatable, Sendable {
  case clear
  case quinary
  case quaternary
  case tint(RepositoryColor, opacity: Double)
}

nonisolated enum SidebarMachineColors {
  /// The order default colours are handed out in; This Mac takes the first.
  static let order: [RepositoryColor] = [.blue, .purple, .green, .orange, .teal, .red, .yellow]
  static let evenRowTintOpacity = 0.10
  static let oddRowTintOpacity = 0.16

  /// This Mac's colour: its choice, or the first default colour when it has none.
  static func thisMacColor(_ choice: SidebarMachineColor?) -> RepositoryColor? {
    guard let choice else { return order[0] }
    return choice.color
  }

  /// The first colour in `order` that `used` doesn't hold, cycling once all are taken.
  static func freeColor(used: [RepositoryColor]) -> RepositoryColor {
    order.first { !used.contains($0) } ?? order[used.count % order.count]
  }

  /// Gives every host without a colour the first colour no other machine uses,
  /// top to bottom. Hosts with a colour (or none) keep it.
  static func assigningColors(to hosts: [RemoteKageHost], thisMac: SidebarMachineColor?) -> [RemoteKageHost] {
    var used = [thisMacColor(thisMac)].compactMap(\.self) + hosts.compactMap { $0.color?.color }
    return hosts.map { host in
      guard host.color == nil else { return host }
      let color = freeColor(used: used)
      used.append(color)
      var colored = host
      colored.color = .tint(color)
      return colored
    }
  }

  /// This Mac's style; nil without remote hosts, where the sidebar has no machines.
  static func thisMacStyle(
    hasRemoteHosts: Bool, choice: SidebarMachineColor?, visuals: SidebarMachineVisuals
  ) -> SidebarMachineStyle? {
    guard hasRemoteHosts else { return nil }
    return SidebarMachineStyle(color: thisMacColor(choice), visuals: visuals)
  }

  static func styles(
    hosts: [RemoteKageHost], thisMac: SidebarMachineColor?, visuals: SidebarMachineVisuals
  ) -> (thisMac: SidebarMachineStyle?, hosts: [RemoteKageHost.ID: SidebarMachineStyle]) {
    guard !hosts.isEmpty else { return (nil, [:]) }
    let hostStyles = assigningColors(to: hosts, thisMac: thisMac).map {
      ($0.id, SidebarMachineStyle(color: $0.color?.color, visuals: visuals))
    }
    return (
      thisMacStyle(hasRemoteHosts: true, choice: thisMac, visuals: visuals),
      Dictionary(hostStyles, uniquingKeysWith: { first, _ in first })
    )
  }

  /// A project row's fill: the machine's colour when row tint is on, else the
  /// two system fills, alternating from project to project.
  static func rowFill(band: Int?, style: SidebarMachineStyle?) -> SidebarRowFill {
    guard let band else { return .clear }
    let isEven = band.isMultiple(of: 2)
    if let style, style.visuals.rowTint, let color = style.color {
      return .tint(color, opacity: isEven ? evenRowTintOpacity : oddRowTintOpacity)
    }
    return isEven ? .quinary : .quaternary
  }
}

extension SidebarRowFill {
  var color: Color {
    switch self {
    case .clear: .clear
    case .quinary: Color(nsColor: .quinarySystemFill)
    case .quaternary: Color(nsColor: .quaternarySystemFill)
    case .tint(let color, let opacity): color.color.opacity(opacity)
    }
  }
}

extension EnvironmentValues {
  /// The colour style of the machine whose rows are being drawn; nil without remote hosts.
  @Entry var sidebarMachineStyle: SidebarMachineStyle?
}

/// Hands This Mac's colour style to the sidebar list.
struct SidebarThisMacStyle: ViewModifier {
  let hasRemoteHosts: Bool
  @Shared(.sidebarThisMacColor) private var thisMacColor
  @Shared(.sidebarMachineHeadingColor) private var headingColor
  @Shared(.sidebarMachineRowTint) private var rowTint
  @Shared(.sidebarMachineGuideColor) private var guideColor

  func body(content: Content) -> some View {
    content.environment(
      \.sidebarMachineStyle,
      SidebarMachineColors.thisMacStyle(
        hasRemoteHosts: hasRemoteHosts,
        choice: thisMacColor,
        visuals: SidebarMachineVisuals(headingColor: headingColor, rowTint: rowTint, guideColor: guideColor)
      )
    )
  }
}

nonisolated extension SharedReaderKey where Self == AppStorageKey<SidebarMachineColor?> {
  /// This Mac's chosen colour; nil until the user picks one.
  static var sidebarThisMacColor: Self { .appStorage("sidebarThisMacColor") }
}

nonisolated extension SharedReaderKey where Self == AppStorageKey<Bool>.Default {
  static var sidebarMachineHeadingColor: Self { Self[.appStorage("sidebarMachineHeadingColor"), default: true] }
  static var sidebarMachineRowTint: Self { Self[.appStorage("sidebarMachineRowTint"), default: true] }
  static var sidebarMachineGuideColor: Self { Self[.appStorage("sidebarMachineGuideColor"), default: true] }
}

/// A machine heading's glyph: white on the machine's colour, or plain grey.
struct SidebarMachineGlyph: View {
  let systemImage: String
  let tint: RepositoryColor?

  var body: some View {
    Group {
      if let tint {
        Image(systemName: systemImage)
          .imageScale(.small)
          .foregroundStyle(.white)
          .frame(width: 22, height: 22)
          .background(tint.color, in: .rect(cornerRadius: 5))
      } else {
        Image(systemName: systemImage)
          .foregroundStyle(.secondary)
          .frame(width: 22)
      }
    }
    .accessibilityHidden(true)
  }
}

/// Saves a colour for every host that has none (a file from before colours, or
/// hand-edited), once at launch, so reordering the file never moves a colour.
/// Skipped in the test host, which runs app launch against the real home folder.
enum RemoteKageHostColorBackfill {
  @MainActor
  static func run(_ store: StoreOf<AppFeature>) {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    store.send(.remoteKage(.settings(.assignMissingHostColors)))
  }
}
