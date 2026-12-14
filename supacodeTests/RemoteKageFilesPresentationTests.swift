import Foundation
import Testing

@testable import supacode

nonisolated struct RemoteKageFilesPresentationTests {
  @Test(arguments: [
    RemoteKageServeSession.Status?.none, .idle, .connecting,
  ])
  func showsTheExplorerWhileConnecting(status: RemoteKageServeSession.Status?) {
    #expect(RemoteKageFilesPresentation.resolve(status: status, hostName: "Mini") == .explorer(isConnecting: true))
  }

  @Test func showsTheExplorerWhenConnectedOrOffline() {
    #expect(RemoteKageFilesPresentation.resolve(status: .connected, hostName: "Mini") == .explorer(isConnecting: false))
    // Offline keeps the last listing; the panel's own banner says why.
    #expect(
      RemoteKageFilesPresentation.resolve(status: .unavailable(.offline("gone")), hostName: "Mini")
        == .explorer(isConnecting: false))
  }

  @Test func anOldHostSaysToUpdateKageThere() {
    let presentation = RemoteKageFilesPresentation.resolve(status: .unavailable(.needsUpdate), hostName: "Mini")
    guard case .unavailable(let title, let message, _) = presentation else {
      Issue.record("expected unavailable")
      return
    }
    #expect(title == "Update Kage on Mini")
    #expect(message.contains("Mini"))
  }

  @Test func aNewerHostSaysToUpdateThisMac() {
    let presentation = RemoteKageFilesPresentation.resolve(
      status: .unavailable(.hostIsNewer(protocolVersion: 2)), hostName: "Mini")
    guard case .unavailable(let title, _, _) = presentation else {
      Issue.record("expected unavailable")
      return
    }
    #expect(title == "Update Kage on This Mac")
  }
}

@MainActor
struct RemoteKageFilesExplorerRootTests {
  private func tab(_ id: String, workingDirectory: String?) -> HostSnapshot.Tab {
    HostSnapshot.Tab(
      id: id, title: id, isFocused: false, surfaceID: id, zmxSession: nil, agents: [],
      workingDirectory: workingDirectory)
  }

  @Test func rootsAtTheSelectedTabsFolder() {
    let tabs = [
      tab("t1", workingDirectory: "/w/src"),
      tab("t2", workingDirectory: nil),
    ]
    #expect(
      RemoteKageFiles.explorerRootURL(tabs: tabs, selectedTabID: "t1", worktreePath: "/w")
        == URL(filePath: "/w/src", directoryHint: .isDirectory))
    #expect(
      RemoteKageFiles.explorerRootURL(tabs: tabs, selectedTabID: "t2", worktreePath: "/w")
        == URL(filePath: "/w", directoryHint: .isDirectory))
  }

  @Test func holdsTheConnectionOnlyWhileSomethingIsShown() {
    #expect(!RemoteKageFiles.needsConnection(isExplorerVisible: false, isFileShown: false))
    #expect(RemoteKageFiles.needsConnection(isExplorerVisible: true, isFileShown: false))
    #expect(RemoteKageFiles.needsConnection(isExplorerVisible: false, isFileShown: true))
  }
}
