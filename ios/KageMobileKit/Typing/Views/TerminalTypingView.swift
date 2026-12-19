import UIKit

/// Takes the keyboard for the terminal under it. Touches go through it.
final class TerminalTypingView: UIView {
  static let repeatDelay = Duration.milliseconds(400)
  static let repeatInterval = Duration.milliseconds(40)
  static let longestWaitForText = Duration.milliseconds(100)
  /// The keyboard on the screen repeats a held Delete faster than this, and doesn't say that it is held.
  private static let longestPauseOfAHeldDelete: TimeInterval = 0.2

  /// Starts something typed into the session on screen. What was pressed keeps the one it was pressed for.
  var press: () -> TypingPress = { .nowhere }
  var pasteboardText: () -> String? = { UIPasteboard.general.string }
  /// Called on every pass of the main run loop while the terminal is on screen.
  var mainLoopPassed: () -> Void = {}
  var clock: any Clock<Duration>
  /// While this is off, a key is still handed on, once: it may ask for Face ID. Nothing typed before comes after it.
  var isTypingOn = false {
    didSet { if !isTypingOn, oldValue { stopTyping() } }
  }

  let composing = UILabel()
  var composed = "" {
    didSet {
      if composed.isEmpty { composedFor = nil }
      showComposed()
    }
  }
  var selection = NSRange(location: 0, length: 0)
  weak var inputDelegate: (any UITextInputDelegate)?
  lazy var tokenizer: any UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
  var markedTextStyle: [NSAttributedString.Key: Any]?

  var autocorrectionType = UITextAutocorrectionType.no
  var autocapitalizationType = UITextAutocapitalizationType.none
  var spellCheckingType = UITextSpellCheckingType.no
  var smartQuotesType = UITextSmartQuotesType.no
  var smartDashesType = UITextSmartDashesType.no
  var smartInsertDeleteType = UITextSmartInsertDeleteType.no
  var inlinePredictionType = UITextInlinePredictionType.no

  private var passes: MainLoopPasses?
  private var held: Set<UIKeyboardHIDUsage> = []
  private struct Press {
    var id = UUID()
    var key: HardwareKey
    /// Nil while the text system has still to write it.
    var typed: TypingInput?
    var session: TypingPress
    /// Nothing waits for its text any more. The text system may still write it.
    var isLate = false
  }

  /// What a text of the text system belongs to.
  private struct Written {
    var key: HardwareKey?
    var session: TypingPress
    /// The text system repeats a held key.
    var isRepeat = false
  }

  /// Presses not sent yet, in order: those that write, and the keys pressed after them.
  private var unsent: [Press] = []
  private var composedFor: TypingPress?
  /// The last key pressed in this view, until it is let go of for good: by a session that didn't take it, by a cover.
  private var lastPress: (number: Int, press: Press)?
  private var watch: KeyPressWatch?
  private var lastDelete: (time: TimeInterval, presses: Int?)?
  private var textWaits: [UUID: Task<Void, Never>] = [:]
  private var repeating: (usage: UIKeyboardHIDUsage, task: Task<Void, Never>)?

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
    super.init(frame: .zero)
    isAccessibilityElement = false
    focusEffect = nil
    composing.font = .preferredFont(forTextStyle: .body)
    composing.adjustsFontForContentSizeCategory = true
    composing.backgroundColor = .secondarySystemBackground
    composing.isHidden = true
    addSubview(composing)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  nonisolated deinit {}

  override var canBecomeFirstResponder: Bool { true }
  /// On an iPad with a keyboard the focus system takes the keyboard back from a view that can't have the focus.
  override var canBecomeFocused: Bool { isFirstResponder }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

