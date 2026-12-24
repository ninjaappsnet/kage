import Sharing
import SwiftUI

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
    on. This switch is only about questions: commands and file changes each have their own below, and plans and every \
    other permission are decided on this Mac or in the terminal. Claude Code's own settings aren't changed, and \
    turning this off stops it at once.
    """
}

private struct ClaudeSwitchParagraphs: View {
  let paragraphs: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(paragraphs, id: \.self) { paragraph in
        Text(paragraph)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(.callout)
    .foregroundStyle(.secondary)
  }
}

struct ClaudeCommandsSettingsSection: View {
  @Shared(.allowsClaudesCommandsFromDevices) private var isOn

  var body: some View {
    Section {
      Toggle("Allow Claude's commands from your devices", isOn: Binding($isOn))
        .help("Show the shell commands Claude asks permission for in the Kage app, to allow or refuse them there")
    } footer: {
      ClaudeSwitchParagraphs(paragraphs: Self.explanation)
    }
  }

  static let explanation = [
    """
    When Claude asks for permission to run a shell command, the Kage app shows the whole command, the folder it runs \
    in and what Claude says about it. Allow Once lets Claude run that one command on this Mac, with everything you \
    may do here. Don't Allow refuses it. Both work only while typing is unlocked on the \
    device: that takes Face ID, and it locks again 5 minutes after the last use. No lasting permission is ever given. \
    The prompt also stays in the terminal, and whichever answer comes first counts. This works only while Claude \
    asks each time: in its other modes, such as plan or accept edits, the app only says what Claude wants and offers \
    the terminal, as before. It also needs Claude started in terminals you open from now on.
    """,
    """
    After you turn this off, no command can be allowed from a device any more; one you allowed before still runs.
    """,
  ]
}

struct ClaudeChangesSettingsSection: View {
  static let name = "Allow Claude's file changes from your devices"
  static let help = "Show the file changes Claude asks permission for in the Kage app, to allow or refuse them there"
  static let explanation = [
    """
    When Claude asks for permission to change or create a file, Kage reads that file on this Mac and sends the Kage \
    app on your paired devices its full path, every line that goes or comes, and three lines around each change. Allow \
    Once lets Claude make that one change on this Mac. Don't Allow refuses it. Both work only while typing is unlocked \
    on the device: that takes Face ID, and it locks again 5 minutes after the last use. No lasting permission is ever \
    given. The prompt also stays in the terminal, and whichever answer comes first counts.
    """,
    """
    After you turn this off, Kage reads no file for this and sends none of its lines, and no file change can be \
    allowed from a device any more; one you allowed before still happens. A notification, on a device where you \
    turned them on, names the file in Claude's own words either way.
    """,
    """
    Decided on this Mac or in the terminal, as before: hidden files and files that look like keys, files outside the \
    tab's project, plans, and every project on another disk or in a folder macOS guards, such as Desktop, Documents, \
    Downloads and iCloud Drive; on a Mac whose home folder isn't a plain folder in /Users, every file change. So is \
    everything while Claude isn't asking each time (plan or accept edits mode), and in terminals opened before you \
    turned this on.
    """,
    """
    Changes that are too long are also decided on this Mac or in the terminal: more than \
    \(ClaudeChangeAccess.Most.lines) lines or \(ClaudeChangeAccess.Most.shownBytes >> 10) KB to show, a file over \
    \(ClaudeChangeAccess.Most.fileBytes >> 20) MB, or more than \(ClaudeRequestQuery.mostBytes >> 10) KB in Claude's \
    message to Kage, which a change of 58 to 61 KB of text already is. For these the app says that the change is too \
    long.
    """,
  ]

  @Shared(.allowsClaudesChangesFromDevices) private var isOn

  var body: some View {
    Section {
      Toggle(Self.name, isOn: Binding($isOn))
        .help(Self.help)
    } footer: {
      ClaudeSwitchParagraphs(paragraphs: Self.explanation)
    }
  }
}
