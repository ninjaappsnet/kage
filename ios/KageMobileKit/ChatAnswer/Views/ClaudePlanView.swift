import SwiftUI

/// The plan Claude waits with, as Claude wrote it. It has no scroll view of its own, and nothing in it can be tapped.
struct ClaudePlanView: View {
  let card: ChatAnswerState.Card
  let onOpenTerminal: () -> Void

  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(PlanCardWords.title)
        .font(.headline)
      if card.isLive, PlanApproval.standsUnderTheTitle(size, height) {
        PlanApproval(onOpenTerminal: onOpenTerminal)
      }
      if let plan = card.request.plan {
        PlanLines(plan: plan)
          .equatable()
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .chatWidth()
    .padding(.vertical, 12)
  }
}

/// Worked out anew only for another plan, not for every letter typed below it.
private struct PlanLines: View, Equatable {
  let plan: ClaudePlan

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(DrawnPlan(plan).lines.enumerated()), id: \.offset) { _, line in
        VisibleText(line.drawn, line.kind.font)
          .accessibilityAddTraits(line.kind == .heading ? .isHeader : [])
          .accessibilityHidden(line.isBlank)
      }
    }
  }
}

extension DrawnPlan.Kind {
  fileprivate var font: CardFont {
    switch self {
    case .words: .plan
    case .heading: .planHeading
    case .fixedWidth: .line
    }
  }
}

/// Where a plan is approved, and the way there.
struct PlanApproval: View {
  let onOpenTerminal: () -> Void

  @Environment(\.dynamicTypeSize) private var size

  /// The foot of the card has no room for it in large text or on a phone on its side.
  static func standsUnderTheTitle(_ size: DynamicTypeSize, _ height: UserInterfaceSizeClass?) -> Bool {
    size >= .xxxLarge || height == .compact
  }

  var body: some View {
    layout {
      Text(PlanCardWords.approving)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.bordered)
        .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
    }
  }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
  }
}
