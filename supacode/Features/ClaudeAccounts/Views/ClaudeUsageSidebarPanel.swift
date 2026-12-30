import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// Slim footer at the bottom of the sidebar listing every Claude account's
/// weekly plan usage as one line each: name, a thin bar and the percentage.
/// The reset time and what is left until then sit in each line's tooltip and
/// in the detail popover the heading opens. Shown while View → Show Claude
/// Usage in Sidebar is on; dismissing turns that off. Drawn on the bar
/// material, so sidebar rows never show through it. Keeps the numbers fresh
/// only while on screen (`usagePanelAppeared`).
struct ClaudeUsageSidebarPanel: View {
  let store: StoreOf<ClaudeAccountsFeature>
  @Shared(.claudeUsageSidebarPanelVisible) private var isVisible: Bool
  @State private var isDetailPresented = false

  var body: some View {
    if isVisible {
      ClaudeUsageSidebarFooter(
        accounts: accounts,
        toggleDetail: { isDetailPresented.toggle() },
        hide: { $isVisible.withLock { $0 = false } }
      )
      .popover(isPresented: $isDetailPresented, arrowEdge: .trailing) {
        ClaudeUsageSidebarDetail(accounts: accounts)
      }
      .task {
        store.send(.usagePanelAppeared)
      }
      .onDisappear {
        store.send(.usagePanelDisappeared)
      }
    }
  }

  private var accounts: [ClaudeUsageAccountLine] {
    Self.accountLines(
      accounts: store.file.allAccounts,
      statuses: store.statuses,
      usages: store.usages,
      usageFailures: store.usageFailures,
      nameOnThisMac: { store.state.nameOnThisMac(of: $0) },
      logIn: { store.send(.logInAgainTapped($0)) }
    )
  }

  static func accountLines(
    accounts: [ClaudeAccount],
    statuses: [ClaudeAccountID: ClaudeAccountsFeature.StatusEntry],
    usages: [ClaudeAccountID: ClaudeAccountsFeature.UsageSnapshot],
    usageFailures: [ClaudeAccountID: ClaudeUsageError],
    nameOnThisMac: (ClaudeAccount) -> String = { $0.name },
    logIn: @escaping (ClaudeAccountID) -> Void
  ) -> [ClaudeUsageAccountLine] {
    accounts.map { account in
      let status = statuses[account.id]
      let failure = usageFailures[account.id]
      return ClaudeUsageAccountLine(
        account: account,
        weekly: usages[account.id]?.usage?.sevenDay,
        status: status,
        usageFailure: failure,
        logIn: needsLogin(status: status, usageFailure: failure) ? { logIn(account.id) } : nil,
        nameOnThisMac: nameOnThisMac(account)
      )
    }
  }

  static func placeholder(
    status: ClaudeAccountsFeature.StatusEntry?,
    usageFailure: ClaudeUsageError?
  ) -> String {
    switch (status, usageFailure) {
    case (.loaded(let status), _) where !status.loggedIn: "Logged out"
    // The login is fine; Kage has Claude Code renew the short-lived token Kage
    // reads on each refresh (`ClaudeAccessTokenRenewal`) until it works.
    case (.loaded, .tokenExpired): "Access token expired, renewing…"
    case (.loaded, .httpStatus(let code)): "Usage unavailable (HTTP \(code))"
    case (.loaded, .notLoggedIn): "Logged out"
    case (.loaded, nil): "Usage unavailable"
    case (.failed, _): "Status unavailable"
    case (.loading, _), (nil, _): "Checking…"
    }
  }

  static func detailPlaceholder(
    status: ClaudeAccountsFeature.StatusEntry?,
    usageFailure: ClaudeUsageError?
  ) -> String {
    needsLogin(status: status, usageFailure: usageFailure)
      ? loggedOutOnThisMac : placeholder(status: status, usageFailure: usageFailure)
  }

