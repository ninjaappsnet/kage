import SwiftUI
import Testing

@testable import KageMobileKit

/// Walks every order in which a message is refused, its reason and its box are measured, and the phone changes, and
/// lets the type the view calls judge each of them.
@MainActor
struct ReasonJudgementExplorerTests {
  @Test(.timeLimit(.minutes(20)))
  func aReasonIsJudgedOnceAndByWhatBelongsToItInEveryOrder() async {
    let explorer = ReasonExplorer()
    await explorer.explore()
    for broken in explorer.broken.sorted(by: { $0.key < $1.key }) {
      Issue.record(
        "\(broken.key): \(broken.value.count) states, for example after \(explorer.way(to: broken.value.example))")
    }
    #expect(explorer.states > ReasonExplorer.fewest, "only \(explorer.states) states")
    #expect(explorer.states < ReasonExplorer.most, "more than \(ReasonExplorer.most) states: not every one was reached")
    #expect(explorer.judgedInABoxAsHighAsBefore > 0, "no box came back as high as it was")
    print("reason judgement: \(explorer.states) states, \(explorer.judgedInABoxAsHighAsBefore) as high as before")
  }
}

private enum Words: Int, CaseIterable {
  /// Fits beside one line where there are 100 points.
  case few = 1
  /// Fits beside none.
  case many

  static func number(_ notice: ChatSendState.Notice?) -> Int {
    guard let notice else { return 0 }
    return notice.text == "few" ? 1 : 2
  }

  var notice: ChatSendState.Notice { .init(text: self == .few ? "few" : "many", offersTerminal: false) }

  func height(_ isLarger: Bool) -> CGFloat {
    switch self {
    case .few: isLarger ? 62 : 38
    case .many: isLarger ? 200 : 120
    }
  }
}

private struct Draft: Hashable {
  var lines: Int
  var hasALetterMore = false

  static let empty = Self(lines: 0)

  static func number(_ text: String?) -> Int {
    switch text {
    case nil: 0
    case "": 1
    case "!": 2
    case "1": 3
    case "1!": 4
    case "1\n2": 5
    case "1\n2!": 6
    case "1\n2\n3\n4": 7
    default: 8
    }
  }

  var number: Int { (lines == 4 ? 3 : lines) * 2 + (hasALetterMore ? 1 : 0) }

  var text: String {
    switch lines {
    case 0: hasALetterMore ? "!" : ""
    case 1: hasALetterMore ? "1!" : "1"
    case 2: hasALetterMore ? "1\n2!" : "1\n2"
    default: hasALetterMore ? "1\n2\n3\n4!" : "1\n2\n3\n4"
    }
  }

  func height(_ isLarger: Bool) -> CGFloat {
    switch lines {
    case 0, 1: isLarger ? 45 : 38
    case 2: isLarger ? 75 : 60
    default: isLarger ? 110 : 84
    }
  }
}

private struct Measured: Hashable {
  /// Nil while no reason is there.
  var draft: Draft?
  var words: Words?
  var asking: ReasonJudgement.Asking
  var height: CGFloat

  @MainActor
  func pack(into packed: inout Packed, _ asking: ReasonJudgement.Asking) {
    guard self.asking.reason == asking.reason else { return packed.add(0, 1) }
    packed.add(1, 1)
    packed.add(words?.rawValue ?? draft.map { 1 + $0.number } ?? 0, 4)
    packed.add(Heights.number(height), 4)
  }
}

/// What the app's own code says of a room, asked once for each.
@MainActor
private enum Rooms {
  struct Measures {
    var margins: CGFloat
    var highestBox: CGFloat
  }

  private struct Asked: Hashable {
    var height: CGFloat
    var hasKeyboard: Bool
    var isLarger: Bool
  }

  private static var known: [Asked: Measures] = [:]

  static func measures(_ room: WritingRoom?, _ isLarger: Bool) -> Measures {
    guard let room else { return Measures(margins: 2 * WritingRoom.margin, highestBox: .infinity) }
    let asked = Asked(height: room.height, hasKeyboard: room.hasKeyboard, isLarger: isLarger)
    if let measures = known[asked] { return measures }
    let text = isLarger ? DynamicTypeSize.xxxLarge : .large
    let measures = Measures(margins: 2 * room.margin(text), highestBox: room.highestBox(text, under: 0) ?? .infinity)
    known[asked] = measures
    return measures
  }
}

