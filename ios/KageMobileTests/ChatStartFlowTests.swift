import Foundation
import Testing

@testable import KageMobileKit

/// The whole way of a first message: the app, sshd, the real gate, a made-up Kage that opens the tab, a real zmx
/// session, and a made-up Claude in its terminal.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatStartFlowTests {
  private func phone(mayType: Bool = true) async throws -> LivePhone {
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired, typingKey: mayType ? nil : paired.keys.view)
    try #require(await phone.becomes { phone.connection?.phase == .connected && phone.connection?.snapshot != nil })
    return phone
  }

  private func finish(_ phone: LivePhone, _ claude: TalkingClaude? = nil) async throws {
    await phone.leave()
    try await claude?.end()
    try StartedClaudes().forget()
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["app", "notes"])
  func aFirstMessageStartsClaudeInThatFolderAndIsTheFirstLineOfItsChat(_ project: String) async throws {
    let phone = try await phone()
    let place = try phone.place(in: project)
    let text = "Say \"hello\", then\nlook at $HOME & `date`\n!nothing else"
    phone.start(text, in: place)
    let claude = try await phone.startedClaude(in: place)
    #expect(
      await phone.becomes { phone.chatTexts == ["> " + text] }, "\(phone.chatTexts) \(phone.startSays(in: place))")
    #expect(claude.messages == [text] && claude.commands.isEmpty && claude.answers.isEmpty)
    #expect(await phone.becomes { phone.sent(in: claude.tab).isEmpty && phone.box(in: claude.tab).isEmpty })
    #expect(await phone.becomes { phone.connection?.snapshot?.tab(claude.tab) != nil })
    #expect(phone.connection?.snapshot?.tab(claude.tab)?.agents == [], "Kage knows of this Claude")
    let asked = try AskedOfKage().claudeTabRequests().filter { $0["tabID"] as? String == claude.tab }
    #expect(asked.count == 1 && asked.first?["action"] as? String == "open")
    #expect((asked.first?["worktreeID"] as? String)?.removingPercentEncoding == place.worktree)
    #expect(asked.first?["accountID"] as? String == (project == "notes" ? "personal" : "work"))
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeThatStartsSlowlyGetsTheMessageOnceItIsIdle() async throws {
    try StartedClaudes().willBeTold("status=none")
    let phone = try await phone()
    let place = try phone.place(in: "notes")
    phone.start("hello", in: place)
    let claude = try await phone.startedClaude(in: place)
    let words = DeviceClaudeStart(because: .noStateFile).reason
    #expect(await phone.becomes { phone.chat?.place == .starting(words) }, "\(String(describing: phone.chat?.place))")
    #expect(claude.messages.isEmpty && phone.box(in: claude.tab) == "hello")
    try claude.becomes("idle")
    #expect(await phone.becomes { phone.chatTexts == ["> hello"] }, "\(phone.chatTexts)")
    #expect(claude.messages == ["hello"] && claude.answers.isEmpty)
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aQuestionWhetherToTrustTheFolderIsNeverAnswered() async throws {
    try StartedClaudes().willBeTold("status=none")
    let phone = try await phone()
    let place = try phone.place(in: "notes")
    phone.start("yes", in: place)
    let claude = try await phone.startedClaude(in: place)
    try claude.asks("trust this folder")
    let words = "Claude asks something first: trust this folder. Answer it in the terminal."
    #expect(await phone.becomes { phone.chat?.place == .starting(words) }, "\(String(describing: phone.chat?.place))")
    try claude.becomes("waiting")
    #expect(await phone.becomes(within: 5) { !phone.sent(in: claude.tab).isEmpty } == false)
    #expect(claude.answers.isEmpty && claude.messages.isEmpty && phone.box(in: claude.tab) == "yes")
    phone.send(.faceChosen(.terminal))
    #expect(await phone.becomes { phone.session?.isLive == true }, "its terminal can't be opened")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeOpenedByHandThatAsksFirstSaysWhyAndGetsNoKey() async throws {
    let claude = try await TalkingClaude(told: "status=waiting")
    let phone = try await phone()
    try #require(await phone.becomes { phone.connection?.snapshot?.tab(claude.tab) != nil })
    phone.open(claude.tab)
    let words = DeviceClaudeStart(because: .asks).reason
    #expect(await phone.becomes { phone.chat?.place == .starting(words) }, "\(String(describing: phone.chat?.place))")
    let tab = ProjectsFeature.OpenTab(mac: phone.mac.id, tab: claude.tab)
    phone.store.send(.projects(.draftChanged(tab, "Yes, do it")))
    #expect(!phone.store.withState { $0.projects.canSendMessage(in: tab) })
    phone.store.send(.projects(.chatSend(.sendTapped(tab))))
    #expect(await phone.becomes(within: 5) { !phone.sent(in: claude.tab).isEmpty } == false)
    #expect(claude.answers.isEmpty && claude.messages.isEmpty && claude.commands.isEmpty, "Claude got a key")
    #expect(phone.box(in: claude.tab) == "Yes, do it")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aConnectionThatDropsWhileTheTabOpensLeavesOneTabAndNoMessage() async throws {
    try StartedClaudes().willBeTold(pause: 4)
    let phone = try await phone()
    let place = try phone.place(in: "notes")
    phone.start("only once", in: place)
    let claude = try await phone.startedClaude(in: place, showsUp: false)
    try await KageE2E().dropConnections()
    #expect(await phone.becomes { phone.connection?.snapshot?.tab(claude.tab) != nil })
    #expect(await phone.becomes { phone.box(in: claude.tab) == "only once" }, "\(phone.startSays(in: place))")
    #expect(await phone.becomes { phone.connection?.chat.rows != nil }, "\(String(describing: phone.chat))")
    #expect(claude.messages.isEmpty, "it went out though the app couldn't know of the tab")
    phone.store.send(
      .projects(.chatSend(.sendTapped(ProjectsFeature.OpenTab(mac: phone.mac.id, tab: claude.tab)))))
    #expect(await phone.becomes { phone.chatTexts == ["> only once"] }, "\(phone.chatTexts)")
    #expect(claude.messages == ["only once"])
    #expect(try AskedOfKage().claudeTabRequests().filter { $0["tabID"] as? String == claude.tab }.count == 1)
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aDeviceThatMayOnlyViewStartsNothingAndIsToldSo() async throws {
    let before = try AskedOfKage().claudeTabRequests().count
    let phone = try await phone(mayType: false)
    let place = try phone.place(in: "notes")
    phone.start("hello", in: place)
    #expect(await phone.becomes { !phone.startSays(in: place).isEmpty })
    #expect(phone.startSays(in: place).hasPrefix("Nothing was sent. Typing is off for this device"))
    #expect(try AskedOfKage().claudeTabRequests().count == before)
    try await finish(phone)
  }
}

/// How the made-up Kage starts its next Claudes.
struct StartedClaudes {
  private struct How: Encodable {
    var told: [String]
    var pause: Double
  }

  private let file: URL

  init() throws { file = try KageE2E().folder.appending(path: "start.json") }

  /// Kage answers only after `pause` seconds, with the tab open since before.
  func willBeTold(_ told: String..., pause: Double = 0) throws {
    try JSONEncoder().encode(How(told: told, pause: pause)).write(to: file, options: .atomic)
  }

  func forget() throws { try? FileManager.default.removeItem(at: file) }
}

extension LivePhone {
  func place(in project: String) throws -> MacWorktree {
    let found = connection?.snapshot?.repositories.first { $0.name == project }?.worktrees.first
    return MacWorktree(mac: mac.id, worktree: try #require(found).id)
  }

  /// Taps New Conversation in the folder, writes the text and taps Send. No view says that nothing covers the chat's
  /// box, so this does.
  func start(_ text: String, in place: MacWorktree) {
    for action in [ChatStartAction.newTapped(place), .textChanged(place, text), .sendTapped(place)] {
      store.send(.projects(.chatStart(action)))
    }
  }

  func startSays(in place: MacWorktree) -> String {
    store.withState { $0.projects.chatStart.starts[place]?.notice?.text ?? "" }
  }

  /// The Claude in the tab the Mac opened for the folder, once it runs and, when it shows up, its chat is on screen.
  func startedClaude(in place: MacWorktree, showsUp: Bool = true) async throws -> TalkingClaude {
    let hasAsked = await becomes { self.askedTab(in: place) != nil }
    try #require(hasAsked, "\(startSays(in: place))")
    let claude = try await TalkingClaude(startedIn: try #require(askedTab(in: place)))
    guard showsUp else { return claude }
    let tab = ProjectsFeature.OpenTab(mac: mac.id, tab: claude.tab)
    let isShown = await becomes { self.store.withState { $0.projects.openTab } == tab }
    try #require(isShown, "\(startSays(in: place))")
    store.send(.projects(.chatStart(.coverChanged(tab, false))))
    return claude
  }

  private func askedTab(in place: MacWorktree) -> String? {
    store.withState { $0.projects.chatStart.starts[place]?.tab?.uuidString }
  }
}
