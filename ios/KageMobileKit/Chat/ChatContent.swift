/// What the chat of a tab shows.
struct ChatContent: Equatable {
  enum Place: Equatable {
    case lines
    case loading
    case empty
    case unavailable(String)
  }

  struct Status: Equatable {
    var text: String
    var isWorking = false
    var offersTerminal = false
  }

  var title: String
  var place: Place
  var lines: [ChatLine]
  var hasOlder: Bool
  /// What is said under the chat.
  var status: Status?

  init(_ mac: MacConnectionFeature.State) { (title, place, lines, hasOlder) = ("", .loading, [], false) }
}

extension ChatFeature.Problem {
  var message: String { "" }
}
