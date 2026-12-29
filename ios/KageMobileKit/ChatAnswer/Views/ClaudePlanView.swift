import SwiftUI

/// The plan Claude waits with, as Claude wrote it. It has no scroll view of its own, and nothing in it can be tapped.
struct ClaudePlanView: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayApprove: Bool
  let send: @MainActor (ChatAnswerAction) -> Void
  let onOpenTerminal: () -> Void

  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(PlanCardWords.title)
        .font(.headline)
      if card.isLive, PlanApproval.standsUnderTheTitle(size, height) {
        PlanApproval(card: card, tap: tap, onOpenTerminal: onOpenTerminal)
      }
      if let plan = card.request.plan {
        PlanLines(plan: plan)
          .equatable()
      }
      if card.isLive { PlanApproveButton(card: card, tap: tap, mayApprove: mayApprove, send: send) }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .chatWidth()
    .padding(.top, 12)
    .padding(.bottom, isTight ? 8 : 12)
  }

  /// At the end of the plan the whole button is in sight on a 13 mini on its side too.
  private var isTight: Bool { height == .compact && size.isAccessibilitySize }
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
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let onOpenTerminal: () -> Void

  @Environment(\.dynamicTypeSize) private var size

  /// The foot of the card has no room for it in large text or on a phone on its side.
  static func standsUnderTheTitle(_ size: DynamicTypeSize, _ height: UserInterfaceSizeClass?) -> Bool {
    size >= .xxxLarge || height == .compact
  }

  var body: some View {
    layout {
      ZStack(alignment: .leading) {
        words(PlanApprovalWords.place(card.request.plan?.approval), isShown: !isAsked)
        if isAsked { words(PlanApprovalWords.outcome, isShown: true) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.bordered)
        .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
    }
  }

  private var isAsked: Bool { tap?.isAnOpenApproval == true }

  /// The words that give way keep their place, so the card doesn't move with the tap.
  private func words(_ words: String, isShown: Bool) -> some View {
    Text(words)
      .font(.footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .opacity(isShown ? 1 : 0)
      .accessibilityHidden(!isShown)
  }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
  }
}