/// The newest, and one from before.
private struct Untold {
  private(set) var first: Measured?
  private(set) var second: Measured?

  var isEmpty: Bool { first == nil }

  mutating func add(_ measured: Measured) {
    if first == nil { first = measured } else { second = measured }
  }

  mutating func removeFirst() -> Measured? {
    defer { (first, second) = (second, nil) }
    return first
  }
}

private struct Phone {
  let low: CGFloat
  var isOnItsSide: Bool
  var isLarger = false
  var hasKeyboard = true
  var isWriting = true
  var draft: Draft
  /// On its way to the Mac.
  var sent: Draft?
  var words: Words?
  /// The reason that was drawn is gone, and the view has yet to see it.
  var isReasonGone = false

  /// What SwiftUI measured and has yet to tell: the newest, and one it still has from before.
  var boxes = Untold()
  var wholes = Untold()
  var drawnBox: Measured?
  var drawnWhole: Measured?
  var mayLook = true

  var refusalsLeft = 2
  /// Heights SwiftUI may still drop.
  var lossesLeft = 3
  /// Dropped since the reason that is there came.
  var losses = 0
  var mayType = true
  var mayTurn = true
  var mayGrow = true
  var mayPutAway = true
  var mayBringBack = true
  /// Something happened to the reason that is there after which it may be away over the keyboard.
  var isExcused = false
  var timesDown = 0
}

@MainActor
extension Phone {
  fileprivate var room: WritingRoom? {
    guard isOnItsSide else { return nil }
    return WritingRoom(height: hasKeyboard ? low : low + 160, hasKeyboard: hasKeyboard)
  }

  fileprivate var now: ReasonJudgement.Now {
    ReasonJudgement.Now(
      room: room, reason: words?.notice, draft: draft.text, margins: Rooms.measures(room, isLarger).margins,
      isWriting: isWriting)
  }

  /// No reason is there and none can come any more.
  fileprivate var isOver: Bool { words == nil && sent == nil && refusalsLeft == 0 }

  /// Whether to look closer at a step. A copy of the state for each one that can't happen takes most of the time.
  fileprivate func may(_ step: Step) -> Bool {
    switch step {
    case .boxIsTold: !boxes.isEmpty
    case .reasonIsTold: !wholes.isEmpty
    case .boxIsLost: lossesLeft > 0 && !boxes.isEmpty
    case .reasonIsLost: lossesLeft > 0 && !wholes.isEmpty
    case .look: mayLook
    case .refusedWithFew, .refusedWithMany: sent != nil && !mayLook
    case .askedAgain: isAtRest
    default: mayHappen(step)
    }
  }

  private func mayHappen(_ step: Step) -> Bool {
    switch step {
    case .keyboardIsGone: hasKeyboard && !isWriting
    case .sent: refusalsLeft > 0 && sent == nil
    case .refusedAtOnce: refusalsLeft > 0 && !mayLook && words != nil
    case .letter: mayType && isWriting && sent == nil
    case .turned: mayTurn
    case .larger: mayGrow
    case .putAway: mayPutAway && isWriting
    default: mayBringBack && !hasKeyboard
    }
  }

  /// Everything SwiftUI measured is told and looked at.
  fileprivate var isAtRest: Bool { boxes.isEmpty && wholes.isEmpty && !mayLook }

  fileprivate mutating func takesTheReasonAway() {
    if words != nil { isReasonGone = true }
    words = nil
  }

  fileprivate mutating func comes(back words: Words) {
    self.words = words
    isExcused = false
    timesDown = 0
    losses = 0
    mayLook = true
  }

  fileprivate mutating func loses() {
    lossesLeft -= 1
    losses += 1
  }

