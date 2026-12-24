import Sharing
import SwiftUI

struct ClaudePlansSettingsSection: View {
  static let name = "Send Claude's plans back from your devices"
  static let help = "Show Claude's finished plans in the Kage app, to send them back with your words there"
  static let explanation = [
    """
    When Claude has finished a plan and waits for your answer, the Kage app shows the whole plan. Send Back returns it \
    to Claude with your words, and Claude goes on with them. This switch never approves a plan: approving also decides \
    what Claude may do without asking, so it stays on this Mac or in the terminal, as before. Sending back works only \
    while typing is unlocked on the device. The prompt also stays in the terminal, and whichever answer comes first \
    counts.
    """,
    """
    This changes something on this Mac: in terminals you open from now on, /plan in Claude always uses plan mode with \
    a prompt at the end, never the plan sidebar. The same goes for Claude started from now on in a terminal you opened \
    while one of the switches above was on. A Claude that is already running stays as it is.
    """,
    """
    After you turn this off, no plan is sent to a device as a card. The conversation in the app still shows plans, as \
    before. A Claude started while this was on keeps plan mode for /plan until you start it again.
    """,
    """
    Plans that are too long are answered on this Mac or in the terminal only: more than \(ClaudePlan.mostLines) lines \
    or \(ClaudePlan.longest >> 10) KB, or more than \(ClaudeRequestQuery.mostBytes >> 10) KB in Claude's message to \
    Kage. For these the app says that the plan is too long.
    """,
  ]

  @Shared(.sendsClaudesPlansBackFromDevices) private var isOn

  var body: some View {
    Section {
      Toggle(Self.name, isOn: Binding($isOn))
        .help(Self.help)
    } footer: {
      ClaudeSwitchParagraphs(paragraphs: Self.explanation)
    }
  }
}
