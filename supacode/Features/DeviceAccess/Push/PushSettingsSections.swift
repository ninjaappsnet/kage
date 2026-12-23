import ComposableArchitecture
import SwiftUI
import UniformTypeIdentifiers

struct PushSettingsSections: View {
  @State private var store = Store(initialState: PushSettingsFeature.State()) { PushSettingsFeature() }

  var body: some View {
    PushSettingsContent(store: store)
      .modifier(PushSettingsDebugTrigger(store: store))
  }
}

struct PushSettingsContent: View {
  @Bindable var store: StoreOf<PushSettingsFeature>
  @State private var isChoosing = false

  var body: some View {
    Section {
      if let failure = store.failure ?? store.loadFailure {
        Label(failure, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      if store.draft != nil {
        PushKeyDraftView(store: store)
      } else if let key = store.settings?.key {
        PushKeyRow(store: store, key: key)
      } else if store.settings != nil {
        PushKeySteps { isChoosing = true }
      }
    } header: {
      Text("Notifications")
    } footer: {
      Text(
        """
        Kage tells your iPhone or iPad when Claude has a question, needs your permission, finishes or stops with an \
        error, in Claude's own words, which can name a command or a file. This Mac sends that through Apple, encrypted \
        so that only your device can read it.
        """
      )
    }
    .task { await store.send(.task).finish() }
    .alert($store.scope(state: \.alert, action: \.alert))
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { store.send(.fileChosen($0)) }
    if let devices = store.settings?.devices, !devices.isEmpty {
      Section("Who Gets Notifications") {
        ForEach(devices) { device in
          LabeledContent(device.name) {
            Text(PushSettingsText.device(device.status, store.state.refusal(of: device)))
              .multilineTextAlignment(.trailing)
          }
        }
      }
    }
  }
}

private struct PushKeySteps: View {
  let choose: () -> Void

  private static let keys = URL(string: "https://developer.apple.com/account/resources/authkeys/list")!

  var body: some View {
    Text("Apple wants a key from the developer account that signs the Kage app on your device.")
      .fixedSize(horizontal: false, vertical: true)
    LabeledContent {
      Link("Open Apple Developer", destination: Self.keys)
        .help("Open the list of keys in your Apple developer account")
    } label: {
      PushKeyStep(number: 1, title: "Make a key", detail: "Turn on Apple Push Notifications service (APNs) for it.")
    }
    PushKeyStep(
      number: 2, title: "Download it",
      detail: "Apple hands the file out once. Its name is like AuthKey_ABC123DEFG.p8.")
    LabeledContent {
      Button("Choose Key File…", action: choose)
        .help("Choose the .p8 file Apple gave you")
    } label: {
      PushKeyStep(
        number: 3, title: "Give it to Kage",
        detail: "Kage copies the key into this Mac's Keychain and doesn't need the file afterwards.")
    }
  }
}

private struct PushKeyStep: View {
  let number: Int
  let title: String
  let detail: String

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text("\(number).")
        .monospacedDigit()
        .foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(detail)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

private struct PushKeyDraftView: View {
  let store: StoreOf<PushSettingsFeature>

  private var draft: PushSettingsFeature.Draft? { store.draft }

  var body: some View {
    LabeledContent("Key File", value: draft?.file.lastPathComponent ?? "")
    field(
      "Key ID", prompt: "ABC123DEFG", help: "The ten letters and digits in the file's name",
      text: Binding(get: { draft?.keyID ?? "" }, set: { store.send(.keyIDChanged($0)) }))
    field(
      "Team ID", prompt: "ABCDE12345", help: "In your Apple developer account under Membership details",
      text: Binding(get: { draft?.teamID ?? "" }, set: { store.send(.teamIDChanged($0)) }))
    Text("You find the team ID in your Apple developer account under Membership details.")
      .font(.callout)
      .foregroundStyle(.secondary)
    if let failure = draft?.failure {
      Label(failure, systemImage: "exclamationmark.triangle")
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
    }
    HStack {
      Spacer()
      Button("Cancel") { store.send(.cancelTapped) }
        .help("Don't add this key")
      Button("Add Key") { store.send(.addTapped) }
        .disabled(draft?.isComplete != true)
        .help("Copy the key into this Mac's Keychain")
    }
  }

  private func field(_ title: String, prompt: String, help: String, text: Binding<String>) -> some View {
    TextField(text: text, prompt: Text(prompt)) { Text(title).monospaced(false) }
      .monospaced()
      .onSubmit { store.send(.addTapped) }
      .help(help)
  }
}

private struct PushKeyRow: View {
  let store: StoreOf<PushSettingsFeature>
  let key: PushSettings.Key

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Apple's key \(Text(key.keyID).monospaced()) of team \(Text(key.teamID).monospaced())")
        Label(PushSettingsText.key(store.keyAnswer, lastRefusal: store.lastRefusal), systemImage: symbol)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Button("Remove…", role: .destructive) { store.send(.removeKeyTapped) }
        .help("Take Apple's key out of this Mac's Keychain")
    }
  }

  private var symbol: String {
    guard let answer = store.keyAnswer else {
      return store.lastRefusal == nil ? "questionmark.circle" : "exclamationmark.triangle"
    }
    let works = answer.refusal == nil && (store.lastRefusal ?? .distantPast) < answer.date
    return works ? "checkmark.circle" : "exclamationmark.triangle"
  }
}
