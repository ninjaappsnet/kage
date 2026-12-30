import Combine
import SwiftUI
import UIKit

/// Keeps a card at its line when its lines are laid out anew, or at the line being typed, and holds the keys that move
/// it at the first line that wasn't shown yet, as modelled in formal/ios-chat-answer/Sight.tla. What was shown is known
/// only here, for as long as this view of the card lives.
@MainActor
final class CardLines {
  struct Span: Equatable, Sendable {
    var top: CGFloat
    var bottom: CGFloat

    func isInSight(of other: Span) -> Bool { bottom > other.top + 1 && top < other.bottom - 1 }

    func isWhole(in other: Span) -> Bool { top >= other.top - 1 && bottom <= other.bottom + 1 }
  }

  /// One row of Claude's words, and where it stands on the card.
  @MainActor
  final class Row {
    fileprivate(set) var span: Span?
    fileprivate(set) var isShown = false
    /// The card stood still at the row's end or below it, shown or not, and nobody scrolled back since.
    fileprivate var wasReached = false
    /// The parts that were shown, from the row's own top.
    fileprivate var parts: [ClosedRange<CGFloat>] = []

    nonisolated deinit {}

    fileprivate func shows(_ seen: Span) {
      guard !isShown, let span else { return }
      let (start, end) = (max(seen.top, span.top) - span.top, min(seen.bottom, span.bottom) - span.top)
      guard end >= start else { return }
      let near = parts.filter { $0.lowerBound <= end + 1 && $0.upperBound >= start - 1 }
      let low = near.map(\.lowerBound).reduce(start, min)
      let high = near.map(\.upperBound).reduce(end, max)
      parts = (parts.filter { part in !near.contains(part) } + [low...high]).sorted { $0.lowerBound < $1.lowerBound }
      isShown = low <= 1 && high >= span.bottom - span.top - 1
    }

    fileprivate func isShown(in passed: Span) -> Bool {
      guard !isShown, let span else { return true }
      let (start, end) = (max(passed.top, span.top) - span.top, min(passed.bottom, span.bottom) - span.top)
      return end - start <= 1 || parts.contains { $0.lowerBound <= start + 1 && $0.upperBound >= end - 1 }
    }

    fileprivate var depth: CGFloat { parts.first.flatMap { $0.lowerBound <= 1 ? $0.upperBound : nil } ?? 0 }
  }

  private struct Listed {
    weak var row: Row?
  }

  /// Where the card stood, counted from the row it stood at.
  private struct Place {
    weak var row: Row?
    var below: CGFloat
  }

  private struct Look: Equatable {
    var seen: Span
    var width: CGFloat
    var content: CGSize
    var whole: CGSize
    var field: CGFloat?

    var room: CGSize { CGSize(width: width, height: seen.bottom - seen.top) }

    /// The room is worked out anew at every look and differs in its last digits.
    func hasRoom(of other: Look?) -> Bool {
      guard let other else { return false }
      return abs(room.width - other.room.width) < 0.01 && abs(room.height - other.room.height) < 0.01
    }
  }

  nonisolated static let space = "card"
  /// How much of its room a card goes on by with Page Down.
  private static let page = 0.8
  /// How long the card stands still before what it shows counts as having been on the screen. The system scrolls to a
  /// field that gets the keyboard, past everything above it.
  private static let rest: CFTimeInterval = 0.1

  private weak var content: UIView?
  private var passes: MainLoopPasses?
  private var editing: [AnyCancellable] = []
  private var scrolling: NSKeyValueObservation?
  private weak var scrolled: UIScrollView?
  private var listed: [Listed] = []

  private var last: Look?
  private var isLaidOutAnew = false
  /// Another look at the same place finds nothing new.
  private var isLookedAt = false
  private var standsSince: CFTimeInterval = 0
  /// The row the card stands at, and where it stood. There is none while the card stands above every row.
  private weak var first: Row?
  private var firstSpan: Span?

