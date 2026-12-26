import SwiftUI
import UIKit

/// A place the field can stand in.
struct ListSearchSlot: UIViewRepresentable {
  let search: ListSearch
  let place: ListSearch.Place
  let words: String?
  let onChange: (String?) -> Void

  func makeUIView(context: Context) -> Slot { Slot(search, place) }

  func updateUIView(_ slot: Slot, context: Context) {
    search.changed = onChange
    search.follow(words)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: Slot, context: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 200, height: search.field.intrinsicContentSize.height)
  }

  final class Slot: UIView {
    private weak var search: ListSearch?
    private let place: ListSearch.Place

    init(_ search: ListSearch, _ place: ListSearch.Place) {
      (self.search, self.place) = (search, place)
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    nonisolated deinit {}

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window != nil { search?.arrived(self, at: place) }
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      for field in subviews { field.frame = bounds }
    }
  }
}

/// The field and its Cancel under the bar, there only while somebody searches.
struct ListSearchBar: View {
  let slot: ListSearchSlot
  let onCancel: () -> Void

  private var isOn: Bool { slot.words != nil }

  var body: some View {
    HStack(spacing: 8) {
      slot
      if isOn {
        Button(action: onCancel) {
          Label("Cancel", systemImage: "xmark")
            .labelStyle(.iconOnly)
            .font(.body.weight(.medium))
            .padding(8)
            .frame(minWidth: 44, minHeight: 44)
            .background(.fill.tertiary, in: .circle)
            .contentShape(.circle)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .buttonStyle(.plain)
        .help("End the search")
      }
    }
    .padding(.horizontal)
    .padding(.top, 4)
    .padding(.bottom, 8)
    .frame(height: isOn ? nil : 0)
    .clipped()
    .allowsHitTesting(isOn)
  }
}
