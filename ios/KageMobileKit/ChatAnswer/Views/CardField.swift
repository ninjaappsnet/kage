import SwiftUI

/// The own field of a card, and beside it on a phone on its side the button that sends its words. How high it stands
/// there depends on the text size; a field that takes no words shows all it holds.
struct CardFieldRow<Beside: View>: View {
  let name: String
  var prompt = ""
  @Binding var words: String
  let takesWords: Bool
  /// Upright. Nil lets it grow with its words.
  var mostLines: Int?
  /// Another letter or another text size can take the row out of sight while it is typed in.
  var bringsIntoSight: () -> Void = {}
  @ViewBuilder let beside: Beside

  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.hasALowRoom) private var hasALowRoom
  @FocusState private var isTyping: Bool

  var body: some View {
    layout {
      if standsAbove { beside }
      TextField(prompt, text: $words, axis: .vertical)
        .textFieldStyle(.plain)
        .lineLimit(lines)
        .accessibilityLabel(name)
        .focused($isTyping)
        .padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
        .background { FieldBox() }
        .frame(minHeight: isOnItsSide ? CardFieldRoom.smallestTarget : nil)
        .background {
          Button {
            isTyping = true
          } label: {
            Color.clear.contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityHidden(true)
        }
        .disabled(!takesWords)
        .id(takesWords)
      if !standsAbove { beside }
    }
    .dynamicTypeSize(...largestText)
    .isTheRowTypedIn(isTyping && takesWords && isOnItsSide)
    .takesTheMessageBoxesRoom(whileTyping: isTyping && takesWords)
    .onChange(of: words) { if isTyping { bringsIntoSight() } }
    .onChange(of: size) { if isTyping { bringsIntoSight() } }
  }

  private var isOnItsSide: Bool { height == .compact }

  private var isBelowTheField: Bool { size.isAccessibilitySize && !isOnItsSide }

  /// All the lines of a field that takes no words can fill the room, and the button is still found first.
  private var standsAbove: Bool { isBelowTheField && !takesWords }

  private var lines: Int? {
    guard takesWords else { return nil }
    return isOnItsSide ? CardFieldRoom.mostLines(size, hasALowRoom: hasALowRoom) : mostLines
  }

  private var largestText: DynamicTypeSize {
    isOnItsSide && size.isAccessibilitySize && hasALowRoom ? .accessibility3 : .accessibility5
  }

  private var layout: AnyLayout {
    isBelowTheField
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
      : AnyLayout(HStackLayout(alignment: takesWords ? .bottom : .top, spacing: 12))
  }
}

/// What a card's own field and its button get over the keyboard of a phone on its side.
enum CardFieldRoom {
  static let smallestTarget: CGFloat = 44
  /// Above and below the words of a bordered button.
  private static let buttonPadding: CGFloat = 14

  /// The words of a button beside the field, so that the whole button is large enough to tap.
  static func leastWords(_ height: UserInterfaceSizeClass?) -> CGFloat? {
    height == .compact ? smallestTarget - buttonPadding : nil
  }

  static func mostLines(_ size: DynamicTypeSize, hasALowRoom: Bool) -> Int {
    size.isAccessibilitySize || hasALowRoom && size >= .xxxLarge ? 1 : 2
  }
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

/// The words of the button beside a card's own field. On a phone on its side they stay on one line, because the room
/// over the keyboard is hardly higher than that.
struct CardFieldButtonWords: View {
  let words: String

  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    let isOnItsSide = height == .compact
    Text(words)
      .lineLimit(isOnItsSide ? 1 : nil)
      .fixedSize(horizontal: isOnItsSide, vertical: false)
      .frame(minHeight: CardFieldRoom.leastWords(height))
  }
}

extension View {
  /// For a card's own field: while it has the keyboard on a phone on its side, the message box gives its room to it.
  func takesTheMessageBoxesRoom(whileTyping isTyping: Bool) -> some View {
    modifier(TakesTheMessageBoxesRoom(isTyping: isTyping))
  }

  /// For what gives way to a field: takes no room, no tap and no key, and VoiceOver doesn't find it. It stays in its
  /// window, so it keeps what it holds and still tells what covers it.
  func away(_ isAway: Bool) -> some View {
    frame(height: isAway ? 0 : nil, alignment: .top)
      .opacity(isAway ? 0 : 1)
      .disabled(isAway)
      .accessibilityHidden(isAway)
  }
}

/// The own field of a card is typed in where the message box has no room beside it.
struct CardFieldNeedsTheRoom: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct TakesTheMessageBoxesRoom: ViewModifier {
  let isTyping: Bool

  @Environment(\.verticalSizeClass) private var height

  func body(content: Content) -> some View {
    content.preference(key: CardFieldNeedsTheRoom.self, value: isTyping && height == .compact)
  }
}
