import SwiftUI

/// Tells when the card, or the button below a command's last line, comes on the screen with nothing over it, and when
/// something covers it or it leaves.
struct ChatAnswerSight: UIViewRepresentable {
  enum Part {
    case card
    /// Only while the whole button is in the part of the card that is scrolled into sight.
    case lastButton

    func shown(_ id: UUID, by view: UUID) -> ChatAnswerAction {
      switch self {
      case .card: .cardShown(id, view: view)
      case .lastButton: .buttonShown(id, view: view)
      }
    }

    func hidden(_ id: UUID, by view: UUID) -> ChatAnswerAction {
      switch self {
      case .card: .cardHidden(id, view: view)
      case .lastButton: .buttonHidden(id, view: view)
      }
    }
  }

  var part = Part.card
  /// The button is off until every line of the card was shown.
  var waitsForEveryLine = false
  let id: UUID
  let send: @MainActor (ChatAnswerAction) -> Void

  func makeCoordinator() -> Sight { Sight(part, waitsForEveryLine: waitsForEveryLine) }

  @Environment(\.cardRoom) private var room
  @Environment(\.cardLines) private var lines

  /// A keyboard in large text can press the card to a strip too low for a button.
  static let lowestRoom: CGFloat = 44

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.isUserInteractionEnabled = false
    context.coordinator.watch(view, in: room, lines)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.follow(id, send) }

  static func dismantleUIView(_ view: UIView, coordinator: Sight) { coordinator.leave() }

  /// Looks after every pass of the main run loop: UIKit tells only the presenter that it covered something.
  @MainActor
  final class Sight {
    private let name = UUID()
    private let part: Part
    private let waitsForEveryLine: Bool
    private weak var view: UIView?
    private var passes: MainLoopPasses?
    private var id: UUID?
    private var isSeen = false
    private weak var room: CardRoom?
    private weak var lines: CardLines?
    private var seenIn: CardRoom.Offer?
    private var send: @MainActor (ChatAnswerAction) -> Void = { _ in }

    init(_ part: Part, waitsForEveryLine: Bool) {
      (self.part, self.waitsForEveryLine) = (part, waitsForEveryLine)
    }

    nonisolated deinit {}

    func watch(_ view: UIView, in room: CardRoom?, _ lines: CardLines?) {
      (self.view, self.room, self.lines) = (view, room, lines)
      passes = MainLoopPasses { [weak self] in self?.look() }
    }

    func follow(_ id: UUID, _ send: @escaping @MainActor (ChatAnswerAction) -> Void) {
      self.send = send
      guard self.id != id else { return }
      (self.id, isSeen) = (id, false)
    }

    /// SwiftUI takes the view away while it updates, when no action may be sent. A new view of the card may be heard
    /// before this.
    func leave() {
      passes = nil
      guard let id, isSeen else { return }
      isSeen = false
      Task { @MainActor [send, part, name] in send(part.hidden(id, by: name)) }
    }

    private func look() {
      guard let id, let view else { return }
      let isSeen = !Presentations.coverCard(view) && (part == .card ? Self.hasRoom(view) : isReady(view))
      let offer = room?.offer
      guard isSeen != self.isSeen || (isSeen && offer != seenIn) else { return }
      (self.isSeen, seenIn) = (isSeen, offer)
      if part == .card, isSeen { room?.counts(for: offer) }
      send(isSeen ? part.shown(id, by: name) : part.hidden(id, by: name))
    }

    private func isReady(_ button: UIView) -> Bool {
      Self.isWhollyInSight(button) && (!waitsForEveryLine || lines?.isAllShown == true)
    }

    private static func hasRoom(_ view: UIView) -> Bool {
      guard let window = view.window else { return false }
      return view.convert(view.bounds, to: window).intersection(window.bounds).height >= ChatAnswerSight.lowestRoom
    }

    private static func isWhollyInSight(_ view: UIView) -> Bool {
      guard let window = view.window, !view.bounds.isEmpty else { return false }
      let own = view.convert(view.bounds, to: window)
      let parents = sequence(first: view, next: \.superview).dropFirst()
      return parents.lazy.compactMap { $0 as? UIScrollView }.allSatisfy { scroll in
        let room = scroll.convert(scroll.bounds.inset(by: scroll.adjustedContentInset), to: window)
        return room.insetBy(dx: -1, dy: -1).contains(own)
      } && window.bounds.insetBy(dx: -1, dy: -1).contains(own)
    }
  }
}
