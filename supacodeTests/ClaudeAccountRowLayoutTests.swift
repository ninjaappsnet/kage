import AppKit
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct ClaudeAccountRowLayoutTests {
  @Test(arguments: AccountRowSample.all, SettingsPaneWidth.allCases)
  func theButtonsAreNeverCut(sample: AccountRowSample, pane: SettingsPaneWidth) async throws {
    let row = try await LaidOutAccountRow(sample, paneWidth: pane.points)

    let button = try #require(row.button)
    let alone = Self.sizeAlone(Button(sample.buttonTitle) {}.fixedSize())
    #expect(button.label == sample.buttonTitle)
    #expect(button.frame.width >= alone.width - 0.5, "\(button.frame.width) of \(alone.width) points")
    #expect(button.frame.height <= alone.height + 0.5, "\(button.frame.height) of \(alone.height) points")
    #expect(button.frame.maxX <= row.content.maxX + 0.5)

    guard !sample.account.isMain else {
      #expect(row.menu == nil)
      return
    }
    let menu = try #require(row.menu)
    let withRoom = try #require(try await LaidOutAccountRow(sample, paneWidth: 1_600).menu)
    #expect(menu.frame.width >= withRoom.frame.width - 0.5)
    #expect(menu.frame.height >= withRoom.frame.height - 0.5)
    #expect(menu.frame.minX >= button.frame.maxX)
    #expect(menu.frame.maxX <= row.content.maxX + 0.5)
  }

  @Test(arguments: AccountRowSample.all, SettingsPaneWidth.allCases)
  func aNameThatIsTooLongIsCutAtItsEnd(sample: AccountRowSample, pane: SettingsPaneWidth) async throws {
    let row = try await LaidOutAccountRow(sample, paneWidth: pane.points)

    let name = try #require(row.name)
    let button = try #require(row.button)
    #expect(name.frame.maxX <= button.frame.minX)
    #expect(row.field.lineBreakMode == .byTruncatingTail)
    #expect(row.field.isEditable)
    #expect(name.help?.contains("Rename") == true)
    #expect(name.help?.contains(sample.account.name) == true)

    guard sample.isDefault else { return }
    let mark = try #require(row.text("Default"))
    let alone = Self.sizeAlone(Text("Default").font(.caption).fixedSize())
    #expect(mark.frame.width >= alone.width - 0.5, "\(mark.frame.width) of \(alone.width) points")
    #expect(mark.frame.height <= alone.height + 0.5, "\(mark.frame.height) of \(alone.height) points")
    #expect(mark.frame.minX >= name.frame.maxX - 0.5)
    #expect(mark.frame.maxX <= button.frame.minX)
  }

  @Test(arguments: AccountRowSample.all, SettingsPaneWidth.allCases)
  func whatStandsBelowTheNameWrapsLeftOfTheButtons(
    sample: AccountRowSample, pane: SettingsPaneWidth
  ) async throws {
    let row = try await LaidOutAccountRow(sample, paneWidth: pane.points)
    let button = try #require(row.button)

    for line in row.lines {
      #expect(line.frame.minX >= row.content.minX - 0.5, "\(line.words) starts at \(line.frame.minX)")
      #expect(line.frame.maxX <= button.frame.minX, "\(line.words) reaches \(line.frame.maxX)")
    }
    let path = try #require(row.text(sample.shownPath))
    let pathFont = Font.caption.monospaced()
    #expect(path.frame.height >= Self.height(of: sample.shownPath, pathFont, at: path.frame.width) - 0.5)
    if sample.id != "long path" {
      let oneLine = Self.sizeAlone(Text(sample.shownPath).font(pathFont).fixedSize())
      #expect(path.frame.height <= oneLine.height + 0.5)
    }
    let status = try #require(row.lines.first { $0.words.contains(sample.statusWords) })
    #expect(status.frame.height >= Self.height(of: status.words, .caption, at: status.frame.width) - 0.5)
    #expect(row.lines.contains { $0.words.contains("Weekly 42% used") } == (sample.usage != nil))
  }

  @Test(arguments: AccountRowSample.all, SettingsPaneWidth.allCases)
  func aRowIsAsTallAsItsLines(sample: AccountRowSample, pane: SettingsPaneWidth) async throws {
    let row = try await LaidOutAccountRow(sample, paneWidth: pane.points)

    let name = try #require(row.name)
    let button = try #require(row.button)
    let path = try #require(row.text(sample.shownPath))
    #expect(abs(name.frame.minX - row.content.minX) <= 2, "the name starts at \(name.frame.minX)")
    #expect(abs(name.frame.midY - button.frame.midY) <= 0.5, "\(name.frame.midY) beside \(button.frame.midY)")
    #expect(path.frame.minY >= name.frame.maxY)
    #expect(path.frame.minY - name.frame.maxY <= 6, "\(path.frame.minY - name.frame.maxY) points above the path")

    var end = button.frame.minY
    for part in (row.lines + [name, button]).sorted(by: { $0.frame.minY < $1.frame.minY }) {
      #expect(part.frame.minY - end <= 6, "\(part.frame.minY - end) empty points above \(part.words)")
      end = max(end, part.frame.maxY)
    }
    #expect(button.frame.minY - row.content.minY <= 1)
    #expect(row.content.maxY - end <= 1, "\(row.content.maxY - end) empty points at the end")
  }

  @Test(arguments: AccountRowSample.all, SettingsPaneWidth.allCases)
  func onlyVoiceOverSaysTheWordName(sample: AccountRowSample, pane: SettingsPaneWidth) async throws {
    let row = try await LaidOutAccountRow(sample, paneWidth: pane.points)

    #expect(row.text("Name") == nil)
    #expect(row.name?.label == "Name")
  }

  private static func sizeAlone(_ view: some View) -> CGSize {
    NSHostingView(rootView: view).fittingSize
  }

  private static func height(of words: String, _ font: Font, at width: CGFloat) -> CGFloat {
    sizeAlone(Text(words).font(font).frame(width: width.rounded(.up)).fixedSize(horizontal: false, vertical: true))
      .height
  }
}

