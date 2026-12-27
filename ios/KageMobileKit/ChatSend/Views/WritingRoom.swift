import SwiftUI
import UIKit

/// The room a page with a message box has under its title on a phone on its side. While the keyboard is on the screen
/// it is enough for what one writes and for nothing else. Upright and on an iPad there is no such room, and with a
/// hardware keyboard there is one without a keyboard in it.
struct WritingRoom: Equatable {
  let height: CGFloat
  /// The keyboard is on the screen, and `height` ends above it.
  let hasKeyboard: Bool

  /// Above and below the message box where there is room enough.
  static let margin: CGFloat = 8

  var largestText: DynamicTypeSize {
    hasKeyboard && height < ChatAnswerRoom.roomForTheLargestTexts ? .accessibility3 : .accessibility5
  }

  /// So that a box with one line of this text stands whole, if need be with less around it.
  func margin(_ text: DynamicTypeSize) -> CGFloat {
    guard hasKeyboard else { return Self.margin }
    return min(Self.margin, max((height - lowestBox(text)) / 2, 0).rounded(.down))
  }

  /// The highest message box, with `above` of the room taken by what stands above it. Nil where nothing limits it.
  func highestBox(_ text: DynamicTypeSize, under above: CGFloat) -> CGFloat? {
    guard hasKeyboard || above > 0 else { return nil }
    return max((height - 2 * margin(text) - above).rounded(.down), lowestBox(text))
  }

  /// What can stand above a message box with one line.
  func highestReason(_ text: DynamicTypeSize) -> CGFloat {
    max(height - 2 * margin(text) - lowestBox(text), 0)
  }

  private func lowestBox(_ text: DynamicTypeSize) -> CGFloat {
    let size = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(text, largestText)))
    return ComposeField.height(ofLines: UIFont.preferredFont(forTextStyle: .body, compatibleWith: size).lineHeight)
      .rounded(.up)
  }
}

extension EnvironmentValues {
  /// How high what stands above the message box may be there.
  @Entry var highestReason: CGFloat?
  /// Told where a page's title ends on the screen.
  @Entry var titleEnds: @MainActor (CGFloat) -> Void = { _ in }
}

extension View {
  /// For a page that ends with the message box. `title` is the part of its height that its title takes.
  func tells(_ room: Binding<WritingRoom?>, below title: CGFloat = 0) -> some View {
    modifier(TellsTheWritingRoom(room: room, title: title))
  }

  /// For a page under a title, so that what one writes below it leaves the title its place.
  func tellsWhereItsTitleEnds() -> some View { modifier(TellsWhereItsTitleEnds()) }

  /// For what stands above the message box. Over the keyboard on the screen of a phone on its side it is away, unless
  /// it says why a message came back and stands there whole.
  func standsWhole(_ standing: StandingAbove, onNoRoom: @escaping () -> Void) -> some View {
    modifier(StandsWholeOrIsAway(standing: standing, onNoRoom: onNoRoom))
  }

  func gives(_ way: GivingWay) -> some View {
    fixedSize(horizontal: false, vertical: way.isBesideAReason)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        way.height = $0
      }
      .onDisappear { way.height = 0 }
      .away(way.isAway)
  }
}

/// For the status line and the bar of what Claude waits for: away over the keyboard on the screen of a phone on its
/// side, and where they don't stand whole beside why a message came back.
struct GivingWay {
  let isAway: Bool
  /// Measured as high as it is whole, whatever room it gets.
  let isBesideAReason: Bool
  @Binding var height: CGFloat

  static let not = Self(isAway: false, isBesideAReason: false, height: .constant(0))
}

struct StandingAbove {
  let room: WritingRoom?
  /// Why a message came back, if this says it.
  let reason: ChatSendState.Notice?
  /// The message box and what is around it.
  let box: CGFloat
  let isWriting: Bool
  /// A card has its share of the room, and the reason scrolls.
  let isBesideACard: Bool
  @Binding var height: CGFloat
  @Binding var isAway: Bool
}

