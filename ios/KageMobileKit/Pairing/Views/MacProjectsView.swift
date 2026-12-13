import SwiftUI

struct MacProjectsView: View {
  let content: MacProjectsContent

  var body: some View {
    List {
      Section(content.heading) {
        switch content.list {
        case .empty(let message):
          Text(message)
            .foregroundStyle(.secondary)
        case .rows(let rows):
          ForEach(rows) { row in
            VStack(alignment: .leading, spacing: 2) {
              Text(row.name)
                .font(.body)
              Text(row.branches)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
      }
    }
  }
}