nonisolated enum SettingsPaneWidth: CaseIterable {
  case smallestWindow
  case windowAsItOpens

  var points: CGFloat {
    let sidebar: CGFloat = 220
    return switch self {
    case .smallestWindow: 750 - sidebar
    case .windowAsItOpens: 800 - sidebar
    }
  }
}

nonisolated struct AccountRowSample: Identifiable, CustomTestStringConvertible {
  let id: String
  let account: ClaudeAccount
  let status: ClaudeAuthStatusSample
  var isDefault = false
  var usage: ClaudeUsage?

  var testDescription: String { id }

  var buttonTitle: String { status == .loggedIn ? "Log Out" : "Log In…" }
  var shownPath: String { account.configDirectoryPath ?? "~/.claude" }
  var statusWords: String { status.words }

  static let longName = String("A made-up account with a name that is sixty characters long, yes".prefix(60))

  static let all: [Self] =
    [true, false].flatMap { isMain in
      ["short", "long"].flatMap { length in
        ClaudeAuthStatusSample.allCases.map { status in
          Self(
            id: "\(isMain ? "main" : "other"), \(length) name, \(status)",
            account: account(isMain: isMain, name: length == "long" ? longName : isMain ? "Main" : "Work"),
            status: status)
        }
      }
    } + [
      Self(
        id: "long path",
        account: ClaudeAccount(
          id: "work", name: "Work",
          configDirectoryPath: "/made-up" + String(repeating: "/a-folder-with-a-long-name", count: 6)),
        status: .loggedOut),
      Self(id: "main, default", account: .main(), status: .loggedOut, isDefault: true),
      Self(
        id: "long name, default", account: account(isMain: false, name: longName), status: .loggedOut, isDefault: true),
      Self(
        id: "usage", account: account(isMain: false, name: "Work"), status: .loggedIn,
        usage: ClaudeUsage(
          fiveHour: .init(percentUsed: 7, resetsAt: nil), sevenDay: .init(percentUsed: 42, resetsAt: nil))),
    ]

  private static func account(isMain: Bool, name: String) -> ClaudeAccount {
    var account = isMain ? .main() : ClaudeAccount(id: "work", name: name, configDirectoryPath: "/made-up/work")
    account.name = name
    return account
  }
}

nonisolated enum ClaudeAuthStatusSample: CaseIterable {
  case loggedIn, loggedOut, expired, failed, expiringSoon

  private static let longEmail = "a.made.up.person.with.a.long.address@department.of.a.company.example.com"
  private static let longReason =
    "The made-up claude ended with an error and this is its long reason, which needs more than one line in the "
    + "narrowest Settings window there is and therefore has to wrap."

  var words: String {
    switch self {
    case .loggedIn: "me@example.com"
    case .loggedOut: "Not logged in"
    case .expired: "Login expired"
    case .failed: Self.longReason
    case .expiringSoon: Self.longEmail
    }
  }

  var entry: ClaudeAccountsFeature.StatusEntry {
    switch self {
    case .loggedIn:
      .loaded(ClaudeAuthStatus(loggedIn: true, email: "me@example.com", subscriptionType: "max"))
    case .loggedOut: .loaded(ClaudeAuthStatus(loggedIn: false))
    case .expired: .loaded(ClaudeAuthStatus(loggedIn: true, loginExpiresAt: .distantPast))
    case .failed: .failed(Self.longReason)
    case .expiringSoon:
      .loaded(
        ClaudeAuthStatus(
          loggedIn: true, email: Self.longEmail, subscriptionType: "max",
          loginExpiresAt: Date(timeIntervalSinceNow: 2 * 24 * 60 * 60)))
    }
  }
}