  /// The field that has the keyboard.
  private weak var field: UITextView?
  /// The field was in sight since it got the keyboard. Until then the card stays at its line while words are typed.
  private var follows = false
  private var keepsTheTypedLine = false
  /// The field's row with the button beside it, on a phone on its side.
  private weak var typedRow: Row?
  /// Words were typed since the card had another room. Then a field of another height holds another line of them.
  private var hasTyped = false
  /// Where the row with the cursor stood on the card at the last look. Words can give the cursor its new line before
  /// the field is laid out: a place out of sight counts only once the card was laid out or scrolled.
  private var typedSpan: Span?
  /// Where the card stood when the keyboard went on a phone on its side, until it stands still again. UIKit
  /// decides the order: the field loses the focus, and the message box and the status line come back, only after the
  /// card was laid out in the room of both and scrolled up to fill it.
  private var stoodWithTheKeyboard: Place?
  /// The system scrolls to the field with the keyboard each time the keyboard has come, wherever the card stands.
  private var isScrolledByTheKeyboard = false
  private var stood: CGFloat = 0
  private var nextLook: Timer?

  private(set) var isAllShown = false
  let unshown = UnshownLines()
  /// Where a key moves the card to. What it passes on the way there isn't read.
  private var keyTarget: CGFloat?

  /// A test sets the time, and says what a finger does.
  var clock: @MainActor () -> CFTimeInterval
  var isMovedByAFinger: @MainActor (UIScrollView) -> Bool = { $0.isTracking || $0.isDragging || $0.isDecelerating }

  init(clock: @escaping @MainActor () -> CFTimeInterval = { CACurrentMediaTime() }) { self.clock = clock }

  nonisolated deinit {}

  func watch(_ content: UIView) {
    self.content = content
    passes = MainLoopPasses { [weak self] in self?.look() }
    let center = NotificationCenter.default
    editing = [
      center.publisher(for: UITextView.textDidBeginEditingNotification).sink { [weak self] began in
        MainActor.assumeIsolated { self?.takesTheKeyboard(began.object as? UITextView) }
      },
      center.publisher(for: UITextView.textDidEndEditingNotification).sink { [weak self] ended in
        MainActor.assumeIsolated { self?.losesTheKeyboard(ended.object as? UITextView) }
      },
      center.publisher(for: UITextView.textDidChangeNotification).sink { [weak self] changed in
        MainActor.assumeIsolated {
          guard let self, let field = self.field, changed.object as? UITextView === field else { return }
          self.hasTyped = true
        }
      },
      center.publisher(for: UIResponder.keyboardDidShowNotification).sink { [weak self] _ in
        MainActor.assumeIsolated { self?.keyboardCame() }
      },
    ]
  }

  func leave() { (passes, editing, scrolling) = (nil, [], nil) }

  func place(_ row: Row, _ span: Span) {
    guard row.span != span else { return }
    if row.span == nil {
      listed.append(Listed(row: row))
      isAllShown = false
    }
    if let old = row.span, abs((old.bottom - old.top) - (span.bottom - span.top)) > 0.5 { row.parts = [] }
    row.span = span
    isLaidOutAnew = true
    keepsItsLine()
  }

  fileprivate func types(in row: Row, _ isTyping: Bool) {
    guard isTyping != (typedRow === row) else { return }
    typedRow = isTyping ? row : nil
    isLaidOutAnew = true
  }

  fileprivate func placesTyped(_ row: Row, _ span: Span) {
    guard row.span != span else { return }
    row.span = span
    guard typedRow === row else { return }
    isLaidOutAnew = true
    keepsItsLine()
  }

  /// UIKit lays the card out in the same pass in which SwiftUI gave its lines another place.
  func isLaidOut() { keepsItsLine() }

  func moves(by key: KeyEquivalent) {
    guard let scroll, let seen else { return }
    if seen == last?.seen { isLookedAt = read(rows, seen, scroll) }
    let page = (seen.bottom - seen.top) * Self.page
    let target = min(key == .end ? .infinity : (keyTarget ?? seen.top) + page, furthest(from: seen))
    keyTarget = min(target, end(of: scroll))
    move(to: target, animated: !UIAccessibility.isReduceMotionEnabled)
  }
}