  fileprivate func pack(into packed: inout Packed, _ asking: ReasonJudgement.Asking) {
    packed.add(true)
    packed.add(low == 100)
    packed.add(isOnItsSide)
    packed.add(isLarger)
    packed.add(hasKeyboard)
    packed.add(isWriting)
    packed.add(isReasonGone)
    packed.add(mayLook)
    packed.add(isExcused)
    packed.add(mayType)
    packed.add(mayTurn)
    packed.add(mayGrow)
    packed.add(mayPutAway)
    packed.add(mayBringBack)
    packed.add(draft.number, 3)
    packed.add(sent.map { 1 + $0.number } ?? 0, 4)
    packed.add(words?.rawValue ?? 0, 2)
    packed.add(refusalsLeft, 2)
    packed.add(lossesLeft, 2)
    packed.add(losses, 2)
    packed.add(min(timesDown, 2), 2)
    Self.pack(boxes.first, into: &packed, asking)
    Self.pack(boxes.second, into: &packed, asking)
    Self.pack(wholes.first, into: &packed, asking)
    Self.pack(wholes.second, into: &packed, asking)
    Self.pack(drawnBox, into: &packed, asking)
    Self.pack(drawnWhole, into: &packed, asking)
    packed.add(drawnBox?.asking.again == asking.again)
    packed.add(drawnWhole?.asking.again == asking.again)
  }

  private static func pack(_ measured: Measured?, into packed: inout Packed, _ asking: ReasonJudgement.Asking) {
    packed.add(measured != nil)
    measured?.pack(into: &packed, asking)
  }

  fileprivate mutating func isDrawn(_ asking: ReasonJudgement.Asking) {
    let highest = Rooms.measures(room, isLarger).highestBox
    let box = Measured(draft: words == nil ? nil : draft, asking: asking, height: min(draft.height(isLarger), highest))
    if box != drawnBox {
      drawnBox = box
      boxes.add(box)
    }
    let whole = words.map { Measured(words: $0, asking: asking, height: $0.height(isLarger)) }
    if whole != drawnWhole {
      drawnWhole = whole
      if let whole { wholes.add(whole) }
    }
  }
}

/// A state in as few bits as tell it from every other one. What was measured for a reason that is gone never counts
/// again, so all of that is one and the same.
private struct Packed {
  private(set) var first: UInt64 = 0
  private(set) var second: UInt64 = 0
  private var firstBits = 0
  private var secondBits = 0

  mutating func add(_ value: Int, _ width: Int) {
    precondition(value >= 0 && value < 1 << width, "too large for its bits")
    if firstBits + width <= 64 {
      first = first << UInt64(width) | UInt64(value)
      firstBits += width
    } else {
      precondition(secondBits + width <= 64, "more bits than there are")
      second = second << UInt64(width) | UInt64(value)
      secondBits += width
    }
  }

  mutating func add(_ value: Bool) { add(value ? 1 : 0, 1) }
}

/// The states there were. A Set takes ten times as long in a build that isn't optimized.
@MainActor
private final class Seen {
  private var places: UnsafeMutablePointer<UInt64>
  private var size = 1 << 20
  private var count = 0

  init() {
    places = .allocate(capacity: 2 * size)
    places.initialize(repeating: 0, count: 2 * size)
  }

  nonisolated deinit { MainActor.assumeIsolated { places.deallocate() } }

  /// False when it was there before.
  func takes(_ packed: Packed) -> Bool {
    if count * 10 > size * 7 { grows() }
    precondition(packed.first != 0 || packed.second != 0, "an empty place is all zeros")
    let isNew = puts(packed.first, packed.second)
    if isNew { count += 1 }
    return isNew
  }

  private func puts(_ first: UInt64, _ second: UInt64) -> Bool {
    var hash = (first ^ (second &* 0x9E37_79B9_7F4A_7C15)) &* 0xBF58_476D_1CE4_E5B9
    hash ^= hash >> 32
    var place = Int(truncatingIfNeeded: hash) & (size - 1)
    while true {
      let (one, other) = (places[2 * place], places[2 * place + 1])
      if one == 0, other == 0 {
        places[2 * place] = first
        places[2 * place + 1] = second
        return true
      }
      if one == first, other == second { return false }
      place = (place + 1) & (size - 1)
    }
  }

  private func grows() {
    let (old, oldSize) = (places, size)
    size *= 2
    places = .allocate(capacity: 2 * size)
    places.initialize(repeating: 0, count: 2 * size)
    var place = 0
    while place < oldSize {
      if old[2 * place] != 0 || old[2 * place + 1] != 0 { _ = puts(old[2 * place], old[2 * place + 1]) }
      place += 1
    }
    old.deallocate()
  }
}

private enum Step: UInt8, CaseIterable {
  case boxIsTold, reasonIsTold, look, boxIsLost, reasonIsLost, askedAgain, keyboardIsGone
  case sent, refusedWithFew, refusedWithMany, refusedAtOnce, letter, turned, larger, putAway, broughtBack

