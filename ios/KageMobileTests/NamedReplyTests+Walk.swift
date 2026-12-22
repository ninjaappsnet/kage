import Foundation
import Testing

@testable import KageMobileKit

/// The whole app with a file open over one chat, a Claude whose conversation changes at the Mac at any moment, and a
/// gate that knows its session but not that it was rewound. The steps of formal/ios-named-reply/Reply.tla.
@MainActor
private final class ReplyingPhone: WalkedPhone {
  struct Bounds {
    var moves: Int
    var sends: Int
  }

  struct World: Hashable {
    var isThere = false
    var claude = NamedReplyTests.first
    var moves = 0
    var shown: String?
    var file: String?
    var isElsewhere = false
    var isTerminal = false
    var written = 0
    var said = 0
    var box = 0
    var hasNotice = false
    var phases: [String] = []
    var link = ""
    var running = 0
    var typed = 0
    var lost = 0
  }

  enum Event: Hashable {
    case arrives
    case claudeClears
    case claudeRewinds
    case chatCatchesUp
    case opensAFile
    case goesToAnotherFile
    case closesTheFile
    case opensTheTerminal
    case opensTheChat
    case looksElsewhere
    case comesBack
    case writes
    case sends
    case sendsAgain
    case tapsLate
    case macAccepts
    case macRefuses
    case gateAnswers
    case drops
    case leavesTheApp
  }

  private static let words = "that one"
  private static let conversations = [
    NamedReplyTests.first: (NamedReplyTests.rewound, NamedReplyTests.cleared),
    NamedReplyTests.rewound: ("s1:12:34:D", NamedReplyTests.cleared),
    NamedReplyTests.cleared: ("s2:56:78:E", "s3:90:12:F"),
  ]

  private let bounds: Bounds
  private let chat: ChatSendPhone
  private(set) var world = World()
  private var file: FilesFeature.NamedFile?
  private var overFile: [UUID: String] = [:]
  private var known: Set<UUID> = []

  init(_ bounds: Bounds) {
    self.bounds = bounds
    guard let chat = try? ChatSendPhone() else { fatalError("no phone") }
    self.chat = chat
  }

  nonisolated deinit {}

  private static func session(_ conversation: String?) -> Substring? { conversation?.prefix { $0 != ":" } }

