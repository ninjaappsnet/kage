import AppKit
import Clocks
import ConcurrencyExtras
import Foundation
import ObjectiveC
import SwiftUI
import Testing

@testable import supacode

/// An explorer and its preview over a source, wired the way the panel wires
/// them, with the files it asked to open in a tab.
@MainActor
final class FilePreviewBench {
  let source: any FileSystemSource
  let clock = TestClock()
  let model: FileExplorerModel
  let preview: FilePreview
  let browser: FileExplorerBrowser
  private let opened = LockIsolated<[URL]>([])

  var openedInTabs: [String] { opened.value.map(\.lastPathComponent) }
  var shown: String? { preview.fileURL?.lastPathComponent }
  var selected: String? { model.selectedURL?.lastPathComponent }
  var rows: [String] { model.rows.map(\.node.name) }

  nonisolated deinit {}

  init(source: any FileSystemSource, root: URL, canOpenTabs: Bool = true) {
    self.source = source
    let opened = opened
    preview = FilePreview(source: source, clock: clock) { url in
      guard canOpenTabs else { return false }
      opened.withValue { $0.append(url) }
      return true
    }
    model = FileExplorerModel(rootURL: root, source: source)
    browser = FileExplorerBrowser(model: model, preview: preview)
  }

  static let root = URL(filePath: "/repo", directoryHint: .isDirectory)

  /// `sub` (holding `deeper` and `inner.txt`), `.env`, `a.txt`, `b.txt`.
  static func tree() -> InMemoryFileSystemSource {
    let source = InMemoryFileSystemSource()
    source.addFile("/repo/a.txt", "a")
    source.addFile("/repo/b.txt", "b")
    source.addFile("/repo/.env", "SECRET=1")
    source.addFile("/repo/sub/inner.txt", "inner")
    source.addFile("/repo/sub/deeper/leaf.txt", "leaf")
    return source
  }

  static func loaded(_ source: InMemoryFileSystemSource = tree(), canOpenTabs: Bool = true) async -> FilePreviewBench {
    let bench = FilePreviewBench(source: source, root: root, canOpenTabs: canOpenTabs)
    await bench.model.reload()
    return bench
  }

  func node(_ name: String) throws -> FileExplorerNode {
    try #require(model.rows.first { $0.node.name == name }?.node, "no row \(name) in \(rows)")
  }

  func click(_ name: String, count: Int = 1) throws {
    browser.click(try node(name), clickCount: count)
  }

  func doubleClick(_ name: String) throws {
    try click(name, count: 1)
    try click(name, count: 2)
  }

  func expand(_ name: String) async throws {
    let node = try node(name)
    if !model.isExpanded(node.url) { await model.toggleExpansion(node) }
  }

  func settled() async -> Bool {
    await serveEventually(timeout: .seconds(60)) { @MainActor in self.preview.viewer.loadState != .loading }
  }

  func rest() async {
    await clock.advance(by: FilePreview.restDelay)
    await restEnded()
  }

  /// A sleep that starts only once the clock already stands at its end needs one
  /// more nudge.
  func restEnded() async {
    let start = ContinuousClock.now
    while preview.isResting, ContinuousClock.now - start < .seconds(60) {
      await clock.advance()
      await HostedView.nextRunLoopTurn()
    }
  }
}

/// Holds one hosted window at a time: every `HostedView` claims to be the key
/// window, and closing one moves SwiftUI's focus in the others.
struct KeyWindowTrait: TestTrait, TestScoping {
  @MainActor private static var isTaken = false
  @MainActor private static var waiting: [CheckedContinuation<Void, Never>] = []

  func provideScope(
    for test: Test, testCase: Test.Case?, performing function: @Sendable @concurrent () async throws -> Void
  ) async throws {
    await Self.take()
    do {
      try await function()
    } catch {
      await Self.handOn()
      throw error
    }
    await Self.handOn()
  }

  @MainActor private static func take() async {
    guard isTaken else {
      isTaken = true
      return
    }
    await withCheckedContinuation { waiting.append($0) }
  }

  @MainActor private static func handOn() {
    guard !waiting.isEmpty else {
      isTaken = false
      return
    }
    waiting.removeFirst().resume()
  }
}

extension Trait where Self == KeyWindowTrait {
  static var keyWindow: Self { Self() }
}

/// A view in a window off every screen, driven with real events.
@MainActor
final class HostedView {
  /// Behaves as the key window of an active app, which the test host isn't.
  private final class KeyWindow: NSWindow {
    nonisolated deinit {}

    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
  }

  /// SwiftUI drops a click that would activate an inactive app's window.
  private static func taking(_ view: some View, size: CGSize) -> some View {
    view.frame(width: size.width, height: size.height).allowsWindowActivationEvents(true)
  }

  let window: NSWindow

  nonisolated deinit {}

  init(_ view: some View, size: CGSize) {
    window = KeyWindow(
      contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Self.taking(view, size: size))
    window.orderBack(nil)
    layout()
  }

  func close() {
    window.orderOut(nil)
    window.contentView = nil
  }