  override func resignFirstResponder() -> Bool {
    stopTyping()
    return super.resignFirstResponder()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { stopTyping() }
    watch = window.map(KeyPressWatch.on)
    passes = window == nil ? nil : MainLoopPasses { [weak self] in self?.mainLoopPassed() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let size = composing.sizeThatFits(bounds.size)
    let width = min(size.width, bounds.width)
    composing.frame = CGRect(x: 0, y: bounds.maxY - size.height, width: width, height: size.height)
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { press in
      press.key.map { !pressed(withShift(HardwareKey($0)), hasTextSystem: inputDelegate != nil) } ?? true
    }
    if !rest.isEmpty { super.pressesBegan(rest, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { $0.key.map { !released(HardwareKey($0)) } ?? true }
    if !rest.isEmpty { super.pressesEnded(rest, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let rest = presses.filter { $0.key.map { !released(HardwareKey($0)) } ?? true }
    if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    action == #selector(paste(_:)) || super.canPerformAction(action, withSender: sender)
  }

  override func paste(_ sender: Any?) {
    guard let text = pasteboardText(), !text.isEmpty else { return }
    send(.paste(text, pressesReturn: false), to: press())
  }

  /// Returns whether the key was sent, or what it writes; otherwise the text system has it. UIKit gives none to
  /// whatever has the keyboard while a menu is still closing, and drops what is typed.
  func pressed(_ key: HardwareKey, hasTextSystem: Bool = true) -> Bool {
    stopRepeating()
    let terminalKey = TerminalKey(key)
    let written = hasTextSystem ? nil : TerminalKey(key, writing: key.characters)
    let typed = composed.isEmpty ? terminalKey ?? written : nil
    let press = Press(key: key, typed: typed.map(TypingInput.key), session: press())
    if key.repeats, let watch { lastPress = (watch.presses, press) }
    guard typed != nil || key.text != nil else { return false }
    unsent.append(press)
    let isTaken = sendKeys()
    waitForText(for: press)
    guard typed != nil else { return false }
    held.insert(key.usage)
    if terminalKey != nil, isTaken { repeating = (key.usage, repeatedly(press)) }
    return true
  }

  /// Its session is no longer on screen.
  func leave() {
    press = { .nowhere }
    isTypingOn = false
    _ = resignFirstResponder()
  }

  func released(_ key: HardwareKey) -> Bool {
    if repeating?.usage == key.usage { stopRepeating() }
    return held.remove(key.usage) != nil
  }

  /// Called with what the text system has written. A text that completes an accent or an input method's is no key's.
  func write(_ text: String) {
    let (pressed, composer) = (takePress(for: text), composedFor)
    let key = composed.isEmpty ? pressed.key.flatMap { TerminalKey($0, writing: text) } : nil
    composed = ""
    send(
      key.map(TypingInput.key) ?? .typed(text), to: composer ?? pressed.session,
      isRepeat: composer == nil && pressed.isRepeat)
    sendKeys()
  }

  func compose(_ text: String) {
    let session = text.isEmpty ? nil : takePress(for: text).session
    composed = text
    composedFor = composedFor ?? session
    sendKeys()
  }

  func writeComposed() {
    let (text, composer) = (composed, composedFor ?? press())
    composed = ""
    send(.typed(text), to: composer)
  }

  func writeDelete() {
    let (now, pressed) = (CACurrentMediaTime(), lastSession)
    let isHeld = lastDelete.map { $0.presses == watch?.presses && now - $0.time < Self.longestPauseOfAHeldDelete }
    lastDelete = (now, watch?.presses)
    send(.key(TerminalKey(.delete)), to: pressed.session, isRepeat: pressed.isRepeat || isHeld == true)
  }

  /// UIKit may still write a held key once when the next one is already pressed.
  func isLateRepeat(_ text: String) -> Bool {
    guard composed.isEmpty, let watch, watch.lastMayWrite(), text == watch.textBeforeLast else { return false }
    let next = unsent.first { !$0.isLate }
    return text != next?.key.text ?? watch.textOfLast && !unsent.contains { $0.isLate && $0.key.text == text }
  }

  /// The press that the text system's text is for, taken from those that wait: the one that writes it, or else, with an
  /// input method, the next. The text system writes in order, so what it left out before it never comes.
  private func takePress(for text: String) -> Written {
    let place = unsent.firstIndex { $0.typed == nil && $0.key.text == text } ?? unsent.firstIndex { !$0.isLate }
    guard let place else { return lastSession }
    let press = unsent[place]
    let keysBefore = unsent[..<place].filter { $0.typed != nil }
    unsent.removeFirst(place + 1)
    keysBefore.forEach { send($0.typed, to: $0.session) }
    return Written(key: press.key, session: press.session)
  }

  /// Where a text goes that no press waits for: to what was on screen when the last key was pressed, or nowhere if that
  /// wasn't here.
  private var lastSession: Written {
    if let next = unsent.first(where: { !$0.isLate }) { return Written(session: next.session) }
    guard let watch, watch.lastMayWrite() else { return Written(session: press()) }
    guard let lastPress, lastPress.number == watch.presses else { return Written(session: .nowhere) }
    return Written(key: lastPress.press.key, session: lastPress.press.session, isRepeat: true)
  }

  /// Returns whether the session took it.
  @discardableResult
  private func send(_ typed: TypingInput?, to session: TypingPress, isRepeat: Bool = false) -> Bool {
    guard let typed else { return true }
    guard !session.write(typed, isRepeat) else { return true }
    stopRepeating()
    lastPress = nil
    return false
  }

  /// Sends the keys that no text is missing before: Return must not overtake a "2". Returns whether each was taken.
  @discardableResult
  private func sendKeys() -> Bool {
    var isTaken = true
    while let place = unsent.firstIndex(where: { !$0.isLate }), unsent[place].typed != nil {
      let press = unsent.remove(at: place)
      isTaken = send(press.typed, to: press.session) && isTaken
    }
    return isTaken
  }

  var isWaitingForText: Bool { unsent.contains { !$0.isLate } }

  private func waitForText(for press: Press) {
    let id = press.id
    guard unsent.contains(where: { $0.id == id }) else { return }
    textWaits[id] = Task { [weak self, clock] in
      let isOver = (try? await clock.sleep(for: Self.longestWaitForText)) != nil
      guard let self else { return }
      textWaits[id] = nil
      if isOver { stopWaiting(for: id) }
    }
  }

  private func stopWaiting(for id: UUID) {
    guard let place = unsent.firstIndex(where: { $0.id == id }),
      unsent[place].typed != nil || !unsent[(place + 1)...].contains(where: { $0.typed != nil })
    else { return }
    for earlier in unsent.indices.prefix(through: place) where unsent[earlier].typed == nil {
      unsent[earlier].isLate = true
    }
    sendKeys()
  }

  private func withShift(_ key: HardwareKey) -> HardwareKey {
    var key = key
    key.shifted = watch?.shifted(key)
    return key
  }

  private func repeatedly(_ press: Press) -> Task<Void, Never> {
    Task { [weak self, clock] in
      var pause = Self.repeatDelay
      while (try? await clock.sleep(for: pause)) != nil, let self {
        send(press.typed, to: press.session, isRepeat: true)
        pause = Self.repeatInterval
      }
    }
  }

  private func stopRepeating() {
    repeating?.task.cancel()
    repeating = nil
  }

  private func stopTyping() {
    stopRepeating()
    lastPress = nil
    textWaits.values.forEach { $0.cancel() }
    textWaits = [:]
    unsent = []
    guard !composed.isEmpty else { return }
    inputDelegate?.textWillChange(self)
    composed = ""
    inputDelegate?.textDidChange(self)
  }

  private func showComposed() {
    composing.isHidden = composed.isEmpty
    composing.attributedText = NSAttributedString(
      string: composed, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue])
    setNeedsLayout()
  }
}
