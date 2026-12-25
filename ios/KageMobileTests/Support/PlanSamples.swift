import Foundation

@testable import KageMobileKit

/// Made-up plans.
enum PlanSamples {
  static let title = "Claude has a plan and waits for your answer"
  static let tidy = "# Tidy up\n\n1. Read the file\n2. Take the *second* step out\n"

  static let marks = ##"""

    # Move the parser


    Setext heading
    ===
    **Goal**: keep \*every\* mark, also `inline code` and a hard break\##("  ")
    - [ ] first
      - nested, with [Kage's site](https://example.com/another-place)
    1. ![a picture](https://example.com/picture.png)
    > a quote from https://example.com
    <!-- say nothing of this -->
    <b>bold</b> &amp; &lt;done&gt;

    ## Files ##
    | File | What |
    |------|:----:|
    | a.swift | moves |
    | b.swift | **goes** |

    ```swift
    # not a heading
    let a = 1 // [x](y)

      | not | a table |
    ```
    \# escaped
    The end
    """## + "\n\n"

  static let hidden =
    "# Delete\u{202E}peek\u{202C}\n\nKeep\u{200B} it\r\n\tby a tab\u{2028}and a separator\n"
    + "❤\u{FE0F} a\u{301}\u{301}\u{301}\n"

  /// The code of a character, as the plan's own words.
  static let looksLikeACode = "Write ⟨U+202E⟩ here\nand \u{202E}there"

  static var long: String {
    let parts = (1...30).map { part in
      """
      ## Part \(part)

      - Read Sources/Part\(part).swift
        - and what calls it
      | Step | Time |
      |---|---|
      | \(part) | \(part) min |

      ```
      run(part: \(part))
      """ + (part.isMultiple(of: 2) ? "\n```" : "\n```\n")
    }
    return "# Three hundred lines\n" + parts.joined(separator: "\n")
  }

  /// As many lines and as many bytes as fit on a card.
  static let longest: String = {
    let lines = (1...ClaudePlan.mostLines).map { number in
      switch number % 8 {
      case 0: ""
      case 1: "## Step \(number)"
      case 2: "    indented by four \(number)"
      default: "- line \(number) " + String(repeating: "of the plan ", count: number % 11)
      }
    }
    let text = lines.joined(separator: "\n")
    return text + String(repeating: " more", count: (ClaudePlan.longest - text.utf8.count) / 5)
  }()

  static let oneLine = String(repeating: "of one line only ", count: ClaudePlan.longest / 17)
  static let oneWord = String(repeating: "W", count: ClaudePlan.longest)
  static let oneHeading = "# " + String(repeating: "W", count: ClaudePlan.longest - 2)
  static let oneCodeLine = "```\n" + String(repeating: "W", count: ClaudePlan.longest - 8) + "\n```"

  static func request(_ number: Int, _ text: String = tidy) -> ClaudeRequest {
    ClaudeRequest(id: AnswerSamples.request(number).id, plan: ClaudePlan(text: text))
  }

  static func random(_ words: inout MadeWords) -> String {
    let marks = [
      "# ", "### ", "- ", "  - ", "1. ", "> ", "| ", "|---|", "```", "~~~", "", "", " ", "\t", "<!-- ", "[a](b) ", "**",
    ]
    return (0..<Int.random(in: 1...14, using: &words)).map { _ in
      let mark = marks.randomElement(using: &words) ?? ""
      return Bool.random(using: &words) ? mark : mark + words.line()
    }
    .joined(separator: "\n")
  }
}

extension MacSnapshot {
  /// A Mac whose Kage knows every word of `kage1 requests`.
  static func withPlans(_ activity: Activity = .idle) -> MacSnapshot {
    var snapshot = withClaude(activity)
    (snapshot.listsClaudesCommands, snapshot.listsClaudesChanges) = (true, true)
    (snapshot.tellsClaudesReasons, snapshot.listsClaudesPlans) = (true, true)
    return snapshot
  }
}

extension ChatAnswerPhone {
  static func arrivedWithPlans() async throws -> ChatAnswerPhone { try await arrived(listsPlans: true) }

  func write(_ words: String) async { await send(.refusalWordsChanged(words)) }

  func tapSendBack() async { await tapDeny() }

  func leaveForTheTerminal() async { await turn(to: .terminal) }

  func returnToTheChat() async { await turn(to: .chat) }

  /// What the chat says under its messages.
  var status: ChatContent.Status? {
    phone.state.projects.macs[id: tab.mac].flatMap { ChatContent($0, in: phone.state.projects, tab).status }
  }

  /// Time passes until the app asks Studio for its next snapshot, which stays unanswered.
  func studioIsAsked() async {
    for _ in 0..<3 where studio.asksInFlight == 0 {
      await phone.waitForConnections(ConnectionPulse.interval)
      if phone.view(phone.mini).asksInFlight > 0 { await chat.report(on: phone.mini) }
    }
  }

  private func turn(to face: TabFace) async {
    await phone.send(.projects(.macs(.element(id: tab.mac, action: .faceChosen(face)))))
  }
}