  func layout() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func views<V: NSView>(_ type: V.Type) -> [V] {
    func all(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    return all(in: window.contentView ?? NSView()).compactMap { $0 as? V }
  }

  /// Waits for whole run loop turns: SwiftUI's gestures and focus move on in them.
  func eventually(_ condition: () -> Bool) async -> Bool {
    let start = ContinuousClock.now
    while !condition() {
      if ContinuousClock.now - start > .seconds(60) { return false }
      await Self.nextRunLoopTurn()
      layout()
    }
    return true
  }

  static func nextRunLoopTurn() async {
    await withCheckedContinuation { continuation in
      RunLoop.main.perform(inModes: [.common]) { continuation.resume() }
    }
  }

  func first<V: NSView>(_ type: V.Type) async throws -> V {
    let arrived = await eventually { !views(type).isEmpty }
    try #require(arrived, "no \(type) appeared")
    return try #require(views(type).first)
  }

  /// Runs `events` through the app's own queue, so `NSApp.currentEvent` is the
  /// event being handled, as it is for a real one.
  func send(_ events: [NSEvent]) {
    for event in events { NSApp.postEvent(event, atStart: false) }
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    layout()
  }

  func press(_ key: HostedKey, modifiers: NSEvent.ModifierFlags = []) throws {
    send(try [NSEvent.EventType.keyDown, .keyUp].map { try keyEvent($0, key, modifiers: modifiers) })
  }

  /// A key held down: pressed once, then repeated until it is let go.
  func hold(_ key: HostedKey, repeats: Int) throws {
    let held = try (1...repeats).map { _ in try keyEvent(.keyDown, key, isARepeat: true) }
    send(try [keyEvent(.keyDown, key)] + held + [keyEvent(.keyUp, key)])
  }

  func drag(from start: CGPoint, to end: CGPoint) throws {
    let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    send([
      try mouseEvent(.leftMouseDown, at: start, clickCount: 1),
      try mouseEvent(.leftMouseDragged, at: middle, clickCount: 1),
      try mouseEvent(.leftMouseDragged, at: end, clickCount: 1),
      try mouseEvent(.leftMouseUp, at: end, clickCount: 1),
    ])
  }

  /// Long enough for a click's or a key's consequences to have arrived.
  func settle() async {
    for _ in 0..<20 {
      await Self.nextRunLoopTurn()
      layout()
    }
  }

  func hasKeyboard(inside view: NSView) -> Bool {
    (window.firstResponder as? NSView)?.isDescendant(of: view) == true
  }

  /// Goes to the sheet while there is one, as the window server sends it.
  func keyEvent(
    _ type: NSEvent.EventType, _ key: HostedKey, modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false,
    to target: NSWindow? = nil
  ) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: modifiers.union(key.flags),
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: (target ?? window.attachedSheet ?? window).windowNumber, context: nil,
        characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: isARepeat,
        keyCode: key.code))
  }

  /// `point` is in the window's top-left coordinates, as a layout reads.
  func click(at point: CGPoint, count: Int = 1) throws {
    for number in 1...count {
      send(
        try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
          try mouseEvent(type, at: point, clickCount: number)
        })
    }
  }

  func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, clickCount: Int) throws -> NSEvent {
    let height = window.contentView?.bounds.height ?? 0
    return try #require(
      NSEvent.mouseEvent(
        with: type, location: CGPoint(x: point.x, y: height - point.y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1))
  }
}

/// Takes the keyboard and the mouse as a terminal does.
struct StandInTerminal: NSViewRepresentable {
  final class Surface: NSView {
    nonisolated deinit {}

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func keyDown(with event: NSEvent) {}
  }

  func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
  func updateNSView(_ view: Surface, context: Context) {}
}

/// Counts the glyphs AppKit lays out for one text, however often it starts over.
@MainActor
final class TextLayoutWork {
  private typealias SetLineFragment = @convention(c) (NSLayoutManager, Selector, NSRect, NSRange, NSRect) -> Void

  private(set) var glyphCount = 0
  private let method: Method
  private let original: IMP

  nonisolated deinit {}

  init(on text: String) {
    let selector = #selector(NSLayoutManager.setLineFragmentRect(_:forGlyphRange:usedRect:))
    let method = class_getInstanceMethod(NSLayoutManager.self, selector)!
    let original = method_getImplementation(method)
    self.method = method
    self.original = original
    let length = text.utf16.count
    let setLineFragment = unsafeBitCast(original, to: SetLineFragment.self)
    let counting: @convention(block) (NSLayoutManager, NSRect, NSRange, NSRect) -> Void = {
      [weak self] layout, rect, range, used in
      if layout.textStorage?.length == length { self?.glyphCount += range.length }
      setLineFragment(layout, selector, rect, range, used)
    }
    method_setImplementation(method, imp_implementationWithBlock(counting))
  }

  func stop() {
    method_setImplementation(method, original)
  }
}

/// Counts the edits made to the text storages that match.
@MainActor
final class TextEdits {
  private let observed = LockIsolated(0)
  private var observer: (any NSObjectProtocol)?

  var count: Int { observed.value }

  nonisolated deinit {}

  init(_ matches: @escaping @MainActor (NSTextStorage) -> Bool) {
    let observed = observed
    observer = NotificationCenter.default.addObserver(
      forName: NSTextStorage.didProcessEditingNotification, object: nil, queue: nil
    ) { notification in
      guard let storage = notification.object as? NSTextStorage else { return }
      nonisolated(unsafe) let edited = storage
      MainActor.assumeIsolated {
        if matches(edited) { observed.withValue { $0 += 1 } }
      }
    }
  }

  func stop() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }
}

enum HostedKey {
  case up, down, left, right, returnKey, escape
  case character(String)

  var code: UInt16 {
    switch self {
    case .up: 126
    case .down: 125
    case .left: 123
    case .right: 124
    case .returnKey: 36
    case .escape: 53
    case .character: 0
    }
  }

  var characters: String {
    switch self {
    case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
    case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
    case .left: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    case .right: String(UnicodeScalar(NSRightArrowFunctionKey)!)
    case .returnKey: "\r"
    case .escape: "\u{1b}"
    case .character(let text): text
    }
  }

  var flags: NSEvent.ModifierFlags {
    switch self {
    case .up, .down, .left, .right: [.function, .numericPad]
    default: []
    }
  }
}