extension CardLines {
  private var scroll: UIScrollView? {
    guard let content else { return nil }
    if let scrolled, content.isDescendant(of: scrolled) { return scrolled }
    return sequence(first: content, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
  }

  /// The part of the card in sight.
  private var seen: Span? {
    guard let scroll, let content else { return nil }
    let room = scroll.convert(scroll.bounds.inset(by: scroll.adjustedContentInset), to: content)
    return Span(top: room.minY, bottom: room.maxY)
  }

  var rows: [(row: Row, span: Span)] {
    listed.compactMap { listed in listed.row.flatMap { row in row.span.map { (row, $0) } } }
      .sorted { $0.span.top < $1.span.top }
  }

  /// Where the card stands at its end.
  private func end(of scroll: UIScrollView) -> CGFloat {
    guard let content, let seen else { return 0 }
    return max(content.bounds.height - (seen.bottom - seen.top), 0)
  }

  private func move(to target: CGFloat, animated: Bool = false) {
    guard let scroll, let seen else { return }
    let distance = min(max(target, 0), end(of: scroll)) - seen.top
    guard abs(distance) > 0.5 else { return }
    scroll.setContentOffset(
      CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + distance), animated: animated)
  }

  func look() {
    guard let scroll, let content else { return }
    if isScrolledByTheKeyboard { stays(scroll) }
    guard let seen else { return }
    let now = look(at: seen, of: content, in: scroll)
    guard isLaidOutAnew || !isLookedAt || now != last else { return }
    listed.removeAll { $0.row == nil }
    follow(scroll)
    if seen != last?.seen { standsSince = clock() }
    let isAnotherLayout = isLaidOutAnew || !now.hasRoom(of: last) || now.content != last?.content
    if isAnotherLayout {
      isLaidOutAnew = true
      if !now.hasRoom(of: last) { hasTyped = false }
      if follows, hasTyped, now.field != last?.field { keepsTheTypedLine = true }
      keepsItsLine()
      goesBackToWhereItStood(scroll)
    }
    remember(now, isAnotherLayout: isAnotherLayout)
    isLaidOutAnew = false
  }

  private func look(at seen: Span, of content: UIView, in scroll: UIScrollView) -> Look {
    Look(
      seen: seen, width: scroll.bounds.width, content: content.bounds.size, whole: scroll.contentSize,
      field: field?.bounds.height)
  }

  private func follow(_ scroll: UIScrollView) {
    guard scroll !== scrolled else { return }
    scrolled = scroll
    scroll.allowsKeyboardScrolling = false
    scrolling = scroll.observe(\.contentOffset) { [weak self] _, _ in
      MainActor.assumeIsolated { self?.isScrolled() }
    }
  }

  /// The card can be laid out anew in the pass in which it was scrolled, before the next look at it.
  private func isScrolled() {
    if isScrolledByTheKeyboard, let scroll, scroll.isScrollAnimating { stays(scroll) }
    guard !isLaidOutAnew, let last, let scroll, let content, let seen else { return }
    let now = look(at: seen, of: content, in: scroll)
    guard now.hasRoom(of: last), now.content == last.content, now.whole == last.whole else { return }
    stands(at: seen, rows)
  }

  private func stands(at seen: Span, _ rows: [(row: Row, span: Span)]) {
    first = rows.last { $0.span.top <= seen.top + 1 }?.row
    firstSpan = first?.span ?? rows.first?.span
  }

  /// The first row in sight is still the first one, or the card stands a little earlier.
  private func keepsItsLine() {
    guard isLaidOutAnew, last != nil, let seen else { return }
    keyTarget = nil
    if keepsTheTypedLine, let line = typedLine, mayFollow(line) {
      guard !isWhereItWas(line, seen) else { return }
      if line.bottom > seen.bottom { move(to: line.bottom - (seen.bottom - seen.top)) }
      if line.top < seen.top { move(to: line.top) }
    } else if let first, let span = first.span {
      if span != firstSpan { move(to: span.top) }
    } else if rows.first?.span != firstSpan {
      move(to: 0)
    }
  }