  static func lineHelp(
    name: String,
    status: ClaudeAccountsFeature.StatusEntry?,
    usageFailure: ClaudeUsageError?
  ) -> String {
    if needsLogin(status: status, usageFailure: usageFailure) {
      return "\(name): \(loggedOutOnThisMac). Each Mac has its own Claude login."
    }
    let line = "\(name): \(placeholder(status: status, usageFailure: usageFailure))"
    guard case .failed(let reason) = status, let first = firstLine(of: reason) else { return line }
    return "\(line). \(first)"
  }

  private static let loggedOutOnThisMac = "Logged out on this Mac"
  private static let reasonLimit = 200

  private static func firstLine(of reason: String) -> String? {
    reason.split(whereSeparator: \.isNewline)
      .lazy
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { !$0.isEmpty }
      .map { String($0.prefix(reasonLimit)) }
  }

  /// How close an account is to its weekly limit, which tints its bar.
  enum Level: Equatable {
    case normal
    case high
    case critical
  }

  static func level(percentUsed: Double) -> Level {
    if percentUsed >= 90 { return .critical }
    if percentUsed >= 75 { return .high }
    return .normal
  }

  /// The compact line's tooltip: the usage, plus the reset time and what is
  /// left until then, which the line itself leaves out.
  static func compactHelp(name: String, weekly: ClaudeUsage.Window, now: Date) -> String {
    let usage = "\(name): \(weekly.percentLabel) of the weekly limit used."
    guard let resetsAt = weekly.resetsAt, let left = weekly.timeUntilReset(now: now) else { return usage }
    return "\(usage) Resets \(resetsAt.formatted(resetFormat)) · \(left) left."
  }

  /// "Mon 17 Nov 14:00", in the user's locale.
  static let resetFormat = Date.FormatStyle.dateTime
    .weekday(.abbreviated).day().month(.abbreviated).hour().minute()

  /// Whether the row offers "Log In": the login itself lapsed (or was ended).
  static func needsLogin(status: ClaudeAccountsFeature.StatusEntry?, usageFailure: ClaudeUsageError?) -> Bool {
    switch (status, usageFailure) {
    case (.loaded(let status), _) where !status.loggedIn: true
    case (.loaded, .notLoggedIn): true
    default: false
    }
  }
}

struct ClaudeUsageAccountLine: Identifiable {
  let account: ClaudeAccount
  let weekly: ClaudeUsage.Window?
  let status: ClaudeAccountsFeature.StatusEntry?
  let usageFailure: ClaudeUsageError?
  let logIn: (() -> Void)?
  var nameOnThisMac: String?

  var id: ClaudeAccountID { account.id }

  var help: String {
    ClaudeUsageSidebarPanel.lineHelp(
      name: nameOnThisMac ?? account.name, status: status, usageFailure: usageFailure)
  }

  func usageHelp(now: Date) -> String {
    weekly.map { ClaudeUsageSidebarPanel.compactHelp(name: nameOnThisMac ?? account.name, weekly: $0, now: now) }
      ?? help
  }
}

struct ClaudeUsageSidebarFooter: View {
  let accounts: [ClaudeUsageAccountLine]
  let toggleDetail: () -> Void
  let hide: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Button(action: toggleDetail) {
          Label("Claude Usage", systemImage: "gauge.with.dots.needle.33percent")
            .appFont(.caption, weight: .semibold)
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show when each account's weekly limit resets")
        Spacer(minLength: 4)
        Button(action: hide) {
          Image(systemName: "xmark")
            .imageScale(.small)
            .foregroundStyle(.tertiary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hide Claude Usage")
        .help("Hide Claude Usage (View → Show Claude Usage in Sidebar brings it back)")
      }
      // The lines open the detail too; "Log In" inside stays its own button.
      Button(action: toggleDetail) {
        TimelineView(.everyMinute) { context in
          ClaudeUsageLinesLayout {
            ForEach(accounts) { line in
              ClaudeUsageCompactLine(
                name: line.account.name,
                weekly: line.weekly,
                placeholder: ClaudeUsageSidebarPanel.placeholder(
                  status: line.status, usageFailure: line.usageFailure),
                help: line.help,
                rowHelp: line.usageHelp(now: context.date),
                logIn: line.logIn
              )
            }
          }
          .contentShape(.rect)
        }
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.bar)
    .overlay(alignment: .top) { Divider() }
  }
}

struct ClaudeUsageSidebarDetail: View {
  let accounts: [ClaudeUsageAccountLine]

