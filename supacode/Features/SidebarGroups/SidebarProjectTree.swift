import AppKit
import SupacodeSettingsShared
import SwiftUI

enum SidebarTreeLayout {
  /// Room reserved in front of a project's rows for the tree guide.
  static let gutter: CGFloat = 14
  /// Where the row background's level-0 guide sits, measured from its leading edge.
  static let originX: CGFloat = 4
  static let elbowLength: CGFloat = 6
}

extension EnvironmentValues {
  /// Extra leading inset for a row drawn under a project header (its tree guide's room).
  @Entry var sidebarTreeGutter: CGFloat = 0
  /// The project block a row belongs to, counted per machine; nil outside one.
  @Entry var sidebarProjectBand: Int?
  /// Each numbered remote row's worktree shortcut.
  @Entry var remoteKageShortcutHints: [RemoteKageSelection: String] = [:]
  /// Shortcut hints to draw bright: their modifier keys are held.
  @Entry var emphasizedSidebarShortcutHints: Set<String> = []
}

extension SidebarStructure.Section {
  /// A repository or folder, the blocks the sidebar shades in turn.
  var isProject: Bool {
    switch self {
    case .repository, .folder, .failedRepository, .environmentBlockedRepository: true
    case .highlight, .placeholder: false
    }
  }
}

enum SidebarProjectBands {
  /// Each project section's place among the machine's projects, top to bottom.
  static func bands<ID: Hashable>(_ projectIDs: [ID]) -> [ID: Int] {
    Dictionary(uniqueKeysWithValues: projectIDs.enumerated().map { ($1, $0) })
  }
}

extension SidebarBranchNesting.Row {
  var depth: Int {
    switch self {
    case .leaf(_, let depth, _), .groupHeader(_, _, let depth, _, _): depth
    }
  }
}

extension RemoteKageBranchNesting.Row {
  var depth: Int {
    switch self {
    case .worktree(_, let depth, _): depth
    case .group(let group): group.depth
    }
  }
}

extension SidebarTreeGuides {
  static func byRowID(_ rows: [SidebarBranchNesting.Row], rowsFollow: Bool) -> [String: SidebarTreeGuide] {
    let guides = guides(depths: rows.map(\.depth), continuesAfter: rowsFollow)
    return Dictionary(uniqueKeysWithValues: zip(rows.map(\.id), guides))
  }
}

extension SidebarItemGroup {
  /// Per group: whether a later group of the same project shows rows, so its
  /// last row's guide keeps going.
  static func rowsFollow(_ groups: [SidebarItemGroup]) -> [SidebarItemGroup.ID: Bool] {
    var result: [SidebarItemGroup.ID: Bool] = [:]
    var seenRows = false
    for group in groups.reversed() {
      result[group.id] = seenRows
      seenRows = seenRows || !group.rowIDs.isEmpty
    }
    return result
  }
}

/// A worktree or branch-group row under a project header: room for its tree
/// guide, and the project's shade behind it.
struct SidebarTreeRowStyle: ViewModifier {
  let guide: SidebarTreeGuide?
  let depth: Int
  @Environment(\.sidebarProjectBand) private var band
  @Environment(\.sidebarMachineStyle) private var machineStyle

  func body(content: Content) -> some View {
    content
      .environment(\.sidebarTreeGutter, guide == nil ? 0 : SidebarTreeLayout.gutter)
      .listRowBackground(SidebarProjectBackdrop(band: band, guide: guide, depth: depth, machineStyle: machineStyle))
  }
}

/// The background of a row inside a project: rows are shaded under their clear
/// header, alternating between two shades from project to project, and
/// worktree rows carry their tree guide.
struct SidebarProjectBackdrop: View {
  let band: Int?
  var guide: SidebarTreeGuide?
  var depth = 0
  /// The machine's style, read where the row is built: a row background only
  /// sees the list's environment, which carries This Mac's style.
  var machineStyle: SidebarMachineStyle?
  @Environment(\.sidebarMachineStyle) private var listMachineStyle

  var body: some View {
    ZStack(alignment: .topLeading) {
      fill
      if let guide {
        SidebarTreeGuideShape(
          guide: guide, depth: depth, step: SidebarNestLayout.indentStep, originX: SidebarTreeLayout.originX,
          gutter: SidebarTreeLayout.gutter, elbow: SidebarTreeLayout.elbowLength
        )
        .stroke(guideColor, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        .accessibilityHidden(true)
      }
    }
  }

  private var fill: Color {
    SidebarMachineColors.rowFill(band: band, style: style).color
  }

  private var guideColor: Color {
    style?.guideTint?.color.opacity(0.8) ?? Color(nsColor: .tertiaryLabelColor)
  }

  private var style: SidebarMachineStyle? {
    machineStyle ?? listMachineStyle
  }
}

nonisolated struct SidebarTreeGuideShape: Shape {
  let guide: SidebarTreeGuide
  let depth: Int
  let step: CGFloat
  let originX: CGFloat
  let gutter: CGFloat
  let elbow: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = Path()
    func x(_ level: Int) -> CGFloat {
      rect.minX + originX + CGFloat(level) * step + gutter / 2
    }
    for (level, continues) in guide.continuingLevels.enumerated() where continues {
      path.move(to: CGPoint(x: x(level), y: rect.minY))
      path.addLine(to: CGPoint(x: x(level), y: rect.maxY))
    }
    let own = x(depth)
    path.move(to: CGPoint(x: own, y: rect.minY))
    path.addLine(to: CGPoint(x: own, y: guide.isLast ? rect.midY : rect.maxY))
    path.move(to: CGPoint(x: own, y: rect.midY))
    path.addLine(to: CGPoint(x: own + elbow, y: rect.midY))
    return path
  }
}

/// A row's worktree shortcut, dim until its modifier keys are held.
struct SidebarShortcutHintText: View {
  let hint: String
  @Environment(\.emphasizedSidebarShortcutHints) private var emphasized

  var body: some View {
    let isBright = emphasized.contains(hint)
    Text(hint)
      .appFont(.caption, weight: isBright ? .semibold : nil)
      .monospacedDigit()
      .foregroundStyle(isBright ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
      .animation(.easeInOut(duration: 0.12), value: isBright)
      .accessibilityLabel("Shortcut \(hint)")
  }
}

/// The modifier keys held right now, for the sidebar's shortcut hints.
@MainActor
@Observable
final class SidebarModifierKeys {
  static let shared = SidebarModifierKeys()

  var held: EventModifiers = []
  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private var resignObserver: NSObjectProtocol?

  private init() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
      MainActor.assumeIsolated { self?.update(event.modifierFlags) }
      return event
    }
    resignObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.held = [] }
    }
  }

  nonisolated deinit {}

  private func update(_ flags: NSEvent.ModifierFlags) {
    var next: EventModifiers = []
    if flags.contains(.command) { next.insert(.command) }
    if flags.contains(.control) { next.insert(.control) }
    if flags.contains(.option) { next.insert(.option) }
    if flags.contains(.shift) { next.insert(.shift) }
    if next != held { held = next }
  }
}