  private func goesBackToWhereItStood(_ scroll: UIScrollView) {
    guard let place = stoodWithTheKeyboard, let span = place.row?.span, !isMovedByAFinger(scroll) else { return }
    move(to: span.top + place.below)
  }

  /// What changed is below the row with the cursor, which is in sight as much as it was.
  private func isWhereItWas(_ line: Span, _ seen: Span) -> Bool {
    guard let typedSpan, let last else { return false }
    return abs(line.top - typedSpan.top) < 0.5 && abs(line.bottom - typedSpan.bottom) < 0.5
      && abs((seen.bottom - seen.top) - last.room.height) < 0.01
  }

  private func remember(_ look: Look, isAnotherLayout: Bool) {
    guard let seen, let scroll else { return }
    let rows = rows
    let isScrolled = !isAnotherLayout && seen.top != last?.seen.top
    if isAnotherLayout || isScrolled || typedLine.map({ $0.isWhole(in: seen) }) != false { typedSpan = typedLine }
    if isScrolled { for row in rows where row.span.bottom > seen.bottom + 1 { row.row.wasReached = false } }
    if let line = typedLine {
      let isInSight = line.isInSight(of: seen)
      follows = follows || isInSight
      if isInSight {
        keepsTheTypedLine = true
      } else if isScrolled {
        keepsTheTypedLine = false
      }
    }
    stands(at: seen, rows)
    if let target = keyTarget, abs(seen.top - target) < 1 || !scroll.isScrollAnimating { keyTarget = nil }
    isLookedAt = read(rows, seen, scroll)
    if isScrolled || !isAnotherLayout && clock() - standsSince >= Self.rest { stoodWithTheKeyboard = nil }
    if stoodWithTheKeyboard != nil { isLookedAt = false }
    last = look
    last?.seen = seen
  }
}

/// What was shown, and the keys, which go no further.
extension CardLines {
  /// Whether that is all there is to read at this place.
  private func read(_ rows: [(row: Row, span: Span)], _ seen: Span, _ scroll: UIScrollView) -> Bool {
    guard keyTarget == nil, let content, !rows.isEmpty, !Presentations.coverCard(content) else { return false }
    let isMovedByAFinger = isMovedByAFinger(scroll) && !scroll.isScrollAnimating
    let isAtRest = clock() - standsSince >= Self.rest
    if !isAtRest { looksAgain() }
    if isAtRest { for row in rows where row.span.bottom <= seen.bottom + 1 { row.row.wasReached = true } }
    guard seen.bottom - seen.top >= ChatAnswerSight.lowestRoom else { return isAtRest }
    guard isMovedByAFinger || isAtRest else { return false }
    for row in rows { row.row.shows(seen) }
    isAllShown = rows.allSatisfy(\.row.isShown)
    unshown.look(at: seen, isAllShown: isAllShown, isAtRest: isAtRest)
    return isAtRest
  }

  /// A card that stands still gives the main run loop nothing to do, so no look would come.
  private func looksAgain() {
    guard nextLook?.isValid != true else { return }
    nextLook = .scheduledTimer(withTimeInterval: Self.rest, repeats: false) { _ in }
  }

  /// The furthest a key may take the card, so that every row is wholly on the screen once, where the card has room for
  /// it, and otherwise every part of it.
  private func furthest(from seen: Span) -> CGFloat {
    guard let next = rows.first(where: { !$0.row.isShown }) else { return rows.isEmpty ? seen.top : .infinity }
    let (span, depth, room) = (next.span, next.row.depth, seen.bottom - seen.top)
    let before = rows.map(\.span.bottom).filter { $0 <= span.top + 1 }.max()
    if span.top + depth < seen.top - 1 {
      let start = before ?? span.top
      return span.bottom - span.top > room ? max(span.top + depth - room / 3, start) : start
    }
    if let start = [before, span.top].compactMap(\.self).first(where: { $0 > seen.top + 1 }) { return start }
    return max(span.top + depth - room / 3, seen.top)
  }

