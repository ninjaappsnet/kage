import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension FileBrowsingTests {
  @Test
  func anAnswerForAFolderThatWasLeftChangesNothingAlsoWhenTheFolderIsOpenAgain() async {
    let phone = await ScriptedBrowser()
    await phone.answer(0, "root file", folder: "sub")
    await phone.open("sub")
    await phone.send(.pathChanged([]))
    await phone.open("sub")
    #expect(phone.asks.suffix(2) == [.list("/app/sub", showsHidden: false), .list("/app/sub", showsHidden: false)])
    let before = phone.files
    await phone.answer(1, "old")
    #expect(phone.files == before)
    await phone.deliver("old", to: "sub", from: .init(generation: 1, number: 2))
    #expect(phone.files == before, "an answer to an earlier opening was shown")
    await phone.answer(2, "new")
    #expect(phone.content?.shown?.names == ["new"])

    await phone.send(.pathChanged([]))
    let root = phone.files
    await phone.deliver("late", to: "sub", from: .init(generation: 1, number: 3))
    #expect(phone.files == root)
    #expect(phone.content?.shown?.names == ["sub", "root file"])
  }

  @Test
  func anAnswerAskedForBeforeARefreshOrTheHiddenSwitchIsNotShown() async {
    let phone = await ScriptedBrowser()
    await phone.send(.showsHiddenChanged(true))
    #expect(phone.asks == [.list("/app", showsHidden: false), .list("/app", showsHidden: true)])
    await phone.answer(0, "without hidden")
    await phone.deliver("without hidden", from: .init(generation: 1, number: 1))
    #expect(phone.content?.shown == nil)
    await phone.answer(1, ".env")
    #expect(phone.content?.shown?.names == [".env"])

    await phone.send(.refreshed)
    await phone.send(.refreshed)
    #expect(phone.content?.notice == nil, "a refresh hides nothing while it runs")
    await phone.answer(2, "first")
    await phone.deliver("first", from: .init(generation: 1, number: 3))
    #expect(phone.content?.shown?.names == [".env"])
    await phone.answer(3, "second")
    #expect(phone.content?.shown?.names == ["second"])
  }

  @Test
  func anAnswerFromAnEarlierConnectionIsNotShown() async {
    let phone = await ScriptedBrowser()
    await phone.answer(0, "first")
    await phone.send(.refreshed)
    await phone.drop()
    await phone.deliver("late", from: .init(generation: 1, number: 2))
    #expect(phone.content?.shown?.names == ["first"])
    #expect(phone.content?.notice == .init(text: "Not live. The Mac closed the connection. Trying again…"))

    await phone.reconnect()
    #expect(phone.asks.count == 3)
    #expect(phone.content?.notice == .init(text: "Not live. Loading again…", isWorking: true))
    await phone.answer(1, "late")
    await phone.deliver("late", from: .init(generation: 1, number: 2))
    await phone.deliver("late", from: .init(generation: 1, number: 3))
    #expect(phone.content?.shown?.names == ["first"])
    await phone.answer(2, "second")
    #expect(phone.content?.shown?.names == ["second"])
    #expect(phone.content?.notice == nil)
  }

  @Test
  func leavingOrRefreshingAPageAbandonsItsRequestAndNoOther() async {
    let phone = await ScriptedBrowser()
    await phone.answer(0, folder: "sub")
    await phone.send(.refreshed)
    await phone.open("sub")
    #expect(phone.abandoned.isEmpty)
    await phone.send(.refreshed)
    #expect(phone.abandoned == [2])
    await phone.send(.pathChanged([]))
    #expect(phone.abandoned == [2, 3])
  }

  @Test
  func aFailedRequestSaysWhyKeepsWhatIsShownAndTryAgainAsksAgain() async {
    let phone = await ScriptedBrowser()
    #expect(phone.content?.notice == .init(text: "Loading…", isWorking: true))
    await phone.fail(0, KageSSHError.noAnswer)
    #expect(phone.content?.notice == .init(text: "The Mac didn't finish answering in time.", offersTryAgain: true))
    await phone.send(.refreshed)
    await phone.answer(1, "one")
    #expect(phone.content?.notice == nil)
    await phone.send(.refreshed)
    await phone.fail(2, MacFilesProblem.refused(exitStatus: 69, reason: "Kage isn't running on this Mac."))
    #expect(phone.content?.shown?.names == ["one"])
    #expect(phone.content?.notice == .init(text: "Not live. Kage isn't running on this Mac.", offersTryAgain: true))
  }

  @Test
  func theBrowserWaitsForTheConnectionAndClosesWithItsMacOrWhenDone() async {
    let mac = PairedMac.studio()
    let phone = PhoneWithMacs([mac], list: ScriptedBrowser.list)
    await phone.send(.filesTapped(.init(mac: mac.id, name: "main", path: "/app")))
    let idle = phone.state.files.map { FilePageContent($0.pages[0], in: $0) }
    #expect(idle?.notice == .init(text: "Not connected."))
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .studio())
    #expect(phone.macs[mac.id]?.files.asks == [.list("/app", showsHidden: false)])
    await phone.send(.files(.dismiss))
    #expect(phone.state.files == nil)

    await phone.send(.filesTapped(.init(mac: mac.id, name: "main", path: "/app")))
    #expect(phone.state.files != nil)
    await phone.send(.forgetTapped(mac.id))
    await phone.wait(AlertQueue.screenGap)
    #expect(phone.state.alert != nil, "the question doesn't show over the files")
    await phone.send(.alert(.presented(.forgetConfirmed(mac.id))))
    #expect(phone.state.files == nil)
    await phone.send(.filesTapped(.init(mac: mac.id, name: "main", path: "/app")))
    #expect(phone.state.files == nil)
  }
}