  private var isInTheChat: Bool { !world.isElsewhere && !world.isTerminal }

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    var events: [Event] = []
    if world.moves < bounds.moves { events += [.claudeClears, .claudeRewinds] }
    if isInTheChat {
      if world.shown != world.claude { events.append(.chatCatchesUp) }
      if file == nil, world.shown != nil { events.append(.opensAFile) }
      if file != nil { events += [.goesToAnotherFile, .closesTheFile] }
      if world.written == 0 || world.box == 0 && world.written < bounds.sends { events.append(.writes) }
      if world.said < bounds.sends {
        if world.box > 0 { events += [.sends, .tapsLate] }
        if chat.messages.contains(where: \.phase.isOver) { events.append(.sendsAgain) }
      }
      events += [.opensTheTerminal, .looksElsewhere, .leavesTheApp]
    } else {
      events.append(world.isElsewhere ? .comesBack : .opensTheChat)
    }
    if chat.typing.connection?.stage == .opening { events += [.macAccepts, .macRefuses] }
    if chat.typing.connection?.stage == .open { events.append(.drops) }
    if chat.typing.runsInFlight > 0 { events.append(.gateAnswers) }
    return events
  }

  func take(_ event: Event) async -> String? {
    let before = world
    let top = file
    if event == .tapsLate, await aLateTapCounts() { return "a tap from what isn't on top counts" }
    await happens(event)
    await does(event)
    look()
    return broken(by: event, over: top, since: before)
  }

  /// What the Mac, Claude and the connection do.
  private func happens(_ event: Event) async {
    switch event {
    case .arrives:
      await chat.arrive(showing: page(world.claude))
      world.isThere = true
    case .claudeClears, .claudeRewinds:
      let next = Self.conversations[world.claude] ?? ("s1:12:34:G", "s4:1:2:H")
      world.claude = event == .claudeRewinds ? next.0 : next.1
      world.moves += 1
    case .chatCatchesUp: await chat.chat(.opened(page(world.claude)))
    case .macAccepts: await chat.acceptTyping()
    case .macRefuses: await chat.phone.after { chat.typing.refuse(KageSSHError.unreachable) }
    case .gateAnswers: await gateAnswers()
    case .drops:
      loseWhatRuns()
      await chat.phone.after { chat.typing.end() }
    default: break
    }
  }

  /// What the person does.
  private func does(_ event: Event) async {
    switch event {
    case .opensAFile: await openAFile()
    case .goesToAnotherFile: await goToAnotherFile()
    case .closesTheFile: await chat.phone.send(.projects(.named(.dismiss)))
    case .opensTheTerminal, .opensTheChat: await choose(event == .opensTheChat ? .chat : .terminal)
    case .looksElsewhere:
      await chat.open(ProjectsFeature.OpenTab(mac: chat.tab.mac, tab: MacSnapshot.secondTab))
    case .comesBack: await chat.open(chat.tab)
    case .writes:
      world.written += 1
      await chat.write(Self.words)
    case .sends: await chat.send(.sendTapped(chat.tab, over: file))
    case .sendsAgain:
      if let old = chat.messages.first(where: \.phase.isOver) {
        known.remove(old.id)
        await chat.send(.sendAgainTapped(old.id, over: file))
      }
    case .leavesTheApp: await leaveAndReturn()
    default: break
    }
  }

  private func aLateTapCounts() async -> Bool {
    let before = chat.state
    await chat.send(.sendTapped(chat.tab, over: file == nil ? closedFile : nil))
    return chat.state != before
  }

  /// One that was open over what the chat shows now, and has closed.
  private var closedFile: FilesFeature.NamedFile {
    .scripted("/tmp/other", on: chat.tab.mac, conversation: world.shown ?? NamedReplyTests.first)
  }

  private func page(_ conversation: String) -> DeviceChatPage {
    ChatPages.talk(1, conversation: conversation).page(1...1)
  }

  private func openAFile() async {
    let named = FilesFeature.NamedFile.scripted("/tmp/out", on: chat.tab.mac, conversation: world.shown ?? "none")
    await chat.phone.send(.projects(.namedFileTapped(named)))
  }

  private func goToAnotherFile() async {
    let isInside = chat.state.named?.path.isEmpty == false
    let next = FilesFeature.Place(path: "/tmp/out/a.png", name: "a.png", kind: .file)
    await chat.phone.send(.projects(.named(.presented(.pathChanged(isInside ? [] : [next])))))
  }

  private func choose(_ face: TabFace) async {
    await chat.phone.send(.projects(.macs(.element(id: chat.tab.mac, action: .faceChosen(face)))))
  }

  private func gateAnswers() async {
    guard let said = chat.typing.said.last?.message else { return }
    let fits = Self.session(said.conversation) == Self.session(world.claude)
    if fits { world.typed += Self.texts(in: said.text) }
    await chat.answer(fits ? .typedAndReturned : .notTyped(.otherConversation))
  }

  private func loseWhatRuns() {
    guard chat.typing.runsInFlight > 0, let said = chat.said.last else { return }
    world.lost += Self.texts(in: said)
  }

  /// What comes back to the box joins what was written there since.
  private static func texts(in box: String) -> Int { box.split(separator: "\n").count }

  private func leaveAndReturn() async {
    loseWhatRuns()
    await chat.phone.send(.scenePhaseChanged(.background))
    await chat.phone.after { chat.typing.end() }
    for mac in [chat.phone.studio, chat.phone.mini] { await chat.phone.after { chat.phone.view(mac).end() } }
    await chat.phone.send(.scenePhaseChanged(.active))
    await chat.phone.after { chat.phone.biometrics.succeed() }
    await chat.connectViews()
    await chat.chat(.opened(page(world.claude)))
  }

  private func look() {
    let mac = chat.state.macs[id: chat.tab.mac]
    let named = chat.state.named.flatMap { state -> FilesFeature.NamedFile? in
      guard let tab = state.tab, case .named(let session, let file) = state.source else { return nil }
      return FilesFeature.NamedFile(tab: tab, session: session, file: file)
    }
    file = named
    world.shown = mac?.chat.surroundings.place?.tab == chat.tab.tab ? mac?.chat.rows?.conversation : nil
    world.file = named?.file.conversation
    world.isElsewhere = chat.state.openTab != chat.tab
    world.isTerminal = !world.isElsewhere && mac?.face(of: chat.tab.tab) == .terminal
    world.said = chat.said.count
    world.box = Self.texts(in: chat.box)
    world.hasNotice = chat.notice != nil
    world.phases = chat.messages.map { "\($0.phase) \($0.conversation) \($0.over != nil) \(Self.texts(in: $0.text))" }
    world.link = chat.typing.connection.map { "\($0.stage) \($0.isToldToClose)" } ?? ""
    world.running = chat.typing.runsInFlight
  }

  private func broken(by event: Event, over top: FilesFeature.NamedFile?, since before: World) -> String? {
    if file != nil, !isInTheChat { return "the file stands over something else than its chat" }
    for message in chat.messages where !known.contains(message.id) {
      known.insert(message.id)
      guard event == .sends || event == .sendsAgain else { return "\(event) sends a message" }
      if let top {
        overFile[message.id] = top.file.conversation
        if before.shown != top.file.conversation { return "Face ID is asked for though the conversation is another" }
        if message.conversation != top.file.conversation { return "it names another conversation than the file's" }
      }
    }
    for said in chat.typing.said.dropFirst(before.said) {
      guard let conversation = overFile[said.message.id] else { continue }
      if said.message.conversation != conversation { return "it goes to another conversation than the file's" }
      if world.shown != conversation { return "it goes out though the chat shows another conversation" }
    }
    let kept = world.box + chat.messages.map { Self.texts(in: $0.text) }.reduce(0, +)
    if world.written > kept + world.typed + world.lost { return "a text is gone" }
    if event == .sends, chat.messages.isEmpty, chat.state.canSendMessage(in: chat.tab), !world.hasNotice {
      return "nothing was sent and nobody says why"
    }
    if event != .writes, world.box > before.box, !world.hasNotice { return "the text is back and nobody says why" }
    return chat.phone.problems.first
  }

  func takeLate() -> (actions: Int, problem: String?) { (0, nil) }
}

extension NamedReplyTests {
  @Test(.timeLimit(.minutes(10)), arguments: [(moves: 1, sends: 1), (moves: 0, sends: 2)])
  func noOrderSendsToAnotherConversationThanTheFilesOrLosesTheText(_ moves: Int, _ sends: Int) async throws {
    let walk = EventWalk { ReplyingPhone(ReplyingPhone.Bounds(moves: moves, sends: sends)) }
    try await walk.explore()
    let isRefused = walk.worlds.contains { $0.file != nil && $0.shown != nil && $0.shown != $0.file && $0.hasNotice }
    #expect(isRefused == (moves > 0))
    #expect(walk.worlds.contains { $0.file != nil && $0.typed > 0 })
    #expect(walk.worlds.contains { $0.file != nil && $0.lost > 0 })
  }
}
