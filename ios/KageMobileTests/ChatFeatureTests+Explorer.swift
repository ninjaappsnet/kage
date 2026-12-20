import Testing

@testable import KageMobileKit

extension ChatFeatureTests {
  struct BrokenPromise: Error, CustomStringConvertible {
    var description: String
  }

  struct Search: CustomTestStringConvertible, Sendable {
    var testDescription: String
    var bounds: ChatWalk.Bounds
    var leastWorlds: Int
    var landmarks: Set<ChatWalk.Landmark>
  }

  nonisolated static let searches = [
    Search(
      testDescription: "one tab, two conversations",
      bounds: .init(tabs: 1, conversations: 2, rows: 2, channels: 2, asks: 1, framesOnTheWay: 2),
      leastWorlds: 250_000,
      landmarks: Set(ChatWalk.Landmark.allCases).subtracting([
        .cutSeenWhileConnected, .startedOverAfterACut, .startedOverWhereTheShownRowsEnded, .replacedAfterAGap,
      ])),
    Search(
      testDescription: "a conversation that is cut twice",
      bounds: .init(tabs: 1, conversations: 1, rows: 2, cuts: 2, channels: 2, asks: 1, framesOnTheWay: 1),
      leastWorlds: 10_000,
      landmarks: [
        .joinedAfterADrop, .cutSeenWhileConnected, .startedOverAfterACut, .startedOverWhereTheShownRowsEnded,
        .olderAdded,
      ]),
    Search(
      testDescription: "a longer conversation that is cut once",
      bounds: .init(tabs: 1, conversations: 1, rows: 3, cuts: 1, channels: 2, asks: 1, framesOnTheWay: 1),
      leastWorlds: 50_000,
      landmarks: [.replacedAfterAGap, .joinedAfterADrop, .startedOverAfterACut, .startedOverWhereTheShownRowsEnded]),
    Search(
      testDescription: "two drops, the second after rows that joined",
      bounds: .init(tabs: 1, conversations: 1, rows: 2, cuts: 1, channels: 3, asks: 1, framesOnTheWay: 1),
      leastWorlds: 50_000,
      landmarks: [.joinedAfterADrop, .startedOverAfterACut, .startedOverWhereTheShownRowsEnded, .lateFrameDropped]),
    Search(
      testDescription: "two tabs",
      bounds: .init(tabs: 2, conversations: 2, rows: 2, channels: 2, asks: 1, framesOnTheWay: 1),
      leastWorlds: 6_000, landmarks: [.lateFrameDropped, .joinedAfterADrop, .olderAdded]),
  ]

  /// Takes every event in every world the real reducer can reach within the bounds.
  @Test(.timeLimit(.minutes(15)), arguments: searches)
  func inEveryOrderOfEventsEachMessageShowsOnceAndOnlyInItsTab(search: Search) throws {
    struct Step {
      var from: Int
      var event: ChatWalk.Event?
    }

    var known: Set<ChatWalk.World> = []
    var steps: [Step] = []
    var waiting: [(walk: ChatWalk, step: Int)] = []
    var landmarks: Set<ChatWalk.Landmark> = []
    func path(to step: Int) -> [ChatWalk.Event] {
      sequence(first: step) { steps[$0].from < 0 ? nil : steps[$0].from }.compactMap { steps[$0].event }.reversed()
    }
    let start = ChatWalk(search.bounds)
    known.insert(start.world)
    steps.append(Step(from: -1, event: nil))
    waiting.append((start, 0))
    while let (walk, from) = waiting.popLast() {
      for event in walk.events {
        var next = walk
        if let broken = next.take(event) {
          throw BrokenPromise(description: "\(broken) after \(path(to: from) + [event])")
        }
        landmarks.formUnion(next.landmarks)
        guard known.insert(next.world).inserted else { continue }
        steps.append(Step(from: from, event: event))
        waiting.append((next, steps.count - 1))
      }
    }
    #expect(known.count >= search.leastWorlds, "\(known.count) worlds")
    #expect(landmarks.isSuperset(of: search.landmarks), "never saw \(search.landmarks.subtracting(landmarks))")
  }
}
