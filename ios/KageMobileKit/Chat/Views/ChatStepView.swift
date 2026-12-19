import SwiftUI

/// One step of Claude's, a line that opens to what went in and what came out.
struct ChatStepView: View {
  let step: ChatStep
  let isOpen: Bool
  let details: DeviceChatDetails?
  let onTap: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: onTap) { header }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
        .help(isOpen ? "Hide the details of this step" : "Show the details of this step")
      if isOpen {
        ChatStepDetails(step: step, details: details)
          .padding(.top, 4)
          .padding(.bottom, 12)
      }
    }
  }

  private var header: some View {
    let tool = ChatTool(step.name)
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      ChatSymbol(name: tool.symbol)
      Text(
        "\(Text(verbatim: tool.title).fontWeight(.medium).foregroundStyle(.primary))  \(Text(verbatim: step.summary))"
      )
      .lineLimit(isOpen ? nil : 2)
      .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
      outcome
      Image(systemName: "chevron.right")
        .imageScale(.small)
        .fontWeight(.semibold)
        .foregroundStyle(.tertiary)
        .rotationEffect(.degrees(isOpen ? 90 : 0))
        .accessibilityHidden(true)
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .padding(.vertical, 9)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var outcome: some View {
    switch step.outcome {
    case .failed:
      Image(systemName: "xmark.circle.fill")
        .foregroundStyle(.red)
        .accessibilityLabel("Failed")
    case .waiting:
      Image(systemName: "ellipsis.circle")
        .accessibilityLabel("Not finished")
    case .done, .none:
      EmptyView()
    }
  }
}

/// The symbol in front of a line, as wide as every other one.
struct ChatSymbol: View {
  let name: String

  @ScaledMetric(relativeTo: .subheadline) private var width = 22

  var body: some View {
    Image(systemName: name)
      .imageScale(.small)
      .frame(width: width)
      .accessibilityHidden(true)
  }
}

private struct ChatStepDetails: View {
  let step: ChatStep
  let details: DeviceChatDetails?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let details {
        if let path = details.path, path != step.summary {
          Text(verbatim: path)
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
        if let diff = details.diff {
          ChatDiff(lines: diff)
        } else if let ask = ChatAsk(tool: step.name, input: details.input) {
          ChatAskView(ask: ask)
        } else if !details.input.isEmpty {
          ChatCode(code: details.input)
        }
        if let output = details.output, !output.isEmpty, details.diff == nil || step.outcome == .failed {
          VStack(alignment: .leading, spacing: 4) {
            Text(step.outcome == .failed ? "Error" : "Output")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(step.outcome == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            ChatCode(code: output)
          }
        }
        if details.isCut { ChatCutNotice() }
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
