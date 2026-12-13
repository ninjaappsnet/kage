import SwiftUI

struct FileTextView: View {
  let text: FileText

  var body: some View {
    let widestNumber = String(repeating: "8", count: String(text.lineCount).count)
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(text.rows.indices, id: \.self) { index in
          FileTextRow(
            text: String(text[text.rows[index]]), number: number(index), widestNumber: widestNumber
          )
          .padding(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
        }
      }
    }
    .font(.footnote.monospaced())
  }

  private func number(_ index: Int) -> Int? {
    text.rows[index].isContinued ? nil : text.rows[index].line
  }
}

private struct FileTextRow: View {
  let text: String
  let number: Int?
  let widestNumber: String

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Text(verbatim: widestNumber)
        .hidden()
        .overlay(alignment: .trailing) {
          if let number {
            LineNumber(number: number)
              .fixedSize()
          }
        }
        .accessibilityHidden(true)
      CodeLabel(text: text.isEmpty ? " " : text)
    }
  }
}