  var body: some View {
    TimelineView(.everyMinute) { context in
      VStack(alignment: .leading, spacing: 10) {
        ForEach(accounts) { line in
          ClaudeUsageSidebarRow(
            name: line.account.name,
            weekly: line.weekly,
            placeholder: ClaudeUsageSidebarPanel.detailPlaceholder(
              status: line.status, usageFailure: line.usageFailure),
            help: line.help,
            now: context.date,
            logIn: line.logIn
          )
        }
      }
      .padding(14)
      .frame(width: 280, alignment: .leading)
    }
  }
}

private struct ClaudeUsageSidebarRow: View {
  let name: String
  let weekly: ClaudeUsage.Window?
  let placeholder: String
  let help: String
  let now: Date
  let logIn: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .firstTextBaseline) {
        Text(name)
          .appFont(.caption)
          .fontWeight(.medium)
          .lineLimit(1)
        Spacer(minLength: 4)
        if let weekly {
          Text(weekly.percentLabel)
            .appFont(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }
      if let weekly {
        ProgressView(value: min(max(weekly.percentUsed, 0), 100), total: 100)
          .progressViewStyle(.linear)
          .tint(ClaudeUsageSidebarPanel.level(percentUsed: weekly.percentUsed).tint)
          .accessibilityLabel("\(name) weekly limit used")
          .accessibilityValue(weekly.percentLabel)
        if let resetsAt = weekly.resetsAt, let left = weekly.timeUntilReset(now: now) {
          Text("Resets \(resetsAt.formatted(ClaudeUsageSidebarPanel.resetFormat)) · \(left) left")
            .appFont(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      } else {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(placeholder)
            .appFont(.caption2)
            .foregroundStyle(.secondary)
            .help(help)
            .accessibilityLabel(help)
          if let logIn {
            Button("Log In", action: logIn)
              .buttonStyle(.link)
              .appFont(.caption2)
              .help("Log \(name) in to Claude again (opens Settings → Claude Accounts)")
          }
        }
      }
    }
  }
}

/// One account in the compact footer: name, thin bar, percentage, as cells of
/// `ClaudeUsageLinesLayout` so the bars line up. Without usage, the reason (and
/// "Log In" when the login lapsed) takes the bar's place.
private struct ClaudeUsageCompactLine: View {
  let name: String
  let weekly: ClaudeUsage.Window?
  let placeholder: String
  let help: String
  let rowHelp: String
  let logIn: (() -> Void)?

