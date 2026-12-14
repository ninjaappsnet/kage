import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension AppLockTests {
  @Test(.timeLimit(.minutes(2)))
  func theFileBrowserAsksNothingWhileTheAppIsLockedAndGoesOnWhereItWasAfterFaceID() async throws {
    let biometrics = ScriptedBiometrics()
    let app = try AppWithMac(biometrics: biometrics)
    #expect(await app.window.becomes { biometrics.isAsking })
    biometrics.succeed()
    #expect(await app.connects())
    let files = app.mac.files
    app.browseFiles()
    #expect(await app.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.entries([.folder("Sources"), .file("notes.txt")])))
    let sources = FilesFeature.Place(path: "/app/Sources", name: "Sources", kind: .folder)
    app.send(.projects(.files(.presented(.pathChanged([sources])))))
    #expect(await app.window.becomes { files.asks.count == 2 })

    app.enter(.inactive)
    app.enter(.background)
    #expect(await app.window.becomes { app.mac.isToldToClose }, "the Mac goes on reading for a locked app")
    app.mac.end()
    #expect(await app.window.becomes { app.state.projects.files?.open == nil })
    #expect(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
    app.send(.projects(.files(.presented(.refreshed))))
    app.send(.projects(.files(.presented(.showsHiddenChanged(true)))))
    app.send(.projects(.files(.presented(.showsHiddenChanged(false)))))
    files.list(1, "late.txt")
    app.enter(.inactive)
    app.enter(.active)
    #expect(await app.window.becomes { biometrics.isAsking })
    #expect(files.asks.count == 2, "a locked app asks the Mac for files")
    #expect(app.state.projects.files?.pages.last?.shown == nil)

    biometrics.succeed()
    #expect(await app.connects())
    #expect(await app.window.becomes { files.asks.count == 3 })
    #expect(files.asks.last == .list("/app/Sources", showsHidden: false), "the browser lost its place")
    files.list(2, "Main.swift")
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("Main.swift, 1 byte") != nil, "\(reader.labels)")
    #expect(try #require(await reader.finds("Done")).accessibilityActivate())
    #expect(
      await app.window.becomes { app.state.projects.files == nil },
      "Done leaves the browser open at \(String(describing: app.state.projects.files?.path))")
    #expect(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
  }

  @Test(.timeLimit(.minutes(3)))
  func onTheMacALargeFileIsNotReadToTheEndForALockedAppAndIsReadAgainAfterFaceID() async throws {
    let paired = try await PairedPhone.pair("Locking iPhone")
    let folder = try ProjectFolder(paired.bench)
    let file = try folder.largeFile()
    let phone = try LivePhone(paired)
    #expect(await phone.becomes { phone.connection?.snapshot != nil })
    phone.browse(folder)
    #expect(await phone.becomes { phone.files?.pages.last?.shown != nil })
    phone.store.send(.projects(.files(.presented(.pathChanged([file])))))
    #expect(phone.files?.pages.last?.request != nil)
    await phone.leave()
    let key = paired.keys.view.publicKey
    #expect(await paired.bench.waitForSSHDLog(within: 20) { KageE2E.connectionEnded(of: key, in: $0) })
    #expect(await phone.becomes { phone.files?.open == nil })
    #expect(phone.files?.pages.last?.shown == nil, "the file arrived before the app was left")

    phone.store.send(.scenePhaseChanged(.active))
    #expect(await phone.becomes { phone.files?.pages.last?.shown != nil })
    #expect(phone.files?.path == [file])
    await phone.leave()
  }
}
