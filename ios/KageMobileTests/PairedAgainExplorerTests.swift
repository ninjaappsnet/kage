import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension ProjectsFeatureTests {
  @Test
  func aForgottenMacPairedAgainShowsAtOnceAndConnectsOnlyOnceItsOldConnectionHasClosed() async throws {
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let mac = try list.add(.studio())
    let phone = PhoneWithMacs([mac], list: list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .studio())
    await phone.send(.forgetTapped(mac.id))
    await phone.send(.alert(.presented(.forgetConfirmed(mac.id))))

    let again = try list.add(.studio())
    await phone.send(.macPaired(again, .studio()))
    #expect(again.id != mac.id)
    #expect(phone.state.shownMacs.map(\.id) == [again.id])
    let shown = ProjectsContent(phone.state.shownMacs).macs.first
    #expect(shown?.status == ConnectionStatus(text: "Connecting…", isWorking: true))
    #expect(shown?.list != MacContent.List.none)
    #expect(phone.macs[mac.id]?.problems == [])
    #expect(phone.macs[mac.id]?.attempts == 1)

    await phone.theMac(mac) { $0.end() }
    #expect(phone.state.macs.map(\.id) == [again.id])
    #expect(phone.macs[mac.id]?.attempts == 2)
    await phone.connect(mac, answering: .studio())
    #expect(ProjectsContent(phone.state.shownMacs).macs.first?.status == nil)
  }

  @Test(.timeLimit(.minutes(5)))
  func oneMacForgottenAndPairedAgainInEveryOrderNeverHasTwoConnections() async throws {
    let walk = PairedAgainWalk(macs: 1) { _ in true }
    try await walk.explore()
    #expect(walk.worlds >= 80)
    #expect(walk.mostEntries == PairedAgainPhone.mostEntries)
  }

  @Test(.timeLimit(.minutes(5)))
  func forgettingAndPairingOneMacNeverHoldsBackAnother() async throws {
    let walk = PairedAgainWalk(macs: 2) { event in
      switch event {
      case .mac(_, .unreachable), .mac(_, .refused), .timePasses: false
      case .mac(1, .removed), .mac(1, .told), .mac(1, .paired): false
      default: true
      }
    }
    try await walk.explore()
    #expect(walk.worlds >= 250)
  }
}

@MainActor
final class PairedAgainPhone {
  enum Step: Hashable {
    case removed
    case told
    case paired
    case opens
    case unreachable
    case refused
    case linkEnds
  }

  enum Event: Hashable {
    case leave
    case comeBack
    case timePasses
    case mac(Int, Step)
  }

  struct Entry: Hashable {
    var isListed: Bool
    var isForgotten: Bool
    var isHeldBack: Bool
    var phase: MacConnectionFeature.Phase
    var isRetryDue: Bool
  }

  struct World: Hashable {
    var isOnScreen: Bool
    var entries: [[Entry]]
    var stages: [ScriptedMac.Stage?]
    var closing: [Bool]
  }

  static let mostEntries = 3
  private static let names = ["Studio", "mini"]

  private let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
  private let phone: PhoneWithMacs
  private let firstMacs: [PairedMac]
  private var isOnScreen = false
  private var listed: [PairedMac.ID?]
  private var untold: [[PairedMac.ID]]

  init(macs: Int) throws {
    firstMacs = try Self.names.prefix(macs).map { [list] in try list.add(.studio($0)) }
    phone = PhoneWithMacs(firstMacs, list: list)
    listed = firstMacs.map(\.id)
    untold = firstMacs.map { _ in [] }
  }

  nonisolated deinit {}

  private var indices: Range<Int> { firstMacs.indices }

  private func mac(_ index: Int) -> ScriptedMac? { phone.macs[firstMacs[index].id] }

  private func entries(_ index: Int) -> [MacConnectionFeature.State] {
    phone.state.macs.filter { $0.mac.endpoint.hostKeys == firstMacs[index].endpoint.hostKeys }
  }

  private func isClosing(_ index: Int) -> Bool { mac(index)?.stage != nil && mac(index)?.isToldToClose == true }

  var world: World {
    World(
      isOnScreen: isOnScreen,
      entries: indices.map { index in
        entries(index).map {
          Entry(
            isListed: $0.id == listed[index], isForgotten: $0.isForgotten, isHeldBack: $0.isHeldBack, phase: $0.phase,
            isRetryDue: $0.isRetryDue)
        }
      },
      stages: indices.map { mac($0)?.stage }, closing: indices.map(isClosing))
  }

