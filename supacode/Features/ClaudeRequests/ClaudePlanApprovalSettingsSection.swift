import ComposableArchitecture
import Sharing
import SwiftUI

struct ClaudePlanApprovalSettingsSection: View {
  @SharedReader(.sendsClaudesPlansBackFromDevices) private var sendsBack
  @SharedReader(.approvesClaudesPlansFromDevices) private var approves

  private var isOn: Bool { sendsBack && approves }

  var body: some View {
    Section {
      Toggle(ClaudePlanApprovalWords.name, isOn: Binding(get: { isOn }, set: { ClaudePlanSwitches.approve($0) }))
        .help(ClaudePlanApprovalWords.help(isOffered: sendsBack))
        .disabled(!sendsBack)
    } footer: {
      ClaudeSwitchParagraphs(paragraphs: [ClaudePlanApprovalWords.explanation])
    }
    if isOn { ClaudeModeAfterApprovalSection() }
  }
}

private struct ClaudeModeAfterApprovalSection: View {
  @SharedReader(.claudesModeAfterApproval) private var mode
  @Dependency(\.claudePlanVersions) private var versions
  @State private var tried: [String] = []
  @State private var installed: String?

  var body: some View {
    Section {
      Picker(
        ClaudePlanApprovalWords.choice, selection: Binding(get: { mode }, set: { ClaudePlanSwitches.goOn(in: $0) })
      ) {
        ForEach(ClaudeModeAfterPlan.allCases, id: \.self) { mode in
          VStack(alignment: .leading, spacing: 2) {
            Text(mode.choice)
            Text(mode.inShort)
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          .tag(mode)
        }
      }
      .pickerStyle(.radioGroup)
      .help("What Claude may do without asking once a plan was approved from any of your devices")
      .task(id: mode) {
        tried = versions.tried()
        installed = nil
        if mode.needsATriedVersion { installed = await versions.installed() }
      }
    } footer: {
      ClaudeSwitchParagraphs(
        paragraphs: ClaudePlanApprovalWords.below(mode, tried: tried, installed: installed))
    }
  }
}
