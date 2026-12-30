import SwiftUI

/// Below a plan's last line: the mode Claude goes on in, the one button that approves the plan, and after the tap, in
/// the button's place, what became of it.
struct PlanApproveButton: View {
  let card: ChatAnswerState.Card
  let tap: ChatAnswerState.Tap?
  let mayApprove: Bool
  let send: @MainActor (ChatAnswerAction) -> Void

  @Environment(\.cardLines) private var lines
  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    if mode != nil || approval != nil || untried != nil {
      VStack(alignment: .leading, spacing: 12) {
        Divider()
        if let mode { meaning(of: mode) }
        if let approval { status(approval) }
        if let approval, approval.isAnOpenApproval {
          if approval.says == .unknown { goesAgain(approval) }
        } else if let mode {
          button(mode)
          UnshownWords(isTheOnlyReason: otherReason == nil, other: otherReason)
        } else if let untried {
          Text(untried)
            .font(.subheadline)
            .isARowOfTheCard()
        }
      }
    }
  }

  private var approval: ChatAnswerState.Tap? { tap?.isAnApproval == true ? tap : nil }

  /// Why there is no button, where the sentence under the title is out of sight at the end of the plan.
  private var untried: String? {
    let approval = card.request.plan?.approval
    guard case .untried = approval, PlanApproval.standsUnderTheTitle(size, height) else { return nil }
    return PlanApprovalWords.place(approval)
  }

  private var offered: ClaudeModeAfterPlan? { card.request.plan?.approval?.mode }

  /// While a tap still counts it is the tap's, whatever the Mac's choice is by now.
  private var mode: ClaudeModeAfterPlan? {
    if let approval, approval.isAnOpenApproval { return approval.answer.mode }
    return tap?.says == .sent ? nil : offered
  }

  @ViewBuilder private func meaning(of mode: ClaudeModeAfterPlan) -> some View {
    if card.modeWasChanged, approval?.isAnOpenApproval != true {
      Text(PlanApprovalWords.modeWasChanged)
        .font(.subheadline.weight(.semibold))
        .isARowOfTheCard()
    }
    ForEach(PlanApprovalWords.sentences(mode), id: \.self) { sentence in
      Text(sentence)
        .font(.subheadline)
        .isARowOfTheCard()
    }
    if mode == offered {
      Text(PlanApprovalWords.chosen)
        .font(.caption)
        .foregroundStyle(.secondary)
        .isARowOfTheCard()
    }
  }

  private func button(_ mode: ClaudeModeAfterPlan) -> some View {
    Button(PlanApprovalWords.button(mode)) { send(.approveTapped(.init(mode: mode))) }
      .buttonStyle(.bordered)
      .disabled(!mayApprove)
      .help(otherReason ?? (isHeldForUnshownLines ? ChatAllowWords.unshown : "Approve the plan with this mode"))
      .waitsForEveryLine(in: lines)
      .onChange(of: otherReason != nil, initial: true) { lines?.unshown.holds(anotherReason: otherReason != nil) }
      .background {
        ChatAnswerSight(part: .lastButton, waitsForEveryLine: true, id: card.request.id, send: send)
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
  }

  @ViewBuilder private func goesAgain(_ approval: ChatAnswerState.Tap) -> some View {
    if let mode = approval.answer.mode {
      Text(PlanApprovalWords.goesAgain(mode))
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
    SendAgainButton(card: card, tap: approval, send: send)
  }

  private func status(_ approval: ChatAnswerState.Tap) -> some View {
    HStack(spacing: 8) {
      if approval.says == .sending { ProgressView().controlSize(.small) }
      Text(PlanCardWords.status(approval))
        .font(.subheadline)
        .foregroundStyle(approval.says == .sending ? .secondary : .primary)
    }
    .accessibilityElement(children: .combine)
  }

  private var isHeldForUnshownLines: Bool { lines?.unshown.isTold == true }

  /// Not while the words are on their way to Claude: then the foot says what becomes of them.
  private var otherReason: String? {
    card.hasRefusalWords && tap.map(\.says.allowsAnotherTap) != false ? PlanApprovalWords.wordsStand : nil
  }
}
