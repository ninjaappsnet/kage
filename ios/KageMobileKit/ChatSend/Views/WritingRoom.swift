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
  /// What a card keeps beside why a message came back.
  static let leastCard: CGFloat = 60

  var largestText: DynamicTypeSize {
    hasKeyboard && height < ChatAnswerRoom.roomForTheLargestTexts ? .accessibility3 : .accessibility5
  }

  /// So that a box with one line of this text stands whole, if need be with less around it.
  func margin(_ text: DynamicTypeSize) -> CGFloat {
    guard hasKeyboard else { return Self.margin }
    return min(Self.margin, max((height - lowestBox(text)) / 2, 0).rounded(.down))
  }

  /// What the title leaves of a page's room. None upright and on an iPad.
  static func of(_ page: Self?, below title: CGFloat = 0, _ height: UserInterfaceSizeClass?) -> Self? {
    guard height == .compact, let page else { return nil }
    return Self(height: max(page.height - title, 0), hasKeyboard: page.hasKeyboard)
  }

  /// The highest message box, with `above` of the room taken by what stands above it. Nil where nothing limits it.
  /// One that gives way has one line.
  func highestBox(_ text: DynamicTypeSize, under above: CGFloat, givesWay: Bool = false) -> CGFloat? {
    if givesWay { return lowestBox(text) }
    guard hasKeyboard || above > 0 else { return nil }
    return max((height - 2 * margin(text) - above).rounded(.down), lowestBox(text))
  }

  /// What can stand above a message box with one line.
  func highestReason(_ text: DynamicTypeSize) -> CGFloat {
    max(height - 2 * margin(text) - lowestBox(text), 0)
  }

  /// Beside a card, which keeps enough to count as seen and to be scrolled.
  func highestReasonBesideACard(_ text: DynamicTypeSize) -> CGFloat { max(highestReason(text) - Self.leastCard, 0) }

  /// What stands above the message box takes this much of its room. None over the keyboard, nor before it is measured.
  func taken(by whole: ReasonJudgement.Whole?, saying reason: ChatSendState.Notice?) -> CGFloat {
    guard !hasKeyboard, let whole, whole.reason == reason else { return 0 }
    return whole.height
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
  /// The app put the keyboard away a moment ago, and what stands where the keys stood takes no tap.
  @Entry var isResting = false
  /// Told where a page's title ends on the screen.
  @Entry var titleEnds: @MainActor (CGFloat) -> Void = { _ in }
}

extension View {
  /// For a page that ends with the message box: its whole room, its title included.
  func tells(_ page: Binding<WritingRoom?>) -> some View {
    modifier(TellsTheWritingRoom(page: page))
  }

  /// For a page under a title, so that what one writes below it leaves the title its place.
  func tellsWhereItsTitleEnds() -> some View { modifier(TellsWhereItsTitleEnds()) }

  /// For what stands above the message box. Over the keyboard on the screen of a phone on its side it is away, unless
  /// it says why a message came back and stands there whole.
  func standsWhole(_ standing: StandingAbove, onNoRoom: @escaping () -> Void) -> some View {
    modifier(StandsWholeOrIsAway(standing: standing, onNoRoom: onNoRoom))
  }

  /// For what takes a tap and can stand where the keys stood. What scrolls around it goes on scrolling.
  func restsWithTheBox() -> some View { modifier(RestsWithTheBox()) }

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
  /// Its reason is why a message came back, if this says it.
  let now: ReasonJudgement.Now
  /// The card keeps some of the room, and the reason scrolls.
  let isBesideACard: Bool
  @Binding var judgement: ReasonJudgement

  var isAway: Bool { judgement.isAway(now) }
  var untold: ChatSendState.Notice? { judgement.untold(now) }
  var look: ReasonJudgement.Look { ReasonJudgement.Look(now: now, asking: judgement.asking) }

  /// Judges with what has just been told. True when the keyboard goes down for a reason that has just come.
  func looks(_ tells: (inout ReasonJudgement) -> Void = { _ in }) -> Bool {
    var next = judgement
    tells(&next)
    let goesDown = next.looks(now)
    if next != judgement { judgement = next }
    return goesDown
  }
}

private struct RestsWithTheBox: ViewModifier {
  @Environment(\.isResting) private var isResting

  func body(content: Content) -> some View { content.disabled(isResting) }
}

private struct TellsTheWritingRoom: ViewModifier {
  @Binding var page: WritingRoom?

  /// The bar iOS shows for a hardware keyboard is lower.
  private static let lowestKeyboard: CGFloat = 100

  func body(content: Content) -> some View {
    content
      .frame(minHeight: 0, maxHeight: .infinity)
      .onGeometryChange(for: WritingRoom.self) {
        WritingRoom(height: $0.size.height, hasKeyboard: $0.safeAreaInsets.bottom > Self.lowestKeyboard)
      } action: {
        page = $0
      }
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

  @Environment(\.dynamicTypeSize) private var text

  func body(content: Content) -> some View {
    content
      // SwiftUI at times keeps in VoiceOver's tree what accessibilityHidden hides (measured on iOS 27.2, 2026-12-26).
      .accessibilityElement(children: standing.isAway ? .ignore : .contain)
      .environment(\.highestReason, highest)
      .frame(maxHeight: highest)
      .fixedSize(horizontal: false, vertical: highest != nil)
      .dynamicTypeSize(...(highest == nil || standing.now.reason == nil ? .accessibility5 : .accessibility3))
      .onGeometryChange(for: ReasonJudgement.Whole.self) {
        [reason = standing.now.reason, asking = standing.judgement.asking] in
        ReasonJudgement.Whole(reason: reason, asking: asking, height: $0.size.height)
      } action: { whole in
        if standing.looks({ $0.measured(whole) }) { onNoRoom() }
      }
      .away(standing.isAway)
      .onChange(of: standing.look, initial: true) {
        if standing.looks() { onNoRoom() }
      }
  }

  /// Nil where it stands as it does upright.
  private var highest: CGFloat? {
    guard let room = standing.now.room else { return nil }
    if room.hasKeyboard { return standing.now.isWriting && standing.now.reason != nil ? .infinity : nil }
    return standing.isBesideACard ? room.highestReasonBesideACard(text) : room.highestReason(text)
  }
}