private struct TellsTheWritingRoom: ViewModifier {
  @Binding var room: WritingRoom?
  let title: CGFloat

  @Environment(\.verticalSizeClass) private var height
  @State private var measured: WritingRoom?

  /// The bar iOS shows for a hardware keyboard is lower.
  private static let lowestKeyboard: CGFloat = 100

  func body(content: Content) -> some View {
    content
      .frame(minHeight: 0, maxHeight: .infinity)
      .onGeometryChange(for: WritingRoom.self) {
        WritingRoom(height: $0.size.height, hasKeyboard: $0.safeAreaInsets.bottom > Self.lowestKeyboard)
      } action: {
        measured = $0
      }
      .onChange(of: current, initial: true) { room = $1 }
  }

  private var current: WritingRoom? {
    guard height == .compact, let measured else { return nil }
    return WritingRoom(height: max(measured.height - title, 0), hasKeyboard: measured.hasKeyboard)
  }
}

private struct TellsWhereItsTitleEnds: ViewModifier {
  @Environment(\.titleEnds) private var titleEnds

  func body(content: Content) -> some View {
    content
      .frame(minHeight: 0, maxHeight: .infinity)
      .onGeometryChange(for: CGFloat.self) {
        $0.frame(in: .global).minY
      } action: {
        titleEnds($0)
      }
  }
}

private struct StandsWholeOrIsAway: ViewModifier {
  let standing: StandingAbove
  let onNoRoom: () -> Void

  private struct Whole: Equatable {
    var reason: ChatSendState.Notice?
    var height: CGFloat
  }

  private struct Outcome: Equatable {
    var reason: ChatSendState.Notice
    var isAway: Bool
  }

  @Environment(\.dynamicTypeSize) private var text
  @State private var whole: Whole?
  @State private var told: ChatSendState.Notice?

  func body(content: Content) -> some View {
    content
      // SwiftUI at times keeps in VoiceOver's tree what accessibilityHidden hides (measured on iOS 27.2, 2026-12-26).
      .accessibilityElement(children: isAway ? .ignore : .contain)
      .environment(\.highestReason, highest)
      .frame(maxHeight: highest)
      .fixedSize(horizontal: false, vertical: highest != nil)
      .dynamicTypeSize(...(highest == nil || standing.reason == nil ? .accessibility5 : .accessibility3))
      .onGeometryChange(for: Whole.self) { [reason = standing.reason] in
        Whole(reason: reason, height: $0.size.height)
      } action: {
        whole = $0
      }
      .away(isAway)
      .onChange(of: isAway, initial: true) { standing.isAway = $1 }
      .onChange(of: taken, initial: true) { standing.height = $1 }
      .onChange(of: outcome, initial: true) { _, outcome in
        guard told != outcome?.reason else { return }
        told = outcome?.reason
        if outcome?.isAway == true { onNoRoom() }
      }
  }

  private var isOverTheKeyboard: Bool { standing.room?.hasKeyboard == true }

  /// Nil where it stands as it does upright.
  private var highest: CGFloat? {
    guard let room = standing.room else { return nil }
    if room.hasKeyboard { return standing.isWriting && standing.reason != nil ? .infinity : nil }
    return standing.isBesideACard ? nil : room.highestReason(text)
  }

  private var isAway: Bool {
    guard let room = standing.room, room.hasKeyboard else { return false }
    guard standing.reason != nil else { return true }
    guard standing.isWriting else { return false }
    guard let whole, whole.reason == standing.reason else { return true }
    return whole.height + standing.box > room.height
  }

  /// What it takes from the message box.
  private var taken: CGFloat {
    guard highest != nil, !isAway, !isOverTheKeyboard, let whole, whole.reason == standing.reason else { return 0 }
    return whole.height
  }

  /// Nil until it is known how much room the reason needs.
  private var outcome: Outcome? {
    guard let reason = standing.reason, !isOverTheKeyboard || whole?.reason == reason else { return nil }
    return Outcome(reason: reason, isAway: isAway)
  }
}