  /// The view looks after each height it is told and after each change on the screen.
  var isFollowedByALook: Bool {
    switch self {
    case .boxIsTold, .reasonIsTold, .look: true
    default: false
    }
  }

  static func start(low: CGFloat, isOnItsSide: Bool, lines: Int) -> UInt8 {
    100 + (low == 100 ? 20 : 0) + (isOnItsSide ? 10 : 0) + UInt8(lines)
  }

  static func name(_ number: UInt8) -> String {
    if let step = Self(rawValue: number) { return "\(step)" }
    let start = number - 100
    return "\(start >= 20 ? 100 : 66) points \(start % 20 >= 10 ? "on its side" : "upright") with \(start % 10) lines"
  }
}

/// Each height that is measured, by a number of its own.
@MainActor
private enum Heights {
  private static var numbers = [UInt8](repeating: 0, count: 256)
  private static var count = 0

  static func number(_ height: CGFloat) -> Int {
    let points = Int(height)
    if numbers[points] == 0 {
      precondition(CGFloat(points) == height, "\(height) isn't a whole number")
      count += 1
      numbers[points] = UInt8(count)
    }
    return Int(numbers[points]) - 1
  }
}

@MainActor
private final class ReasonExplorer {
  static let fewest = 15_900_000
  /// More than there are, so that a change here that makes them countless ends with words.
  static let most = 40_000_000

  nonisolated deinit {}

  private struct State {
    var phone: Phone
    var judgement = ReasonJudgement()

    @MainActor var packed: Packed {
      var packed = Packed()
      phone.pack(into: &packed, judgement.asking)
      if let box = judgement.box, box.asking.reason == judgement.asking.reason {
        packed.add(1 + Draft.number(box.draft), 4)
        packed.add(Heights.number(box.height), 4)
      } else {
        packed.add(0, 8)
      }
      if let whole = judgement.whole, whole.asking.reason == judgement.asking.reason {
        packed.add(1 + Words.number(whole.reason), 2)
        packed.add(Heights.number(whole.height), 4)
      } else {
        packed.add(0, 6)
      }
      packed.add(Words.number(judgement.told), 2)
      packed.add(judgement.asking.again, 2)
      packed.add(judgement.look.map { 1 + Words.number($0.now.reason) } ?? 0, 2)
      packed.add(judgement.look?.asking == judgement.asking)
      packed.add(judgement.missesAHeight)
      return packed
    }
  }

  private(set) var states = 0
  private(set) var judgedInABoxAsHighAsBefore = 0
  private(set) var broken: [String: (count: Int, example: Int)] = [:]
  private let seen = Seen()
  private var waiting: [(state: State, number: Int)] = []
  /// Of each state the one before it, and the step from there.
  private var before: [Int32] = []
  private var steps: [UInt8] = []

  /// Every step from the first one to the state with this number.
  func way(to number: Int) -> String {
    var names: [String] = []
    var number = number
    while number >= 0 {
      names.append(Step.name(steps[number]))
      number = Int(before[number])
    }
    return names.reversed().joined(separator: ", ")
  }

  func explore() async {
    for low in [CGFloat(66), 100] {
      for isOnItsSide in [true, false] {
        for lines in [1, 2, 4] {
          let phone = Phone(low: low, isOnItsSide: isOnItsSide, draft: Draft(lines: lines))
          goes(State(phone: phone), Step.start(low: low, isOnItsSide: isOnItsSide, lines: lines), from: -1)
        }
      }
    }
    while let (state, number) = waiting.popLast(), states < Self.most {
      walks(from: state, number)
      if states.isMultiple(of: 4_096) { await Task.yield() }
    }
  }

  private func goes(_ state: State, _ step: UInt8, from last: Int, _ broken: [String] = []) {
    var state = state
    state.phone.isDrawn(state.judgement.asking)
    let isNew = seen.takes(state.packed)
    guard isNew || !broken.isEmpty else { return }
    let number = steps.count
    before.append(Int32(last))
    steps.append(step)
    for rule in broken { breaks(rule, number) }
    guard isNew else { return }
    states += 1
    checks(state, number)
    if !state.phone.isOver { waiting.append((state, number)) }
  }

