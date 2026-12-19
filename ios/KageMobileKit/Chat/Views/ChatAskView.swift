import SwiftUI

/// What Claude asks, as it is meant to be read. It is answered in the terminal.
struct ChatAskView: View {
  let ask: ChatAsk

  var body: some View {
    switch ask {
    case .questions(let questions):
      VStack(alignment: .leading, spacing: 20) {
        ForEach(Array(questions.enumerated()), id: \.offset) { ChatQuestionView(question: $1) }
      }
    case .plan(let plan):
      ChatMarkdown(text: plan)
    }
  }
}

private struct ChatQuestionView: View {
  let question: ChatAsk.Question

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(verbatim: question.question)
        .textSelection(.enabled)
      ForEach(Array((question.options ?? []).enumerated()), id: \.offset) { _, option in
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: option.label)
            .fontWeight(.medium)
          if let description = option.description, !description.isEmpty {
            Text(verbatim: description)
              .foregroundStyle(.secondary)
          }
        }
        .font(.subheadline)
        .textSelection(.enabled)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 10))
      }
    }
  }
}
