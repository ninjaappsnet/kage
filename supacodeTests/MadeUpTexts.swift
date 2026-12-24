/// Texts nobody wrote for anything else, to measure how much of one fits into a message.
nonisolated enum MadeUpTexts {
  static let prose = #"""
    The ferry left the island a little after six, when the first light had only just reached the water. \#
    Nobody on deck said much. A woman with a blue coat counted the crates again, wrote the number on her hand \#
    and asked the boy beside her whether he had closed the shed.

    "I did," he said, "and I hung the key where you wanted it."

    By noon the wind had turned and the harbour, which had been in sight for an hour, seemed to come no \#
    closer. They ate bread and cold apples, passed one cup of coffee around, and listened to the engine as if \#
    it were a story somebody was telling badly.


    """#

  static let source = #"""
    struct Ferry: Identifiable {
      let id: Int
      var name: String
      var crates: [Crate] = []

      func load(_ crate: Crate, at pier: Pier) throws -> Receipt {
        guard crates.count < Self.mostCrates else {
          throw LoadingProblem.full(name: name, pier: pier.name)
        }
        if crate.label.isEmpty {
          log("A crate without a label waits at \(pier.name)")
          return Receipt(ferry: id, state: "waiting", crate: nil)
        }
        // The heaviest crates go to the middle of the deck.
        crates.insert(crate, at: crate.weight > 400 ? crates.count / 2 : 0)
        return Receipt(ferry: id, state: "loaded", crate: crate.label)
      }
    }


    """#
}
