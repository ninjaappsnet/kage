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
  @ScaledMetric(relativeTo: .subheadline) private var tallest: CGFloat = 180

  var body: some View {
    Group {
      if card.isLive {
        AsTallAsItsContent(tallest: mayWrite ? .infinity : tallest) {
          ScrollViewReader { scroll in
            ScrollView {
              VStack(alignment: .leading, spacing: isTight ? 6 : 10) {
                answering { scroll.scrollTo(Self.typedLine, anchor: .top) }
              }
              .chatWidth()
              .padding(.vertical, isTight ? 8 : 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
          }
        }
      } else {
        ClosedPlan(card: card, tap: tap) { send(.putAwayTapped) }
          .chatWidth()
          .padding(.vertical, 12)
      }
    }
    .overlay(alignment: .top) { Divider() }
  }

  private static let typedLine = "typed line"

  @ViewBuilder private func answering(_ bringsIntoSight: @escaping () -> Void) -> some View {
    if let tap, !tap.isAnApproval { status(tap) }
    CardFieldRow(
      name: PlanCardWords.field, prompt: isHeld ? PlanApprovalWords.endOfThePlan : PlanCardWords.field, words: words,
      takesWords: mayWrite,
      mostLines: hasLittleRoom ? 2 : 4, bringsIntoSight: bringsIntoSight
    ) { button }
    .id(Self.typedLine)
    if let objection = PlanCardWords.objection(to: card) {
      Text(objection)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    if !hasLittleRoom { PlanApproval(card: card, tap: tap, onOpenTerminal: onOpenTerminal) }
  }

  @ViewBuilder private var button: some View {
    if let tap, tap.says == .unknown, !tap.isAnApproval {
      Button("Send Again") { send(.sendAgainTapped(tap.id)) }
        .buttonStyle(.bordered)
        .disabled(!card.takes(tap))
        .help("Send the same words again")
    } else if tap?.says != .sent || isHeld {
      Button {
        send(.denyTapped)
      } label: {
        CardFieldButtonWords(words: PlanCardWords.button)
      }
      .buttonStyle(.borderedProminent)
      .disabled(!maySendBack)
      .help(
        isHeld
          ? PlanApprovalWords.endOfThePlan
          : PlanCardWords.objection(to: card) ?? "Send Claude back to its plan with these words")
    }
  }

  private func status(_ tap: ChatAnswerState.Tap) -> some View {
    HStack(spacing: 8) {
      if tap.says == .sending { ProgressView().controlSize(.small) }
      Text(PlanCardWords.status(tap))
        .font(.subheadline)
        .foregroundStyle(tap.says == .sent ? .primary : .secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }

  private var hasLittleRoom: Bool { PlanApproval.standsUnderTheTitle(size, height) }

  private var isTight: Bool { height == .compact && size.isAccessibilitySize }

  /// An approval still counts, or may count, and what became of it stands at the end of the plan.
  private var isHeld: Bool { tap?.isAnOpenApproval == true }

  /// Spaces alone would hide what the field says while it is off.
  private var words: Binding<String> {
    Binding(
      get: { isHeld && !card.hasRefusalWords ? "" : card.refusalWords }, set: { send(.refusalWordsChanged($0)) })
  }
}

/// What became of the words, and the words themselves, which scroll where they need more than their share of the room.
private struct ClosedPlan: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let onDone: () -> Void

  @Environment(\.verticalSizeClass) private var height
  @ScaledMetric(relativeTo: .subheadline) private var tallest: CGFloat = 180
  @State private var isCopied = false
  @State private var id = UUID()
  @State private var view: UUID?

  private struct Seen: Equatable {
    var view: UUID?
    var isCopied: Bool
  }

  /// On a phone on its side the buttons stand beside the words, which would keep less than a line above them.
  var body: some View {
    let isBeside = height == .compact
    let layout =
      isBeside
      ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
    layout {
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
      .restsWithTheBox()
      .frame(maxWidth: isBeside ? nil : .infinity, alignment: .trailing)
      .layoutPriority(1)
    }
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

/// As tall as its content where there is room for it. A scroll view takes all of the room.
private struct AsTallAsItsContent: Layout {
  let tallest: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let whole = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
    let height = min(whole.height, proposal.height ?? .infinity, tallest)
    return CGSize(width: proposal.width ?? whole.width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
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
