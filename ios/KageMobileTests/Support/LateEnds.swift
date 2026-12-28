import ComposableArchitecture

@testable import KageMobileKit

/// TCA cancels an effect only once the task of the next one runs. An end let in right behind the action that starts the
/// next one arrives before that.
final class LateEnds {
  typealias Action = AppFeature.Action

  private(set) var heard = 0
  private(set) var kept: [Action] = []
  private let isEnd: (Action) -> Bool
  private var isKeeping = false
  private var comesBehind: ((Action) -> Bool)?
  private var beginsLate: ((Action) -> Bool)?
  private var start: AsyncStream<Never>.Continuation?

  init(_ isEnd: @escaping (Action) -> Bool) { self.isEnd = isEnd }

  func keep() { isKeeping = true }

  func comeBehind(_ isWanted: @escaping (Action) -> Bool) { (isKeeping, comesBehind) = (false, isWanted) }

  func countAnew() { heard = 0 }

  func holdBack(_ isWanted: @escaping (Action) -> Bool) { beginsLate = isWanted }

  func letBegin() {
    start?.finish()
    start = nil
  }

  fileprivate func heldBack(_ effect: Effect<Action>, of action: Action) -> Effect<Action> {
    guard beginsLate?(action) == true else { return effect }
    beginsLate = nil
    let (held, start) = AsyncStream<Never>.makeStream()
    self.start = start
    return .concatenate(.run { _ in for await _ in held {} }, effect)
  }

  fileprivate func keeps(_ action: Action) -> Bool {
    guard isEnd(action) else { return false }
    if isKeeping { kept.append(action) } else { heard += 1 }
    return isKeeping
  }

  fileprivate func due(behind action: Action) -> [Action] {
    guard comesBehind?(action) == true else { return [] }
    defer { (kept, comesBehind) = ([], nil) }
    heard += kept.count
    return kept
  }
}

struct AppWithLateEnds: Reducer {
  let ends: LateEnds?
  private let app = AppFeature()

  init(ends: LateEnds?) { self.ends = ends }

  func reduce(into state: inout AppFeature.State, action: AppFeature.Action) -> Effect<AppFeature.Action> {
    guard ends?.keeps(action) != true else { return .none }
    var effect = app.reduce(into: &state, action: action)
    if let ends { effect = ends.heldBack(effect, of: action) }
    for end in ends?.due(behind: action) ?? [] {
      effect = effect.merge(with: app.reduce(into: &state, action: end))
    }
    return effect
  }
}
