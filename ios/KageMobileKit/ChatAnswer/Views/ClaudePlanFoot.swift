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
  @Environment(\.hasALowRoom) private var hasALowRoom
  @FocusState private var isTyping: Bool

  var body: some View {
    Group {
      if card.isLive {
        AsTallAsItsContent {
          ScrollViewReader { scroll in
            ScrollView {
              VStack(alignment: .leading, spacing: isOneLineHigh ? 6 : 10) { answering }
                .chatWidth()
                .padding(.vertical, isOneLineHigh ? 8 : 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
            .onChange(of: card.refusalWords) { if isTyping { scroll.scrollTo(Self.typedLine, anchor: .top) } }
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 10) {
          ClosedPlan(card: card, tap: tap) { send(.putAwayTapped) }
        }
        .chatWidth()
        .padding(.vertical, 12)
      }
    }
    .overlay(alignment: .top) { Divider() }
  }

  private static let typedLine = "typed line"

  @ViewBuilder private var answering: some View {
    if let tap { status(tap.says) }
    layout {
      TextField(PlanCardWords.field, text: words, axis: .vertical)
        .textFieldStyle(.plain)
        .lineLimit(1...mostLines)
        .accessibilityLabel(PlanCardWords.field)
        .focused($isTyping)
        .padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
        .background { FieldBox() }
        .frame(minHeight: isOnItsSide ? Self.smallestTarget : nil)
        .background {
          Button {
            isTyping = true
          } label: {
            Color.clear.contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityHidden(true)
        }
        .disabled(!mayWrite)
        .takesTheMessageBoxesRoom(whileTyping: isTyping)
      button
    }
    .dynamicTypeSize(...largestText)
    .id(Self.typedLine)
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
      Button {
        send(.denyTapped)
      } label: {
        Text(PlanCardWords.button)
          .frame(minHeight: isOnItsSide ? Self.smallestTarget - Self.buttonPadding : nil)
      }
      .buttonStyle(.borderedProminent)
      .disabled(!maySendBack)
      .help(PlanCardWords.objection(to: card) ?? "Send Claude back to its plan with these words")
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

  private static let smallestTarget: CGFloat = 44
  /// Above and below the words of a bordered button.
  private static let buttonPadding: CGFloat = 14

  private var isOnItsSide: Bool { height == .compact }

  /// Over a keyboard on a phone on its side there is room for one line of the largest texts, beside the button.
  private var isOneLineHigh: Bool { isOnItsSide && size.isAccessibilitySize }

  private var largestText: DynamicTypeSize { isOneLineHigh && hasALowRoom ? .accessibility3 : .accessibility5 }

  private var mostLines: Int { isOneLineHigh ? 1 : hasLittleRoom ? 2 : 4 }

  private var layout: AnyLayout {
    size.isAccessibilitySize && !isOnItsSide
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
      : AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
  }

  private var words: Binding<String> { Binding(get: { card.refusalWords }, set: { send(.refusalWordsChanged($0)) }) }
}

/// Drawn like the system's rounded border, which takes the taps beside the text and does nothing with them.
private struct FieldBox: View {
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    RoundedRectangle(cornerRadius: 5)
      .fill(Color(.systemBackground))
      .stroke(Color(.separator), lineWidth: size.isAccessibilitySize ? 1 : 0.5)
      .allowsHitTesting(false)
  }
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

/// As tall as its content where there is room for it. A scroll view takes all of the room.
private struct AsTallAsItsContent: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let whole = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
    return CGSize(width: proposal.width ?? whole.width, height: min(whole.height, proposal.height ?? .infinity))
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