  var events: [Event] {
    let isWaiting = phone.state.macs.contains { $0.phase == .waiting && !$0.isRetryDue }
    return [isOnScreen ? .leave : .comeBack] + (isWaiting ? [.timePasses] : [])
      + indices.flatMap { index in steps(index).map { .mac(index, $0) } }
  }

  private func steps(_ index: Int) -> [Step] {
    var steps: [Step] = listed[index] == nil ? [] : [.removed]
    if !untold[index].isEmpty { steps.append(.told) }
    if entries(index).count < Self.mostEntries || listed[index] != nil { steps.append(.paired) }
    switch mac(index)?.stage {
    case .opening: steps += [.opens, .unreachable, .refused]
    case .open: steps.append(.linkEnds)
    case .key, nil: break
    }
    return steps
  }

  func take(_ event: Event) async throws -> String? {
    switch event {
    case .leave, .comeBack:
      isOnScreen = event == .comeBack
      await phone.send(.onScreenChanged(isOnScreen))
    case .timePasses: await phone.wait(.seconds(30))
    case .mac(let index, let step): try await take(step, index)
    }
    return indices.lazy.compactMap { self.brokenPromise($0) }.first
  }

  private func take(_ step: Step, _ index: Int) async throws {
    let first = firstMacs[index]
    switch step {
    case .removed:
      guard let id = listed[index] else { return }
      try list.remove(id)
      listed[index] = nil
      untold[index].append(id)
    case .told: await phone.send(.forgetFinished(untold[index].removeFirst(), .success(())))
    case .paired:
      let again = try list.add(.studio(first.macName))
      listed[index] = again.id
      await phone.send(.macPaired(again, .studio(name: first.macName)))
    case .opens: await phone.theMac(first) { $0.accept() }
    case .unreachable: await phone.theMac(first) { $0.refuse(KageSSHError.unreachable) }
    case .refused: await phone.theMac(first) { $0.refuse(KageSSHError.notAccepted) }
    case .linkEnds: await phone.theMac(first) { $0.end() }
    }
  }

  private func brokenPromise(_ index: Int) -> String? {
    guard let mac = mac(index) else { return "no such Mac" }
    if let problem = mac.problems.first { return "AtMostOneConnection: \(problem)" }
    let entries = entries(index)
    let shown = entries.filter { !$0.isForgotten }
    let expected = untold[index] + [listed[index]].compactMap(\.self)
    if shown.map(\.id) != expected { return "shows \(shown.count) entries, not \(expected.count)" }
    if shown.contains(where: { $0.snapshot == nil && $0.id != firstMacs[index].id }) { return "shows no projects" }
    let connecting = entries.filter { $0.phase == .connecting || $0.phase == .connected }
    let isInUse = mac.stage != nil && !isClosing(index)
    if connecting.count != (isInUse ? 1 : 0) { return "\(connecting.count) entries say they connect" }
    if isInUse, !isOnScreen || connecting.contains(where: \.isForgotten) { return "a connection stays open" }
    let isSettled = shown.contains { mac in
      if case .stopped = mac.phase { return true }
      return mac.phase == .waiting
    }
    if isOnScreen, !shown.isEmpty, mac.stage == nil, !isSettled { return "nothing tries to connect" }
    return nil
  }
}

@MainActor
final class PairedAgainWalk {
  struct Problem: Error, CustomStringConvertible {
    var promise: String
    var events: [PairedAgainPhone.Event]
    var description: String { "\(promise) after \(events)" }
  }

  private let macs: Int
  private let isWalked: (PairedAgainPhone.Event) -> Bool
  private var seen: Set<PairedAgainPhone.World> = []
  private(set) var mostEntries = 0

  init(macs: Int, isWalked: @escaping (PairedAgainPhone.Event) -> Bool) {
    self.macs = macs
    self.isWalked = isWalked
  }

  nonisolated deinit {}

  var worlds: Int { seen.count }

  func explore() async throws {
    var paths: [[PairedAgainPhone.Event]] = try await untried(after: [])
    var next = 0
    while next < paths.count {
      paths += try await untried(after: paths[next])
      next += 1
    }
  }

  private func untried(after path: [PairedAgainPhone.Event]) async throws -> [[PairedAgainPhone.Event]] {
    let phone = try PairedAgainPhone(macs: macs)
    for (step, event) in path.enumerated() {
      if let promise = try await phone.take(event) {
        throw Problem(promise: promise, events: Array(path.prefix(step + 1)))
      }
    }
    let world = phone.world
    guard seen.insert(world).inserted else { return [] }
    mostEntries = max(mostEntries, world.entries.map(\.count).max() ?? 0)
    return phone.events.filter(isWalked).map { path + [$0] }
  }
}
