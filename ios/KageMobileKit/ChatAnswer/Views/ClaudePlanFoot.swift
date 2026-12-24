import SwiftUI
import UIKit

/// Below what scrolls, in sight wherever the plan was read: the words Claude is sent back with, or what became of them.
struct ClaudePlanFoot: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayWrite: Bool
  let maySendBack: Bool
  let send: @MainActor (ChatAnswerAction) -> Void
  let onOpenTerminal: () -> Void

  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if card.isLive { answering } else { ClosedPlan(card: card, tap: tap) { send(.putAwayTapped) } }
    }
    .chatWidth()
    .padding(.vertical, 12)
    .overlay(alignment: .top) { Divider() }
  }

  @ViewBuilder private var answering: some View {
    if let tap { status(tap.says) }
    layout {
      TextField(PlanCardWords.field, text: words, axis: .vertical)
        .textFieldStyle(.roundedBorder)
        .lineLimit(1...(hasLittleRoom ? 2 : 4))
        .disabled(!mayWrite)
        .accessibilityLabel(PlanCardWords.field)
      button
    }
    if let objection = PlanCardWords.objection(to: card) {
      Text(objection)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    if !hasLittleRoom { PlanApproval(onOpenTerminal: onOpenTerminal) }
  }

  @ViewBuilder private var button: some View {
    if let tap, tap.says == .unknown {
      Button("Send Again") { send(.sendAgainTapped(tap.id)) }
        .buttonStyle(.bordered)
        .disabled(!card.takesItsLastButton)
        .help("Send the same words again")
    } else if tap?.says != .sent {
      Button(PlanCardWords.button) { send(.denyTapped) }
        .buttonStyle(.borderedProminent)
        .disabled(!maySendBack)
        .help("Send Claude back to its plan with these words")
    }
  }

  private func status(_ says: ChatAnswerState.Says) -> some View {
    HStack(spacing: 8) {
      if says == .sending { ProgressView().controlSize(.small) }
      Text(PlanCardWords.status(says))
        .font(.subheadline)
        .foregroundStyle(says == .sent ? .primary : .secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }

  private var hasLittleRoom: Bool { PlanApproval.standsUnderTheTitle(size, height) }

  private var layout: AnyLayout {
    size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
      : AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
  }

  private var words: Binding<String> { Binding(get: { card.refusalWords }, set: { send(.refusalWordsChanged($0)) }) }
}

/// What became of the words, and the words themselves, which scroll where they need more than their share of the room.
private struct ClosedPlan: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let onDone: () -> Void

  @ScaledMetric(relativeTo: .subheadline) private var tallest: CGFloat = 180
  @State private var isCopied = false
  @State private var id = UUID()
  @State private var view: UUID?

  private struct Seen: Equatable {
    var view: UUID?
    var isCopied: Bool
  }

  var body: some View {
    AtMost(height: tallest) {
      ViewThatFits(in: .vertical) {
        whole
        ScrollView { whole }
          .scrollIndicatorsFlash(trigger: Seen(view: view, isCopied: isCopied))
      }
    }
    .background {
      ChatAnswerSight(id: id) { sight in
        if case .cardShown(_, let view) = sight { self.view = view } else { view = nil }
      }
    }
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) { buttons }
      VStack(alignment: .trailing, spacing: 8) { buttons }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
    .layoutPriority(1)
  }

  @ViewBuilder private var buttons: some View {
    if holdsUnsentWords {
      Button(isCopied ? PlanCardWords.copied : PlanCardWords.copy) {
        UIPasteboard.general.string = card.refusalWords
        isCopied = true
      }
      .buttonStyle(.bordered)
      .help("Copy your words")
    }
    Button("Done", action: onDone)
      .buttonStyle(.bordered)
      .help("Put this card away")
  }

  private var whole: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(PlanCardWords.ending(after: tap, on: card))
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
      if card.hasRefusalWords {
        VisibleText(card.refusalWords, .words)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var holdsUnsentWords: Bool { card.hasRefusalWords && tap?.says != .sent && tap?.says != .sending }
}

/// As tall as its content, up to this height. A frame with a highest height takes all of it.
private struct AtMost: Layout {
  let height: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let room = ProposedViewSize(width: proposal.width, height: min(proposal.height ?? height, height))
    return subviews.first?.sizeThatFits(room) ?? .zero
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}
