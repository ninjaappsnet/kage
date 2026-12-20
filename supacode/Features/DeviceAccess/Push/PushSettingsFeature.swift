import ComposableArchitecture
import Foundation

nonisolated struct PushSettings: Equatable, Sendable {
  nonisolated struct Key: Equatable, Sendable {
    var keyID: String
    var teamID: String
  }

  nonisolated struct Device: Equatable, Identifiable, Sendable {
    nonisolated enum Status: Equatable, Sendable {
      case getsThem
      case turnedOff
      case ended(reason: String)
    }

    var id: UUID
    var name: String
    var status: Status
  }

  var key: Key?
  var devices: [Device]
}

nonisolated extension PushSettings.Device {
  init(_ device: PairedDevice) {
    let ended = device.pushEnd.map { Status.ended(reason: $0.reason) } ?? .turnedOff
    self.init(id: device.id, name: device.name, status: device.push == nil ? ended : .getsThem)
  }
}

nonisolated struct PushSettingsClient: Sendable {
  var load: @Sendable () async throws -> PushSettings
  var checkFile: @Sendable (URL) async throws -> Void
  var addKey: @Sendable (_ file: URL, _ keyID: String, _ teamID: String) async throws -> Void
  var removeKey: @Sendable () async throws -> Void
}

nonisolated extension PushSettingsClient: TestDependencyKey {
  static let testValue = PushSettingsClient(
    load: unimplemented("PushSettingsClient.load"),
    checkFile: unimplemented("PushSettingsClient.checkFile"),
    addKey: unimplemented("PushSettingsClient.addKey"),
    removeKey: unimplemented("PushSettingsClient.removeKey"))
}

nonisolated extension DependencyValues {
  var pushSettingsClient: PushSettingsClient {
    get { self[PushSettingsClient.self] }
    set { self[PushSettingsClient.self] = newValue }
  }
}

@Reducer
struct PushSettingsFeature {
  static let refreshInterval: Duration = .seconds(5)

  struct Draft: Equatable {
    var file: URL
    var keyID = ""
    var teamID = ""
    var failure: String?
    var isAdding = false

    var isComplete: Bool { ApplePushKey.isID(keyID) && ApplePushKey.isID(teamID) && !isAdding }
  }

  @ObservableState
  struct State: Equatable {
    var settings: PushSettings?
    var failure: String?
    var loadFailure: String?
    var draft: Draft?
    @Shared(.pushKeyAnswer) var keyAnswer
    @Shared(.pushRefusals) var refusals
    @Presents var alert: AlertState<Action.Alert>?

    /// What Apple refused for a device that still wants notifications.
    func refusal(of device: PushSettings.Device) -> PushRefusals.Refusal? {
      device.status == .getsThem ? refusals[device.id] : nil
    }

    var lastRefusal: Date? { settings?.devices.compactMap { refusal(of: $0)?.date }.max() }

    mutating func forgetApplesAnswers() {
      $keyAnswer.withLock { $0 = nil }
      $refusals.withLock { $0 = PushRefusals() }
    }
  }

  enum Action {
    case task
    case loaded(Result<PushSettings, any Error>)
    case fileChosen(Result<URL, any Error>)
    case fileChecked(URL, Result<Void, any Error>)
    case keyIDChanged(String)
    case teamIDChanged(String)
    case cancelTapped
    case addTapped
    case added(Result<Void, any Error>)
    case removeKeyTapped
    case removed(Result<Void, any Error>)
    case alert(PresentationAction<Alert>)

    @CasePathable
    enum Alert: Equatable {
      case confirmRemoveKey
    }
  }

  private nonisolated enum CancelID: Hashable, Sendable {
    case refresh
  }

  @Dependency(\.pushSettingsClient) private var client
  @Dependency(\.continuousClock) private var clock

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        return .run { [client, clock] send in
          while !Task.isCancelled {
            await send(.loaded(Result { try await client.load() }))
            try await clock.sleep(for: Self.refreshInterval)
          }
        }
        .cancellable(id: CancelID.refresh, cancelInFlight: true)

      case .loaded(.success(let settings)):
        state.settings = settings
        state.loadFailure = nil
        return .none

      case .loaded(.failure(let error)):
        state.loadFailure = error.localizedDescription
        return .none

      case .fileChosen(.failure(let error)), .removed(.failure(let error)):
        state.failure = error.localizedDescription
        return .none

