import ComposableArchitecture
import Foundation

@testable import KageMobileKit

extension FilesFeature.NamedFile {
  static func scripted(
    _ path: String, on mac: PairedMac.ID, entry: String = "0.0", conversation: String = "first"
  ) -> Self {
    Self(
      tab: ProjectsFeature.OpenTab(mac: mac, tab: MacSnapshot.firstTab),
      session: MacSnapshot.session(MacSnapshot.firstTab),
      file: DeviceNamedFile(conversation: conversation, entry: entry, path: path))
  }
}

/// The projects reducer with a chat open, over which a file Claude names is opened.
@MainActor
final class NamedPhone {
  let mac = PairedMac.studio()
  private let phone: PhoneWithMacs

  init(_ path: String? = nil) async {
    phone = PhoneWithMacs([mac], list: PairedMacList(keychain: MemoryMacsKeychain().client, service: "test"))
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .withClaude())
    await phone.send(.tabOpened(ProjectsFeature.OpenTab(mac: mac.id, tab: MacSnapshot.firstTab)))
    if let path { await tap(path) }
  }

  nonisolated deinit {}

  var scripted: ScriptedMac { phone.macs[mac.id]! }
  var asks: [ScriptedFiles.Ask] { scripted.namedFiles.asks }
  var state: ProjectsFeature.State { phone.state }
  var named: FilesFeature.State? { state.named }
  var content: FilePageContent? { named.flatMap { named in named.pages.last.map { FilePageContent($0, in: named) } } }
  var words: String? { content?.notice?.text }

  func tap(_ path: String, conversation: String = "first") async {
    await phone.send(.namedFileTapped(.scripted(path, on: mac.id, conversation: conversation)))
  }

  func send(_ action: FilesFeature.Action) async { await phone.send(.named(.presented(action))) }

  func send(_ action: ProjectsFeature.Action) async { await phone.send(action) }

  func waitForAlerts() async { await phone.wait(AlertQueue.screenGap) }

  func answer(_ number: Int, _ reply: ScriptedFiles.Reply) async {
    await phone.theMac(mac) { $0.namedFiles.answer(number, .success(reply)) }
  }

  func fail(_ number: Int, _ error: any Error) async {
    await phone.theMac(mac) { $0.namedFiles.answer(number, .failure(error)) }
  }

  func isFolder(_ number: Int) async { await answer(number, .info(.init(kind: .dir, size: 0, mtime: 0))) }

  func isFile(_ number: Int, _ contents: Data) async {
    await answer(number, .info(.init(kind: .file, size: Int64(contents.count), mtime: 0)))
    await answer(number + 1, .contents(contents))
  }

  func reconnect() async {
    await phone.theMac(mac) { $0.end() }
    await phone.wait(.seconds(5))
    await phone.theMac(mac) { $0.accept() }
  }
}