  var body: some View {
    Text(name)
      .appFont(.caption, weight: .medium)
      .lineLimit(1)
      .truncationMode(.tail)
      .claudeUsageCell(.name, help: rowHelp)
    if let weekly {
      ProgressView(value: min(max(weekly.percentUsed, 0), 100), total: 100)
        .progressViewStyle(.linear)
        .controlSize(.mini)
        .tint(ClaudeUsageSidebarPanel.level(percentUsed: weekly.percentUsed).tint)
        .accessibilityLabel("\(name) weekly limit used")
        .accessibilityValue(weekly.percentLabel)
        .claudeUsageCell(.bar, help: rowHelp)
      Text(weekly.percentLabel)
        .appFont(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .claudeUsageCell(.percent, help: rowHelp)
    } else {
      HStack(spacing: 6) {
        Text(placeholder)
          .appFont(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .accessibilityLabel(help)
        if let logIn {
          Button("Log In", action: logIn)
            .buttonStyle(.link)
            .appFont(.caption2)
            .fixedSize()
            .help("Log \(name) in to Claude again (opens Settings → Claude Accounts)")
        }
      }
      .claudeUsageCell(.status, help: rowHelp)
    }
  }
}

private struct ClaudeUsageLinesLayout: Layout {
  enum Column {
    case name, bar, percent, status
  }

  struct ColumnKey: LayoutValueKey {
    static let defaultValue = Column.name
  }

  private static let columnSpacing: CGFloat = 8
  private static let rowSpacing: CGFloat = 4
  private static let smallestBar: CGFloat = 40
  private static let smallestNameShare: CGFloat = 0.3

  private struct Widths {
    var name: CGFloat
    var bar: CGFloat
    var percent: CGFloat
  }

  private func rows(of subviews: Subviews) -> [[LayoutSubview]] {
    subviews.reduce(into: []) { rows, subview in
      if subview[ColumnKey.self] == .name || rows.isEmpty {
        rows.append([subview])
      } else {
        rows[rows.count - 1].append(subview)
      }
    }
  }

  private func idealWidth(_ column: Column, in row: [LayoutSubview]) -> CGFloat? {
    row.first { $0[ColumnKey.self] == column }?.sizeThatFits(.unspecified).width
  }

  private func widths(of rows: [[LayoutSubview]], in width: CGFloat) -> Widths {
    let spacing = Self.columnSpacing
    let percent = rows.compactMap { idealWidth(.percent, in: $0) }.max() ?? 0
    let rooms = rows.map { row in
      idealWidth(.status, in: row).map { width - spacing - $0 }
        ?? width - Self.smallestBar - 2 * spacing - percent
    }
    let room = max(rooms.min() ?? width, width * Self.smallestNameShare)
    let name = min(rows.compactMap { idealWidth(.name, in: $0) }.max() ?? 0, room)
    let bar = max(width - name - 2 * spacing - percent, Self.smallestBar)
    return Widths(name: name, bar: bar, percent: percent)
  }

  private func height(of row: [LayoutSubview]) -> CGFloat {
    row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
  }

  private struct Cell {
    var span: ClosedRange<CGFloat>
    var anchor: UnitPoint = .leading
  }

  private func frame(of column: Column, in bounds: CGRect, widths: Widths) -> Cell {
    let second = bounds.minX + widths.name + Self.columnSpacing
    switch column {
    case .name:
      return Cell(span: bounds.minX...bounds.minX + widths.name)
    case .bar:
      return Cell(span: second...second + widths.bar)
    case .percent:
      let start = second + widths.bar + Self.columnSpacing
      return Cell(span: start...start + widths.percent, anchor: .trailing)
    case .status:
      return Cell(span: second...max(second, bounds.maxX))
    }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(of: subviews)
    let height = rows.map(height(of:)).reduce(0, +) + Self.rowSpacing * CGFloat(max(rows.count - 1, 0))
    if let width = proposal.width, width.isFinite {
      return CGSize(width: width, height: height)
    }
    let ideal = [Column.name, .percent].map { column in
      rows.compactMap { idealWidth(column, in: $0) }.max() ?? 0
    }
    let width = ideal.reduce(0, +) + Self.smallestBar + 2 * Self.columnSpacing
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let rows = rows(of: subviews)
    let widths = widths(of: rows, in: bounds.width)
    var top = bounds.minY
    for row in rows {
      let height = height(of: row)
      let middle = top + height / 2
      for subview in row {
        let cell = frame(of: subview[ColumnKey.self], in: bounds, widths: widths)
        subview.place(
          at: CGPoint(x: cell.anchor == .trailing ? cell.span.upperBound : cell.span.lowerBound, y: middle),
          anchor: cell.anchor,
          proposal: ProposedViewSize(width: cell.span.upperBound - cell.span.lowerBound, height: height))
      }
      top += height + Self.rowSpacing
    }
  }
}

extension View {
  fileprivate func claudeUsageCell(_ column: ClaudeUsageLinesLayout.Column, help: String) -> some View {
    self.help(help).layoutValue(key: ClaudeUsageLinesLayout.ColumnKey.self, value: column)
  }
}

extension ClaudeUsageSidebarPanel.Level {
  var tint: Color {
    switch self {
    case .normal: .accentColor
    case .high: .orange
    case .critical: .red
    }
  }
}