      case .fileChosen(.success(let file)):
        state.failure = nil
        return .run { [client] send in
          await send(.fileChecked(file, Result { try await client.checkFile(file) }))
        }

      case .fileChecked(let file, .success):
        let keyID = ApplePushKey.keyID(inFileName: file.lastPathComponent) ?? ""
        state.draft = Draft(file: file, keyID: keyID, teamID: state.settings?.key?.teamID ?? "")
        return .none

      case .fileChecked(_, .failure(let error)):
        state.failure = error.localizedDescription
        return .none

      case .keyIDChanged(let text):
        state.draft?.keyID = Self.id(text)
        return .none

      case .teamIDChanged(let text):
        state.draft?.teamID = Self.id(text)
        return .none

      case .cancelTapped:
        state.draft = nil
        return .none

      case .addTapped:
        guard let draft = state.draft, draft.isComplete else { return .none }
        state.draft?.isAdding = true
        state.draft?.failure = nil
        return .run { [client] send in
          await send(.added(Result { try await client.addKey(draft.file, draft.keyID, draft.teamID) }))
        }

      case .added(.success):
        state.draft = nil
        state.forgetApplesAnswers()
        return .send(.task)

      case .added(.failure(let error)):
        state.draft?.isAdding = false
        state.draft?.failure = error.localizedDescription
        return .none

      case .removeKeyTapped:
        state.failure = nil
        state.alert = .removePushKey
        return .none

      case .alert(.presented(.confirmRemoveKey)):
        return .run { [client] send in
          await send(.removed(Result { try await client.removeKey() }))
        }

      case .alert:
        return .none

      case .removed(.success):
        state.forgetApplesAnswers()
        return .send(.task)
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private static func id(_ text: String) -> String {
    String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(10))
  }
}

extension AlertState where Action == PushSettingsFeature.Action.Alert {
  static var removePushKey: AlertState {
    AlertState {
      TextState("Remove Apple's key?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmRemoveKey) {
        TextState("Remove")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState("This Mac sends no more notifications until you give it a key again.")
    }
  }
}

/// What Settings says about the key and the devices.
nonisolated enum PushSettingsText {
  static func key(
    _ answer: PushKeyAnswer?, lastRefusal: Date? = nil, locale: Locale = .current, timeZone: TimeZone = .current
  ) -> String {
    func text(_ date: Date) -> String { when(date, locale, timeZone) }
    guard let answer else {
      return lastRefusal == nil
        ? "Not used yet. The first notification shows whether Apple takes it."
        : "Apple has taken no notification yet. Why is shown below, beside the device."
    }
    if let refusal = answer.refusal { return "Apple refused it on \(text(answer.date)): \(reason(refusal))" }
    guard let lastRefusal, lastRefusal >= answer.date else {
      return "Works. Apple last took it on \(text(answer.date))."
    }
    return "Apple last took a notification on \(text(answer.date)) and has refused one since. "
      + "Why is shown below, beside the device."
  }

  static func device(
    _ status: PushSettings.Device.Status, _ refusal: PushRefusals.Refusal? = nil, locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    switch status {
    case .getsThem:
      refusal.map {
        "Apple refused a notification on \(when($0.date, locale, timeZone)): \(why($0.reason)) (\($0.reason))"
      } ?? "Gets notifications"
    case .turnedOff: "Off. Turn notifications on in the Kage app on the device."
    case .ended(let reason):
      "Off: Apple no longer reaches the app there (\(reason)). Open the Kage app on the device."
    }
  }

  private static func when(_ date: Date, _ locale: Locale, _ timeZone: TimeZone) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
  }

  private static func why(_ reason: String) -> String {
    switch reason {
    case "BadTopic", "TopicDisallowed", "MissingTopic":
      "the key may not send to the Kage app. Make one in the developer account that signs the app."
    case "PayloadTooLarge": "it was too large."
    case "Forbidden": "Apple doesn't allow it with this key."
    default: "Kage sent it in a way Apple doesn't understand. Look for a newer version of Kage."
    }
  }

  private static func reason(_ refusal: String) -> String {
    switch refusal {
    case "InvalidProviderToken":
      "the key, the key ID and the team ID don't belong together, or the key was revoked."
    case "BadEnvironmentKeyInToken", "BadEnvironmentKeyIdInToken":
      "the key isn't for the kind of app on your device. Make one for Sandbox & Production."
    default: "\(refusal)."
    }
  }
}