  private func takesTheKeyboard(_ view: UITextView?) {
    guard let view, let scroll, view.isDescendant(of: scroll) else { return }
    (field, isLookedAt, typedSpan, hasTyped, stoodWithTheKeyboard) = (view, false, nil, false, nil)
    follows = typedLine.flatMap { line in last.map { line.isInSight(of: $0.seen) } } ?? false
    keepsTheTypedLine = follows
  }

  /// Whether the app may bring the line being typed into sight: it takes no part out of sight above that wasn't shown,
  /// unless the card stood below that part already and nobody scrolled it back.
  private func mayFollow(_ line: Span) -> Bool {
    guard let seen else { return false }
    let passed = Span(top: seen.top, bottom: line.bottom - (seen.bottom - seen.top))
    return passed.bottom <= passed.top + 1 || rows.allSatisfy { $0.row.wasReached || $0.row.isShown(in: passed) }
  }

  private func keyboardCame() {
    guard field != nil, !isScrolledByTheKeyboard, let scroll else { return }
    if keepsTheTypedLine, let line = typedLine, mayFollow(line) { return }
    (isScrolledByTheKeyboard, stood) = (true, scroll.contentOffset.y)
  }

  /// A key may be moving the card just then, and goes on to where it was going.
  private func stays(_ scroll: UIScrollView) {
    isScrolledByTheKeyboard = false
    guard scroll.isScrollAnimating else { return }
    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: stood), animated: false)
    if let keyTarget { move(to: keyTarget, animated: true) }
  }

  private func losesTheKeyboard(_ view: UITextView?) {
    guard let view, view === field else { return }
    if typedRow != nil, let last, let first, let span = first.span {
      stoodWithTheKeyboard = Place(row: first, below: last.seen.top - span.top)
    }
    (field, follows, keepsTheTypedLine) = (nil, false, false)
  }

  /// The row with the cursor in the field that has the keyboard, with the field's border, on the card.
  private var typedLine: Span? {
    guard let field, let content, let end = field.selectedTextRange?.end else { return nil }
    let cursor = field.convert(field.caretRect(for: end), to: content)
    guard cursor.minY.isFinite, cursor.maxY.isFinite else { return nil }
    let line = Span(top: cursor.minY - Self.border, bottom: cursor.maxY + Self.border)
    guard let row = typedRow?.span, let seen, row.bottom - row.top <= seen.bottom - seen.top + 1 else { return line }
    return row
  }

  private static let border: CGFloat = 7
}

/// What the card says below its last button while a line of it wasn't shown.
@Observable
@MainActor
final class UnshownLines {
  /// A card taller than its room keeps the place before the words are needed, so nothing moves when they come or go. It
  /// gives it up only out of sight: at the largest text on a phone on its side it would push Allow Once out of sight.
  fileprivate(set) var keepsPlace = false
  fileprivate(set) var isTold = false

  @ObservationIgnored fileprivate var button: CardLines.Span?
  @ObservationIgnored fileprivate var words: CardLines.Span?
  @ObservationIgnored private var holdsAnotherReason = false

  nonisolated deinit {}

  /// Another reason why the button is off takes the same place, also once every line was shown.
  func holds(anotherReason: Bool) {
    holdsAnotherReason = anotherReason
    if anotherReason, !keepsPlace { keepsPlace = true }
  }

  fileprivate func look(at seen: CardLines.Span, isAllShown: Bool, isAtRest: Bool) {
    if isAllShown {
      if isTold { isTold = false }
      if keepsPlace, !holdsAnotherReason, words?.isInSight(of: seen) != true { keepsPlace = false }
    } else if isAtRest {
      if !keepsPlace { keepsPlace = true }
      if !isTold, isBelowTheLines(seen) { isTold = true }
    }
  }

