import Foundation

enum DeviceRowLine: Hashable {
  case name(String)
  case access(String)
  case added(String)

  static func lines(
    for device: PairedDevice, locale: Locale = .current, timeZone: TimeZone = .current
  ) -> [DeviceRowLine] {
    [
      .name(device.name),
      .access(DeviceAccessSummary.text),
      .added("Added \(DeviceAccessSummary.added(device.addedAt, locale: locale, timeZone: timeZone))"),
    ]
  }
}

enum DeviceAddPart: Hashable {
  case addButton(isEnabled: Bool)
  case qrCode(inviteText: String)
  case scanHint
  case countdown(until: Date)
  case codeField
  case failure(String)
  case dismissButton(isClosed: Bool, isEnabled: Bool)
}

extension DeviceSettingsFeature.State {
  var addParts: [DeviceAddPart] {
    pairing?.parts ?? [.addButton(isEnabled: canAddDevice)] + (addFailure.map { [.failure($0)] } ?? [])
  }
}

extension DeviceSettingsFeature.Pairing {
  var parts: [DeviceAddPart] {
    let open: [DeviceAddPart] = [
      .qrCode(inviteText: offer.inviteText), .scanHint, .countdown(until: offer.expiresAt), .codeField,
    ]
    return (isClosed ? [] : open) + (failure.map { [.failure($0)] } ?? [])
      + [.dismissButton(isClosed: isClosed, isEnabled: !isClosing)]
  }
}
