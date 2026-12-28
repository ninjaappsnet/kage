import ComposableArchitecture
import SwiftUI

struct DeviceSettingsView: View {
  @Bindable var store: StoreOf<DeviceSettingsFeature>

  var body: some View {
    Form {
      Section {
        Text(
          """
          iPhones and iPads that have the Kage app can see this Mac's projects and tabs. Each device has a view key \
          and a typing key; typing needs Face ID on the device. Removing a device ends its access and its open \
          connections.
          """
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
      devicesSection
      addSection
      PushSettingsSections()
      ClaudeAnswersSettingsSection()
      ClaudeCommandsSettingsSection()
      ClaudeChangesSettingsSection()
      ClaudePlansSettingsSection()
      ClaudePlanApprovalSettingsSection()
    }
    .formStyle(.grouped)
    .task { store.send(.task) }
    .alert($store.scope(state: \.alert, action: \.alert))
  }

  private var devicesSection: some View {
    Section("Paired Devices") {
      if let failure = store.listFailure {
        Label(failure, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      if store.devices.isEmpty {
        Text("No devices are paired yet.")
          .foregroundStyle(.secondary)
      }
      ForEach(store.devices, id: \.id) { device in
        DeviceSettingsRow(device: device) { store.send(.removeTapped(device)) }
      }
    }
  }

  private var addSection: some View {
    Section("Add Device") {
      if store.pairing == nil {
        addParts
      } else {
        VStack(alignment: .leading, spacing: 12) { addParts }
      }
    }
  }

  private var addParts: some View {
    ForEach(store.addParts, id: \.self) { part in
      DeviceAddPartView(part: part, store: store)
    }
  }
}

private struct DeviceSettingsRow: View {
  let device: PairedDevice
  let remove: () -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(DeviceRowLine.lines(for: device), id: \.self) { line in
          switch line {
          case .name(let text):
            Text(text)
              .font(.headline)
          case .access(let text):
            Text(text)
              .font(.callout)
              .foregroundStyle(.secondary)
          case .added(let text):
            Text(text)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }
      Spacer()
      Button("Remove…", role: .destructive, action: remove)
        .help("Take \(device.name)'s access to this Mac away")
    }
  }
}

private struct DeviceAddPartView: View {
  let part: DeviceAddPart
  let store: StoreOf<DeviceSettingsFeature>

  var body: some View {
    switch part {
    case .addButton(let isEnabled):
      Button("Add Device") { store.send(.addDeviceTapped) }
        .disabled(!isEnabled)
        .help("Open a pairing window for five minutes and show a QR code for the Kage app to scan")
    case .qrCode(let inviteText):
      DevicePairingQRCodeView(inviteText: inviteText)
    case .scanHint:
      Text("Open the Kage app on your iPhone or iPad and scan this code. The app then shows a 6-digit code.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    case .countdown(let end):
      Text("Closes in \(end, style: .timer)")
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
    case .codeField:
      DevicePairingCodeField(store: store)
    case .failure(let text):
      Label(text, systemImage: "exclamationmark.triangle")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    case .dismissButton(let isClosed, let isEnabled):
      Button(isClosed ? "Done" : "Cancel") { store.send(.cancelTapped) }
        .disabled(!isEnabled)
        .help(isClosed ? "Dismiss this pairing window" : "Close the pairing window without adding a device")
    }
  }
}

private struct DevicePairingCodeField: View {
  let store: StoreOf<DeviceSettingsFeature>

  private var code: String { store.pairing?.code ?? "" }
  private var isConfirming: Bool { store.pairing?.isConfirming == true }

  var body: some View {
    HStack {
      TextField("6-digit code", text: Binding(get: { code }, set: { store.send(.codeChanged($0)) }))
        .font(.title3.monospaced())
        .frame(maxWidth: 160)
        .disabled(isConfirming)
        .onSubmit { store.send(.confirmTapped) }
        .help("Type the code the device shows")
      Button("Confirm") { store.send(.confirmTapped) }
        .disabled(code.count != DevicePairingCode.length || isConfirming)
        .help("Add the device that shows this code")
      if isConfirming {
        ProgressView()
          .controlSize(.small)
      }
    }
  }
}

private struct DevicePairingQRCodeView: View {
  let inviteText: String

  var body: some View {
    if let image = DevicePairingQRCode.image(for: inviteText) {
      Image(nsImage: image)
        .interpolation(.none)
        .resizable()
        .scaledToFit()
        .frame(width: 240, height: 240)
        .accessibilityLabel("Pairing QR code")
    } else {
      Label("The QR code couldn't be made.", systemImage: "exclamationmark.triangle")
        .foregroundStyle(.secondary)
    }
  }
}