  private func breaks(_ rule: String, _ number: Int) {
    guard let (count, example) = broken[rule] else {
      broken[rule] = (count: 1, example: number)
      return
    }
    let isShorter = count < 1_000 && length(ofTheWayTo: number) < length(ofTheWayTo: example)
    broken[rule] = (count: count + 1, example: isShorter ? number : example)
  }

  private func length(ofTheWayTo number: Int) -> Int {
    var (length, number) = (0, number)
    while number >= 0 { (length, number) = (length + 1, Int(before[number])) }
    return length
  }

  // MARK: What must hold

  private func checks(_ state: State, _ way: Int) {
    let (phone, judgement) = (state.phone, state.judgement)
    guard let words = phone.words, phone.isOnItsSide, phone.hasKeyboard, phone.isWriting else { return }
    let isAway = judgement.isAway(phone.now)
    if isAway, judgement.untold(phone.now) != words.notice { breaks("away and not told on Send", way) }
    if judgement.missesAHeight, belongTogether(state) { breaks("it asks for heights that are known", way) }
    if !isAway, !belongTogether(state) { breaks("it stands by measures that don't belong together", way) }
    if judgement.asking.again > 2 { breaks("it asks more than twice", way) }
    guard phone.isAtRest, !judgement.missesAHeight else { return }
    if judgement.told != words.notice, phone.losses <= 2 { breaks("everything is known and it isn't judged", way) }
    if isAway, judgement.told != nil, !phone.isExcused { breaks("it is away and the keyboard stays", way) }
  }

  private func belongTogether(_ state: State) -> Bool {
    guard let box = state.judgement.box, let whole = state.judgement.whole else { return false }
    return box.draft == state.phone.draft.text && whole.reason == state.phone.words?.notice
      && [box.asking.reason, whole.asking.reason].allSatisfy { $0 == state.judgement.asking.reason }
  }

  /// The view looks after each measure it is told and after each change on the screen.
  private func looks(_ state: inout State) -> [String] {
    var broken: [String] = []
    let now = state.phone.now
    let before = state.judgement.told
    let goesDown = state.judgement.looks(now)
    guard now.isOverTheKeyboard, let reason = now.reason else {
      if goesDown { broken.append("the keyboard goes down where there is none") }
      return broken
    }
    if let told = state.judgement.told, told != before, now.isWriting {
      if !belongTogether(state) { broken.append("it is judged by measures that don't belong together") }
      let needed = (state.judgement.whole?.height ?? 0) + (state.judgement.box?.height ?? 0) + now.margins
      if goesDown != (needed > now.room?.height ?? 0) { broken.append("it is judged wrongly") }
      if state.phone.draft.lines == 1, told == reason { judgedInABoxAsHighAsBefore += 1 }
    }
    guard goesDown else { return broken }
    state.phone.timesDown += 1
    state.phone.isWriting = false
    if state.phone.timesDown > 1 { broken.append("the keyboard goes down twice for one reason") }
    return broken
  }

  // MARK: What can happen

  private func walks(from state: State, _ number: Int) {
    for step in Step.allCases {
      guard state.phone.may(step) else { continue }
      var state = state
      guard isPossible(step, &state) else { continue }
      let broken = step.isFollowedByALook ? looks(&state) : []
      goes(state, step.rawValue, from: number, broken)
    }
  }

  private func isPossible(_ step: Step, _ state: inout State) -> Bool {
    switch step {
    case .boxIsTold: boxIsTold(&state)
    case .reasonIsTold: reasonIsTold(&state)
    case .look: looksAgain(&state)
    case .boxIsLost: boxIsLost(&state)
    case .reasonIsLost: reasonIsLost(&state)
    case .askedAgain: isAskedAgain(&state)
    case .keyboardIsGone: keyboardIsGone(&state)
    case .sent: isSent(&state)
    case .refusedWithFew: isRefused(&state, .few)
    case .refusedWithMany: isRefused(&state, .many)
    case .refusedAtOnce: isRefusedAtOnce(&state)
    default: happens(step, &state)
    }
  }

  private func happens(_ step: Step, _ state: inout State) -> Bool {
    switch step {
    case .letter: types(&state)
    case .turned: turns(&state)
    case .larger: grows(&state)
    case .putAway: putsAway(&state)
    default: bringsBack(&state)
    }
  }

