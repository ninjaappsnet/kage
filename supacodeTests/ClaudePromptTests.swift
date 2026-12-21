import Foundation
import Testing

@testable import supacode

/// The screens are the ones Claude Code 2.1.353 drew on 2026-12-20, with other words in them.
@MainActor
struct ClaudePromptTests {
  nonisolated struct Screen: CustomTestStringConvertible, Sendable {
    var testDescription: String
    var lines: [String]
    var prompt: ClaudePrompt?

    init(_ name: String, _ lines: [String], _ prompt: ClaudePrompt?) {
      testDescription = name
      self.lines = lines
      self.prompt = prompt
    }
  }

  nonisolated private static let line = String(repeating: "─", count: 40)
  nonisolated private static let words = "  ⏸ manual mode on"
  nonisolated private static let shell = "  ! for shell mode"
  nonisolated private static let sign = "                draft stashed"

  nonisolated private static func standing(
    _ rows: [String], isWhole: Bool = true, _ mode: ClaudePrompt.Mode? = .words,
    _ setAside: ClaudePrompt.SetAside = .nothing,
    isSuggestion: Bool = false
  ) -> ClaudePrompt {
    ClaudePrompt(rows: rows, isWhole: isWhole, mode: mode, setAside: setAside, isSuggestion: isSuggestion)
  }

  nonisolated static let screens = [
    Screen("empty", ["⏺ Hello.", "", line, "❯", line, words + " · ? for shortcuts"], standing([""])),
    Screen("a word", ["", line, "❯\u{A0}word", line, words], standing(["word"])),
    Screen("rows", ["", line, "❯\u{A0}a", "", "  b ", line, words], standing(["a", "", "b"])),
    Screen(
      "signs among the words", ["", line, "❯\u{A0}❯ a", "  ! b", "  ── c", "  ❯ d", line, words],
      standing(["❯ a", "! b", "── c", "❯ d"])),
    Screen(
      "a row that begins with a letter that joins the one before",
      ["", line, "❯\u{A0}\u{0E33}a", "  \u{0E33}b", "  c \u{0E33}", line, words],
      standing(["\u{0E33}a", "\u{0E33}b", "c \u{0E33}"])),
    Screen(
      "the same in shell mode, with a space before it", ["", line, "!\u{A0} \u{0E33}a", "  \u{0E33}b", line, shell],
      standing([" \u{0E33}a", "\u{0E33}b"], .shell)),
    Screen("shell", ["", line, "!\u{A0}ls", "  -l", line, shell], standing(["ls", "-l"], .shell)),
    Screen("set aside", ["", line, "❯", line, words + sign], standing([""], .words, .draft)),
    Screen("set aside, narrow", ["", line, "❯\u{A0}a", line, words, sign], standing(["a"], .words, .draft)),
    Screen(
      "set aside, shown above", ["⏺ Hello.", "", sign, line, "❯\u{A0}a", line, words], standing(["a"], .words, .draft)),
    Screen(
      "a hint above", ["", "           ctrl+y to paste deleted text", line, "❯\u{A0}a", line, words], standing(["a"])),
    Screen(
      "another hint above", ["", "                    ◐ medium · /effort", line, "❯\u{A0}a", line, words],
      standing(["a"])),
    Screen(
      "a draft that just came back", ["⏺ Hello.", "", "               draft restored", line, "❯\u{A0}a", line, words],
      standing(["a"])),
    Screen(
      "said in the conversation only", ["⏺ It says draft stashed", "", line, "❯\u{A0}a", line, words], standing(["a"])),
    Screen(
      "a status line of one's own", ["", line, "!\u{A0}a", line, "  main, 42%" + sign, "  second", shell],
      standing(["a"], .shell, .draft)),
    Screen(
      "other modes", ["", line, "❯\u{A0}a", line, "  ⏵⏵ accept edits on (shift+tab to cycle)"], standing(["a"])),
    Screen(
      "a list", ["", line, "❯\u{A0}look at @AG", line, "    + AGENTS.md", "    * Plan (agent)"],
      standing(["look at @AG"], .words, .hidden)),
    Screen(
      "a list above", ["", "    + AGENTS.md", line, "❯\u{A0}look at @AG", line, words],
      standing(["look at @AG"], .words, .hidden)),
    Screen(
      "the help", ["", line, "❯", line, "  ! for shell mode        esc twice to clear", "  / for commands"],
      standing([""], nil, .hidden)),
    Screen("taller than the screen", ["  b", "", "  c", line, words], standing(["b", "", "c"], isWhole: false)),
    Screen("taller, shell", ["  b", "  c", line, shell], standing(["b", "c"], isWhole: false, .shell)),
    Screen(
      "taller, a list", ["  b", "  c", line, "    + AGENTS.md"], standing(["b", "c"], isWhole: false, nil, .hidden)),
    Screen(
      "taller, fullscreen", ["⏺ Hello.", "", "─── ↑ 7 more " + line, "  b", "  c", line, words],
      standing(["b", "c"], isWhole: false)),
    Screen(
      "taller, fullscreen, shell", ["", "─── ↑ 7 more " + line, "!\u{A0}b", "  c", line, shell],
      standing(["b", "c"], isWhole: false, .shell)),
    Screen("its upper line just out of sight", ["❯\u{A0}a", "  b", line, words], standing(["a", "b"])),
    Screen(
      "styled, as zmx ends it",
      [
        "", line, "❯\u{A0}second", "\u{1B}[0m\u{1B}[38;5;244m" + line + "\u{1B}[0m",
        "  \u{1B}[0m\u{1B}[38;5;248m⏸ manual mode on\u{1B}[0m   \u{1B}[38;5;248m draft stashed"
          + "\u{1B}[0m\u{1B}[19;9H\u{1B}[0m\u{1B}(B",
      ],
      standing(["second"], .words, .draft)),
    Screen(
      "set aside, with words behind the sign", ["", line, "❯\u{A0}a", line, words + sign + " · more"],
      standing(["a"], .words, .draft)),
    Screen(
      "a folded paste", ["", line, "❯\u{A0}[Pasted text #1 +29 lines]", line, "  paste again to expand"],
      standing(["[Pasted text #1 +29 lines]"])),
    Screen(
      "a folded paste over a draft set aside",
      ["", line, "!\u{A0}[Pasted text #1 +29 lines]", line, "  paste again to expand" + sign],
      standing(["[Pasted text #1 +29 lines]"], .shell, .draft)),
    Screen(
      "a suggestion", ["", line, "❯\u{A0}\u{1B}[0m\u{1B}[2mwrite a poem\u{1B}[0m", line, words + sign],
      standing(["write a poem"], .words, .draft, isSuggestion: true)),
    Screen(
      "a suggestion in shell mode",
      ["", line, "\u{1B}[0m\u{1B}[38;5;211m!\u{A0}\u{1B}[0m\u{1B}[2mTry it\u{1B}[0m", line, shell],
      standing(["Try it"], .shell, isSuggestion: true)),
    Screen(
      "coloured words",
      [
        "", "\u{1B}[0m\u{1B}[38;5;244m" + line + "\u{1B}[0m", "❯\u{A0}\u{1B}[0m\u{1B}[38;5;210mu\u{1B}[0ml", line,
        words,
      ],
      standing(["ul"])),
    Screen("spaces before a mark", ["", line, "❯\u{A0}   ,", line, words], standing(["   ,"])),
    Screen(
      "the cursor after spaces, as zmx ends a styled screen",
      ["", line, "❯", line, words + "\u{1B}[3;6H\u{1B}[0m\u{1B}(B"],
      ClaudePrompt(rows: [""], isWhole: true, mode: .words, setAside: .nothing, cursorIsAfterWhiteSpace: true)),
    Screen(
      "the cursor after spaces in an empty row",
      ["", line, "❯", "", line, words + "\u{1B}[4;5H\u{1B}[0m\u{1B}(B"],
      ClaudePrompt(rows: ["", ""], isWhole: true, mode: .words, setAside: .nothing, cursorIsAfterWhiteSpace: true)),
    Screen(
      "the cursor at the start", ["", line, "❯", line, words + "\u{1B}[3;3H\u{1B}[0m\u{1B}(B"], standing([""])),
    Screen(
      "the cursor behind a letter", ["", line, "❯\u{A0}a", line, words + "\u{1B}[3;6H\u{1B}[0m\u{1B}(B"],
      standing(["a"])),
    Screen("a question", ["", "  Do you want to proceed?", "  ❯ 1. Yes", "    2. No"], nil),
    Screen("something else over the line", ["", "Esc to close", line, words], nil),
    Screen("nothing", [""], nil),
  ]