  private func isBelowTheLines(_ seen: CardLines.Span) -> Bool {
    if let button, button.top >= seen.top - 1, button.bottom <= seen.bottom + 1 { return true }
    return words.map { $0.bottom <= seen.bottom + 1 && $0.bottom > seen.top } == true
  }
}

extension EnvironmentValues {
  @Entry var cardLines: CardLines?
}

/// What scrolls of a card.
struct CardScroll<Content: View>: View {
  @ViewBuilder let content: Content

  @State private var lines = CardLines()

  var body: some View {
    ScrollView {
      content
        .coordinateSpace(.named(CardLines.space))
        .background { CardLinesView(lines: lines) }
        .environment(\.cardLines, lines)
    }
    .onKeyPress(keys: [.end, .pageDown]) { press in
      lines.moves(by: press.key)
      return .handled
    }
  }
}

struct CardLinesView: UIViewRepresentable {
  let lines: CardLines

  func makeUIView(context: Context) -> UIView {
    let view = Content()
    view.isUserInteractionEnabled = false
    view.lines = lines
    lines.watch(view)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) {}

  static func dismantleUIView(_ view: UIView, coordinator: ()) { (view as? Content)?.lines?.leave() }

  final class Content: UIView {
    fileprivate(set) weak var lines: CardLines?

    nonisolated deinit {}

    override func layoutSubviews() {
      super.layoutSubviews()
      lines?.isLaidOut()
    }
  }
}

extension View {
  /// One row of what a card draws from Claude's message or from the file. The card can stand at it, and Allow Once is
  /// off until it was shown.
  func isARowOfTheCard() -> some View { modifier(CardRow()) }

  /// The row of a card's own field, with the button beside it: while it is typed in all of it stays in sight.
  func isTheRowTypedIn(_ isTyping: Bool) -> some View { modifier(TypedRow(isTyping: isTyping)) }

  /// The button that is off until every line was shown.
  func waitsForEveryLine(in lines: CardLines?) -> some View {
    onSpan { lines?.unshown.button = $0 }
  }

  fileprivate func onSpan(_ action: @escaping (CardLines.Span) -> Void) -> some View {
    onGeometryChange(for: CardLines.Span.self) { part in
      let frame = part.frame(in: .named(CardLines.space))
      return CardLines.Span(top: frame.minY, bottom: frame.maxY)
    } action: {
      action($0)
    }
  }
}

/// Why Allow Once is off, in the place the card keeps for it.
struct UnshownWords: View {
  let isTheOnlyReason: Bool
  /// Said in the same place in place of the words about lines.
  var other: String?

  @Environment(\.cardLines) private var lines

  var body: some View {
    if let lines, lines.unshown.keepsPlace {
      let isTold = isTheOnlyReason && lines.unshown.isTold
      ZStack(alignment: .topLeading) {
        Text(ChatAllowWords.unshown)
          .reason(isTold: isTold)
        if let other { Text(other).reason(isTold: true) }
      }
      .onSpan { lines.unshown.words = $0 }
      .onDisappear { lines.unshown.words = nil }
    }
  }
}

extension Text {
  fileprivate func reason(isTold: Bool) -> some View {
    font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .opacity(isTold ? 1 : 0)
      .accessibilityHidden(!isTold)
  }
}

private struct CardRow: ViewModifier {
  @Environment(\.cardLines) private var lines
  @State private var row = CardLines.Row()

  func body(content: Content) -> some View {
    content.onSpan { [lines, row] in lines?.place(row, $0) }
  }
}

private struct TypedRow: ViewModifier {
  let isTyping: Bool

  @Environment(\.cardLines) private var lines
  @State private var row = CardLines.Row()

  func body(content: Content) -> some View {
    content
      .onSpan { [lines, row] in lines?.placesTyped(row, $0) }
      .onChange(of: isTyping, initial: true) { lines?.types(in: row, isTyping) }
  }
}