  private func isRefused(_ state: inout State, _ words: Words) -> Bool {
    guard let draft = state.phone.sent, !state.phone.mayLook else { return false }
    state.phone.sent = nil
    state.phone.draft = draft
    state.phone.comes(back: words)
    return true
  }

  private func boxIsTold(_ state: inout State) -> Bool {
    guard let box = state.phone.boxes.removeFirst() else { return false }
    state.judgement.measured(ReasonJudgement.Box(draft: box.draft?.text, asking: box.asking, height: box.height))
    return true
  }

  private func reasonIsTold(_ state: inout State) -> Bool {
    guard let whole = state.phone.wholes.removeFirst() else { return false }
    state.judgement.measured(
      ReasonJudgement.Whole(reason: whole.words?.notice, asking: whole.asking, height: whole.height))
    return true
  }

  private func boxIsLost(_ state: inout State) -> Bool {
    guard state.phone.lossesLeft > 0, !state.phone.boxes.isEmpty else { return false }
    _ = state.phone.boxes.removeFirst()
    state.phone.loses()
    return true
  }

  private func reasonIsLost(_ state: inout State) -> Bool {
    guard state.phone.lossesLeft > 0, !state.phone.wholes.isEmpty else { return false }
    _ = state.phone.wholes.removeFirst()
    state.phone.loses()
    return true
  }

  /// The main loop passes only when SwiftUI has told and looked, or dropped, what it laid out.
  private func isAskedAgain(_ state: inout State) -> Bool {
    guard state.phone.isAtRest, state.judgement.missesAHeight else { return false }
    state.judgement.asksAgain()
    state.phone.mayLook = true
    return true
  }

  private func looksAgain(_ state: inout State) -> Bool {
    guard state.phone.mayLook else { return false }
    state.phone.mayLook = false
    if state.phone.isReasonGone { state.judgement.forgetsTheReason() }
    state.phone.isReasonGone = false
    return true
  }

  private func keyboardIsGone(_ state: inout State) -> Bool {
    guard state.phone.hasKeyboard, !state.phone.isWriting else { return false }
    state.phone.hasKeyboard = false
    state.phone.mayLook = true
    return true
  }

  private func isSent(_ state: inout State) -> Bool {
    guard state.phone.refusalsLeft > 0, state.phone.sent == nil else { return false }
    state.phone.refusalsLeft -= 1
    state.phone.sent = state.phone.draft
    state.phone.draft = .empty
    state.phone.takesTheReasonAway()
    state.phone.mayLook = true
    return true
  }

  /// The app itself says no to a tap on Send, and the draft stays where it is.
  private func isRefusedAtOnce(_ state: inout State) -> Bool {
    guard state.phone.refusalsLeft > 0, !state.phone.mayLook, let words = state.phone.words else { return false }
    state.phone.refusalsLeft -= 1
    state.phone.comes(back: words == .few ? .many : .few)
    return true
  }

  private func types(_ state: inout State) -> Bool {
    guard state.phone.mayType, state.phone.isWriting, state.phone.sent == nil else { return false }
    state.phone.mayType = false
    state.phone.draft.hasALetterMore = true
    state.phone.takesTheReasonAway()
    state.phone.mayLook = true
    return true
  }

  private func turns(_ state: inout State) -> Bool {
    guard state.phone.mayTurn else { return false }
    state.phone.mayTurn = false
    state.phone.isOnItsSide.toggle()
    state.phone.isExcused = true
    state.phone.mayLook = true
    return true
  }

  private func grows(_ state: inout State) -> Bool {
    guard state.phone.mayGrow else { return false }
    state.phone.mayGrow = false
    state.phone.isLarger = true
    state.phone.isExcused = true
    state.phone.mayLook = true
    return true
  }

  private func putsAway(_ state: inout State) -> Bool {
    guard state.phone.mayPutAway, state.phone.isWriting else { return false }
    state.phone.mayPutAway = false
    state.phone.isWriting = false
    state.phone.mayLook = true
    return true
  }

  private func bringsBack(_ state: inout State) -> Bool {
    guard state.phone.mayBringBack, !state.phone.hasKeyboard else { return false }
    state.phone.mayBringBack = false
    (state.phone.hasKeyboard, state.phone.isWriting) = (true, true)
    state.phone.isExcused = true
    state.phone.mayLook = true
    return true
  }
}
