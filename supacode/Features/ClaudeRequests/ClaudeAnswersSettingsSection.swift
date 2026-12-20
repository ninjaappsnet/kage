import Sharing
import SwiftUI

/// The switch of Settings → iPhone & iPad that lets paired devices answer Claude's questions.
struct ClaudeAnswersSettingsSection: View {
  @Shared(.answersClaudeFromDevices) private var isOn

  var body: some View {
    Section {
      Toggle("Answer Claude from your devices", isOn: Binding($isOn))
        .help("Show Claude's questions in the Kage app on your paired devices and take the answers given there")
    } footer: {
      Text(Self.explanation)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  static let explanation = """
    When Claude asks you a question, the Kage app shows it and can send your answer. The question also stays in the \
    terminal, and whichever answer comes first counts. This works for Claude started in terminals you open from now \
    on. Permissions and plans are still decided on this Mac or in the terminal. Claude Code's own settings aren't \
    changed, and turning this off stops it at once.
    """
}