@MainActor
struct LaidOutAccountRow {
  struct Part {
    let role: NSAccessibility.Role?
    let label: String?
    let value: String?
    let help: String?
    let frame: CGRect

    var words: String { value ?? label ?? "" }
  }

  private static let accessibilityClient = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  private static let formMargin: CGFloat = 20
  private static let rowPadding: CGFloat = 10

  let content: CGRect
  let field: NSTextField
  private let parts: [Part]

  var button: Part? { parts.first { $0.role == .button } }
  var menu: Part? { parts.first { $0.role == .menuButton } }
  var name: Part? { parts.first { $0.role == .textField } }

  var lines: [Part] {
    parts.filter { $0.role == .staticText || $0.role == .progressIndicator || $0.role == .image }
      .filter { !["Default", "Name"].contains($0.words) }
  }

  func text(_ words: String) -> Part? {
    parts.first { $0.role == .staticText && $0.words == words }
  }

  init(_ sample: AccountRowSample, paneWidth: CGFloat) async throws {
    let form = Form {
      Section {
        ClaudeAccountRow(
          account: sample.account, status: sample.status.entry, usage: sample.usage, isDefault: sample.isDefault,
          onLogin: {}, onLogout: {}, onRename: { _ in }, onRemove: {})
      }
    }
    .formStyle(.grouped)
    let size = CGSize(width: paneWidth, height: 600)
    let host = NSHostingView(rootView: form.frame(width: size.width, height: size.height))
    let window = NSWindow(
      contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil }
    for _ in 0..<20 where Self.field(in: host)?.stringValue != sample.account.name {
      host.layoutSubtreeIfNeeded()
      await Task.yield()
    }
    host.layoutSubtreeIfNeeded()

    field = try #require(Self.field(in: host))
    try #require(field.stringValue == sample.account.name)
    let clientBefore = NSApp.accessibilityAttributeValue(Self.accessibilityClient)
    NSApp.accessibilitySetValue(true, forAttribute: Self.accessibilityClient)
    defer { NSApp.accessibilitySetValue(clientBefore ?? false, forAttribute: Self.accessibilityClient) }
    let section = try #require(Self.section(in: host))
    let box = Self.part(section, in: host).frame
    content = CGRect(
      x: Self.formMargin + Self.rowPadding, y: box.minY + Self.rowPadding,
      width: paneWidth - 2 * (Self.formMargin + Self.rowPadding), height: box.height - 2 * Self.rowPadding)
    parts = Self.children(section).map { Self.part($0, in: host) }
  }

  private static func field(in view: NSView) -> NSTextField? {
    if let field = view as? NSTextField { return field }
    return view.subviews.lazy.compactMap { Self.field(in: $0) }.first
  }

  private static func section(in item: AnyObject) -> AnyObject? {
    let below = children(item)
    if below.contains(where: { role($0) == .textField }) { return item }
    return below.lazy.compactMap { section(in: $0) }.first
  }

  private static func children(_ item: AnyObject) -> [AnyObject] {
    ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
  }

  private static func role(_ item: AnyObject) -> NSAccessibility.Role? {
    item.accessibilityRole?() ?? nil
  }

  private static func part(_ item: AnyObject, in host: NSView) -> Part {
    let onScreen = item.accessibilityFrame?() ?? .zero
    let reported = host.convert(host.window?.convertFromScreen(onScreen) ?? .zero, from: nil)
    let value: Any? = item.accessibilityValue?() ?? nil
    return Part(
      role: role(item),
      label: item.accessibilityLabel?() ?? nil,
      value: value as? String,
      help: item.accessibilityHelp?() ?? nil,
      frame: drawnFrame(ofMenu: item, in: host) ?? reported)
  }

  /// Where the menu button stands on screen. The frame its cell reports to accessibility is one point larger on every
  /// side in some runs, with the button itself unchanged.
  private static func drawnFrame(ofMenu item: AnyObject, in host: NSView) -> CGRect? {
    guard let button = (item as? NSPopUpButtonCell)?.controlView, let parent = button.superview else { return nil }
    return parent.convert(button.alignmentRect(forFrame: button.frame), to: host)
  }
}