@MainActor
private final class ScriptedBrowser {
  static let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")

  private let mac = PairedMac.studio()
  private let phone: PhoneWithMacs

  init() async {
    phone = PhoneWithMacs([mac], list: Self.list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .studio())
    await phone.send(.filesTapped(.init(mac: mac.id, name: "main", path: "/app")))
  }

  nonisolated deinit {}

  var asks: [ScriptedFiles.Ask] { phone.macs[mac.id]?.files.asks ?? [] }
  var abandoned: Set<Int> { phone.macs[mac.id]?.files.abandoned ?? [] }
  var files: FilesFeature.State? { phone.state.files }
  var content: FilePageContent? { files.flatMap { files in files.pages.last.map { FilePageContent($0, in: files) } } }

  func send(_ action: FilesFeature.Action) async { await phone.send(.files(.presented(action))) }

  func open(_ name: String) async {
    await send(.pathChanged([.init(path: "/app/" + name, name: name, kind: .folder)]))
  }

  func answer(_ number: Int, _ names: String..., folder: String? = nil) async {
    await phone.theMac(mac) { mac in
      mac.files.answer(number, .success(.entries(names.map { .file($0) } + (folder.map { [.folder($0)] } ?? []))))
    }
  }

  func fail(_ number: Int, _ error: any Error) async {
    await phone.theMac(mac) { $0.files.answer(number, .failure(error)) }
  }

  func deliver(_ name: String, to folder: String? = nil, from request: FilesFeature.Request) async {
    let place = FilesFeature.Place(
      path: folder.map { "/app/" + $0 } ?? "/app", name: folder ?? "main", kind: .folder)
    let rows = FileRow.rows([.file(name)], in: place.path)
    await send(.answered(.init(place: place, request: request, result: .success(.folder(rows)))))
  }

  func drop() async { await phone.theMac(mac) { $0.end() } }

  func reconnect() async {
    await phone.wait(.seconds(5))
    await phone.theMac(mac) { $0.accept() }
  }
}
