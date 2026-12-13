import Foundation

nonisolated enum DeviceAccessSummary {
  static let text = "View · Typing with Face ID"

  static func added(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
  }
}
