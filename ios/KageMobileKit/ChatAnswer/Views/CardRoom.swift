import SwiftUI
import UIKit

/// The room the chat offers a card, and the one the card's settling times are counted for. The chat gets another one
/// when the phone is turned, its width or the text size changes, or the keyboard or the message box comes, goes or
/// grows.
@MainActor
final class CardRoom {
  struct Offer: Equatable {
    var size: CGSize
    var text: UIContentSizeCategory
  }

  fileprivate weak var view: UIView?
  private var counted: Offer?

  nonisolated deinit {}

  var offer: Offer? {
    view.map { Offer(size: $0.bounds.size, text: $0.traitCollection.preferredContentSizeCategory) }
  }

  func counts(for offer: Offer?) { counted = offer }

  /// A finger can come down after the room changed and before the app looked at it.
  var isTheOneCountedFor: Bool { offer == counted }
}

struct CardRoomView: UIViewRepresentable {
  let room: CardRoom

  func makeUIView(context: Context) -> UIView {
    let view = Measured()
    view.isUserInteractionEnabled = false
    room.view = view
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { room.view = view }

  /// The app looks at a card before a pass of the main run loop lays it out, so another pass has to follow.
  private final class Measured: UIView {
    nonisolated deinit {}

    override func layoutSubviews() {
      super.layoutSubviews()
      CFRunLoopWakeUp(CFRunLoopGetMain())
    }
  }
}

extension EnvironmentValues {
  @Entry var cardRoom: CardRoom?
}

extension ChatAnswerAction {
  /// A tap on one of the card's buttons, which counts only in the room the settling times were counted for.
  var isATapOnAButton: Bool {
    switch self {
    case .sendTapped, .allowTapped, .denyTapped, .approveTapped, .sendAgainTapped: true
    default: false
    }
  }
}