  nonisolated static let blank = [
    ("empty rows", ["", line, "❯", "", "", line, words], false),
    ("one empty row", ["", line, "❯", "", line, words], false),
    ("spaces before a mark", ["", line, "❯\u{A0}   ,", line, words], false),
    ("spaces before the cursor", ["", line, "❯", line, words + "\u{1B}[3;6H\u{1B}[0m"], false),
    ("empty", ["", line, "❯", line, words + "\u{1B}[3;3H\u{1B}[0m"], true),
    ("a suggestion", ["", line, "❯\u{A0}\u{1B}[0m\u{1B}[2mwrite a poem\u{1B}[0m", line, words], true),
    ("a lone shell sign over an empty row", ["", line, "!", "", line, shell], true),
    ("a lone shell sign before spaces", ["", line, "!", line, shell + "\u{1B}[3;6H\u{1B}[0m"], true),
  ]

  @Test(arguments: blank)
  func whiteSpaceInThePromptIsSomethingThatStandsThere(_ name: String, _ lines: [String], _ isEmpty: Bool) throws {
    let prompt = try #require(ClaudePrompt(screen: lines.joined(separator: "\r\n")), "\(name)")
    #expect(SayMarks.Sight(prompt).isEmpty == isEmpty, "\(name)")
    #expect(!SayMarks.Sight(prompt).isALoneMark, "\(name)")
  }

  @Test(arguments: ["❯\u{A0}\n  .", "❯\u{A0}   .", "❯\u{A0}.\n"])
  func aMarkWithWhiteSpaceBesideItIsNoLoneMark(_ rows: String) throws {
    let screen =
      ["", Self.line] + rows.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) + [
        Self.line, Self.words,
      ]
    let prompt = try #require(ClaudePrompt(screen: screen.joined(separator: "\r\n")))
    #expect(!SayMarks.Sight(prompt).isALoneMark)
    let alone = try #require(
      ClaudePrompt(screen: ["", Self.line, "❯\u{A0}.", Self.line, Self.words].joined(separator: "\r\n")))
    #expect(SayMarks.Sight(alone).isALoneMark)
  }

  @Test(arguments: screens)
  func thePromptIsReadAsClaudeDrawsIt(_ screen: Screen) {
    #expect(ClaudePrompt(screen: screen.lines.joined(separator: "\r\n")) == screen.prompt)
    #expect(ClaudePrompt(screen: screen.lines.map { $0 + "  " }.joined(separator: "\n")) == screen.prompt)
  }
}
