import ComposableArchitecture
import Foundation

/// Typing into the session on screen, modelled in formal/ios-typing-lock/TypingLock.tla.
@Reducer
public struct TypingLockFeature {
  static let longestIdle = Duration.seconds(300)

  enum Lock: Equatable {
    case locked
    case asking
    case unlocked
  }

  struct Target: Hashable {
    var mac: PairedMac.ID
    var session: String
  }

  struct Mac: Equatable {
    var name: String
    var endpoint: MacEndpoint
  }

  /// What typing has to know about the rest of the app.
  public struct Surroundings: Equatable, Sendable {
    /// The app is on screen and Face ID has opened it.
    var isOpen = false
    /// The session of the tab on screen, when it can be attached to.
    var shown: Target?
    /// The screen shown is that session's current one.
    var isLive = false
    /// The paired Macs that may be connected to.
    var macs: [PairedMac.ID: Mac] = [:]
    /// Why an action may no longer be sent, for those that became pointless or wrong while they waited.
    var objections: [TypingAction.ID: String] = [:]
  }

  struct Link: Equatable {
    var number: Int
    var mac: PairedMac.ID
    var open: MacConnectionFeature.OpenLink?
  }

  public struct OpenAttach: Equatable, Sendable {
    var number: Int
    var attachment: MacAttachment

    public static func == (first: Self, second: Self) -> Bool { first.number == second.number }
  }

  struct Attach: Equatable {
    var number: Int
    var target: Target
    var size: TerminalSize
    var open: OpenAttach?
    var photosOnTheirWay = 0
    var endsWithAPhoto = false
  }

  @ObservableState
  public struct State: Equatable {
    var surroundings = Surroundings()
    var lock = Lock.locked
    var attempt = 0
    var pass: BiometricPass?
    var link: Link?
    var linksDialled = 0
    /// The connection that exists or is being made, also after it was told to close.
    var linkAlive: Int?
    var attach: Attach?
    var attachesStarted = 0
    /// Waits for Face ID or for its connection.
    var waiting: TypingAction?
    var running: [TypingAction] = []
    var size = TerminalSize(rows: 24, columns: 80)
    var lastInput: Date?
    var problem: String?
    var photoProblem: String?
    var inputsWritten = 0
    /// Something is presented over the session, so what is typed is meant for that.
    var isCovered = false

    /// What is typed now reaches the session on screen.
    var isReady: Bool { lock == .unlocked && attach?.open != nil && surroundings.isLive }

    /// The Mac the one connection belongs to: an action's, else that of the session on screen.
    var wantedMac: PairedMac.ID? {
      running.first?.mac ?? waiting?.mac ?? surroundings.shown?.mac ?? link?.mac
    }
  }

  public struct FaceIDAnswer: Sendable {
    var attempt: Int
    var result: Result<BiometricPass, any Error>
  }

  public struct AttachOver: Sendable {
    enum Reason {
      case notOpened(any Error)
      case ended(MacAttachment.End)
    }

    var number: Int
    var reason: Reason
  }

  /// Input, with the session that was on screen when it was made.
  public struct Made: Equatable, Sendable {
    var input: TypingInput
    var session: Target?
  }
  /// Photos, with the session that was on screen when the picker opened.
  public struct Chosen: Equatable, Sendable {
    var photos: [ChosenImage]
    var session: Target
  }
  public struct Fitted: Equatable, Sendable { var size: TerminalSize }

  public struct PhotoAnswer: Sendable {
    var attach: Int
    var path: Result<String, any Error>
  }

  @CasePathable
  public enum Action: Sendable {
    case surroundingsChanged(Surroundings)
    case cameBack
    case unlockTapped
    case lockTapped
    case run(TypingAction)
    case faceIDAnswered(FaceIDAnswer)
    case linkOpened(MacConnectionFeature.OpenLink)
    case linkGone(Int, (any Error)?)
    case attachOpened(OpenAttach)
    case attachOver(AttachOver)
    case coverChanged(Bool)
    case inputMade(Made)
    case photosPicked(Chosen)
    case photoAnswered(PhotoAnswer)
    case actionDone(TypingAction.ID, Result<KageSSHOutput, any Error>)
    case sizeFitted(Fitted)
    case idleLimitReached
    case delegate(Delegate)

    static func input(_ input: TypingInput, for session: Target?) -> Action {
      .inputMade(Made(input: input, session: session))
    }
    static func photosChosen(_ photos: [ChosenImage], for session: Target) -> Action {
      .photosPicked(Chosen(photos: photos, session: session))
    }
    static func sizeChanged(_ size: TerminalSize) -> Action { .sizeFitted(Fitted(size: size)) }

    @CasePathable
    public enum Delegate: Sendable {
      case actionAnswered(TypingAction.ID, Result<KageSSHOutput, any Error>)
    }
  }

  enum CancelID: Hashable {
    case prompt
    case idle
    case link(Int)
    case attach(Int)
    case photos(Int)
    case action(TypingAction.ID)
  }

  @Dependency(\.biometrics) var biometrics
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date
  @Dependency(\.deviceKeys) var deviceKeys
  @Dependency(\.macLink) var macLink
  @Dependency(\.terminalScreens) var terminalScreens

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .surroundingsChanged(let surroundings): return take(surroundings, &state)
      case .cameBack: return lockIfOverdue(&state) ?? .none
      case .unlockTapped: return unlock(&state)
      case .lockTapped: return lock(&state, because: nil)
      case .run(let action): return run(action, &state)
      case .faceIDAnswered(let answer): return take(answer, &state)
      case .linkOpened(let link): return take(link, &state)
      case .linkGone(let number, let error): return linkGone(number, error, &state)
      case .attachOpened(let open): return take(open, &state)
      case .attachOver(let over): return take(over, &state)
      case .coverChanged(let isCovered):
        state.isCovered = isCovered
        return .none
      case .inputMade(let made): return write(made, &state)
      case .photosPicked(let chosen): return send(chosen, &state)
      case .photoAnswered(let answer): return take(answer, &state)
      case .actionDone(let id, let result): return finish(id, result, &state)
      case .sizeFitted(let fitted): return fit(fitted.size, &state)
      case .idleLimitReached: return idleTooLong(&state)
      case .delegate: return .none
      }
    }
  }
}
