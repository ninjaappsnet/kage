import Foundation
import Testing

@testable import supacode

nonisolated struct KageSocketFallbackTests {
  private static let given = "/tmp/supacode-test/pid-10"
  private static let running = "/tmp/supacode-test/pid-20"
  private static let other = "/tmp/supacode-test/pid-21"
  private static let launched = "/tmp/supacode-test/pid-30"

  private struct Steps {
    var alive: Set<String> = []
    var discovered: Result<[String], any Error> = .success([])
    var discoveries = 0
    var launches = 0

    mutating func choose(_ environment: [String: String]) throws -> String {
      try KageSocketChoice.socket(
        environment: environment,
        isAlive: { [alive] in alive.contains($0) },
        discover: {
          discoveries += 1
          return try discovered.get()
        },
        launch: {
          launches += 1
          return KageSocketFallbackTests.launched
        }
      )
    }
  }

  private struct Unreadable: Error {}

  @Test func aLiveGivenSocketWins() throws {
    var steps = Steps(alive: [Self.given, Self.running], discovered: .success([Self.running, Self.other]))
    #expect(try steps.choose(["SUPACODE_SOCKET_PATH": Self.given]) == Self.given)
    #expect(steps.discoveries == 0)
    #expect(steps.launches == 0)
  }

  @Test(arguments: [["SUPACODE_SOCKET_PATH": given], ["SUPACODE_SOCKET_PATH": ""], [:]])
  func withoutALiveGivenSocketTheOneRunningKageIsUsed(_ environment: [String: String]) throws {
    var steps = Steps(alive: [Self.running], discovered: .success([Self.running]))
    #expect(try steps.choose(environment) == Self.running)
    #expect(steps.discoveries == 1)
    #expect(steps.launches == 0)
  }

  @Test func severalRunningIsTheMultipleInstancesError() throws {
    var steps = Steps(alive: [Self.running, Self.other], discovered: .success([Self.running, Self.other]))
    #expect(throws: KageSocketChoice.Failure.several([Self.running, Self.other])) {
      try steps.choose(["SUPACODE_SOCKET_PATH": Self.given])
    }
    #expect(
      KageSocketChoice.Failure.several([Self.running, Self.other]).localizedDescription
        == "Multiple Kage instances found. Run inside a Kage terminal or specify SUPACODE_SOCKET_PATH.\n"
        + "\(Self.running)\n\(Self.other)"
    )
    #expect(steps.launches == 0)
  }

  @Test func noneRunningLaunchesKageAndUsesTheSocketItWaitedFor() throws {
    var steps = Steps()
    #expect(try steps.choose(["SUPACODE_SOCKET_PATH": Self.given]) == Self.launched)
    #expect(steps.discoveries == 1)
    #expect(steps.launches == 1)
  }

  @Test func aTestHostGetsAFolderOfItsOwnAndARealKageTheSharedOne() {
    let testHost = AgentHookSocketServer.defaultLocation(
      environment: ["XCTestConfigurationFilePath": "/x"], uid: 501, pid: 7
    )
    #expect(testHost.path == "/tmp/kage-test-host-501-7/pid-7")
    #expect(!testHost.isSharedWithCLI)
    let real = AgentHookSocketServer.defaultLocation(environment: [:], uid: 501, pid: 7)
    #expect(real.path == "/tmp/supacode-501/pid-7")
    #expect(real.isSharedWithCLI)
  }

  @MainActor @Test func aServerOfATestHostNeverListensInTheSharedFolders() throws {
    let server = AgentHookSocketServer()
    defer { server.shutdown() }
    let path = try #require(server.socketPath)
    let environmentFolder = ProcessInfo.processInfo.environment["KAGE_SOCKET_DIRECTORY"]
    let shared = ["/tmp/supacode-\(getuid())/"] + [environmentFolder].compactMap { $0 }.map { $0 + "/" }
    for folder in shared {
      #expect(!path.hasPrefix(folder), "\(path) is inside \(folder)")
    }
  }

  @Test func aSocketFolderThatCantBeReadIsAnErrorAndNothingIsLaunched() throws {
    var steps = Steps(discovered: .failure(Unreadable()))
    #expect(throws: Unreadable.self) { try steps.choose([:]) }
    #expect(steps.launches == 0)
  }
}
