import Foundation

@testable import KageMobileKit

/// The whole app with the chat of the first tab on Studio open.
@MainActor
struct ChatSendPhone {
  let phone: TypingPhone
  let tab: ProjectsFeature.OpenTab
  /// What Studio's snapshot says about commands.
  var listsCommands: Bool?
  /// The same about file changes.
  var listsChanges: Bool?
  /// And about reasons.
  var tellsReasons: Bool?
  /// And about plans.
  var listsPlans: Bool?
  /// And about approving one.
  var listsApprovals: Bool?

  init(isHosted: Bool = false, ends: LateEnds? = nil) throws {
    phone = try TypingPhone(isHosted: isHosted, ends: ends)
    tab = ProjectsFeature.OpenTab(mac: phone.studio.id, tab: MacSnapshot.firstTab)
  }

  static func arrived(
    showing page: DeviceChatPage? = ChatPages.talk(2).page(1...2), _ activity: MacSnapshot.Activity = .idle
  ) async throws -> ChatSendPhone {
    let phone = try ChatSendPhone()
    await phone.arrive(showing: page, activity)
    return phone
  }

  func arrive(
    showing page: DeviceChatPage? = ChatPages.talk(2).page(1...2), _ activity: MacSnapshot.Activity = .idle
  ) async {
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    await connectViews(activity)
    await open(tab, showing: page)
  }

  func connectViews(_ activity: MacSnapshot.Activity = .idle) async {
    for mac in [phone.studio, phone.mini] where phone.view(mac).stage == .opening {
      await phone.after { phone.view(mac).accept() }
      await report(activity, on: mac)
    }
  }

  func report(_ activity: MacSnapshot.Activity = .idle, on mac: PairedMac? = nil) async {
    let mac = mac ?? phone.studio
    var snapshot = mac == phone.studio ? MacSnapshot.withClaude(activity) : .mini()
    snapshot.listsClaudesCommands = listsCommands
    snapshot.listsClaudesChanges = listsChanges
    snapshot.tellsClaudesReasons = tellsReasons
    snapshot.listsClaudesPlans = listsPlans
    snapshot.listsPlanApprovals = listsApprovals
    await phone.after { phone.view(mac).answer(.success(snapshot.answer)) }
  }

  func open(_ tab: ProjectsFeature.OpenTab?, showing page: DeviceChatPage? = nil) async {
    await phone.send(.projects(.tabOpened(tab)))
    if let page { await chat(.opened(page)) }
  }

  func chat(_ frame: DeviceChatFrame) async { await phone.after { phone.view(phone.studio).sendChat(frame) } }

  var state: ProjectsFeature.State { phone.state.projects }
  var typing: ScriptedTyping { phone.typing }
  var messages: [SentMessage] { state.chatSend.messages(in: tab) }
  var phases: [SentMessage.Phase] { messages.map(\.phase) }
  var box: String { state.drafts[tab] ?? "" }
  var notice: ChatSendState.Notice? { state.chatSend.notices[tab] }
  var said: [String] { typing.said.map(\.message.text) }

  func write(_ text: String) async { await phone.send(.projects(.draftChanged(tab, text))) }

  func tapSend() async { await send(.sendTapped(tab)) }

  func send(_ action: ChatSendAction) async { await phone.send(.projects(.chatSend(action))) }

  /// Writes the text and taps Send, over a typing connection that opens when it has to.
  func say(_ text: String) async {
    await write(text)
    await tapSend()
    await acceptTyping()
  }

  func acceptTyping() async {
    if typing.connection?.stage == .opening { await phone.after { typing.accept() } }
  }

  func answer(_ outcome: DeviceSayOutcome) async {
    guard let id = typing.said.last?.message.id, let line = try? DeviceSayWire.line(.answered(id: id, outcome: outcome))
    else { return }
    await answer(.success(KageSSHOutput(exitStatus: 0, output: line.dropLast())))
  }

  func answer(_ result: Result<KageSSHOutput, any Error>) async { await phone.after { typing.answerRun(result) } }

  /// Time passes while the Macs go on answering.
  func passes(_ seconds: Int, _ activity: MacSnapshot.Activity = .idle) async {
    for _ in 0..<seconds / 5 {
      await phone.waitForConnections(.seconds(5))
      await report(activity)
      await report(on: phone.mini)
    }
  }
}

extension ChatPages {
  /// The same rows with what the person wrote after them.
  func saying(_ texts: String...) -> ChatPages {
    ChatPages(conversation: conversation, rows: rows + texts.map { .user(text: $0, images: 0) })
  }
}

extension KageSSHOutput {
  static func refused(_ refusal: DeviceGateRefusal) -> KageSSHOutput {
    KageSSHOutput(exitStatus: 77, output: Data(), errors: Data((refusal.message + "\n").utf8))
  }
}
