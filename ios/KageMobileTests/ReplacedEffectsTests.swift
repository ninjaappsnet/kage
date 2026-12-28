import Testing

@testable import KageMobileKit

struct ReplacedEffectsTests {
  private typealias Row = ReplacedEffects.Row

  private static let rows = [
    Row(
      file: "ChatAnswerPresenter.swift", id: "CancelID.channel",
      standing: .toldApartBy("the channel's number, compared in take and end")),
    Row(file: "ChatFeature.swift", id: "CancelID.channel", standing: .toldApartBy("the channel's number")),
    Row(file: "MacConnectionFeature.swift", id: "CancelID.watch", standing: .toldApartBy("the watch's number")),
    Row(
      file: "MacConnectionFeature.swift", id: "CancelID.snapshot",
      standing: .noneUnderWay(
        brokenBy: "a caller that asks while an answer is awaited. ConnectionPulse.beat never does, and the answer of "
          + "another connection is told apart by its generation")),
    Row(file: "MacConnectionFeature.swift", id: "CancelID.beats", standing: .toldApartBy("the generation")),
    Row(file: "AppLockFeature.swift", id: "CancelID.prompt", standing: .toldApartBy("the attempt's number")),
    Row(file: "TypingLockFeature+Lock.swift", id: "CancelID.prompt", standing: .toldApartBy("the attempt's number")),
    Row(file: "TypingLockFeature+Lock.swift", id: "CancelID.idle", standing: .safeSide("typing locks too early")),
    Row(
      file: "ChatSendPresenter.swift", id: "CancelID.patience(id)",
      standing: .noneUnderWay(
        brokenBy: "a second wait for a message whose first still runs. One begins when the message is returned, which "
          + "happens once, and again only from its own end")),
    Row(
      file: "ChatStartPresenter.swift", id: "CancelID.patience(place)",
      standing: .safeSide("the first message isn't sent by itself")),
    Row(file: "FilesFeature.swift", id: "Playing.video", standing: .toldApartBy("the video")),
    Row(
      file: "FilesFeature.swift", id: "state.pages[index].place", standing: .toldApartBy("the request's number")),
    Row(
      file: "MessageBoxRest.swift", id: "CancelID.rest",
      standing: .open(
        harm: "the buttons at the message box may take a tap up to 0.7 s too early",
        status: "STATUS.md, 2026-12-27 01:00", decided: "ios-late-settle, 2026-12-27, until its own commit mends it")),
    Row(
      file: "AlertQueue.swift", id: "CancelID.settling",
      standing: .open(
        harm: "the next alert may be set and never drawn, and the queue waits behind it",
        status: "STATUS.md, 2026-12-27 01:00", decided: "advisor-round-4, 2026-12-27")),
    Row(
      file: "PairingFeature.swift", id: "CancelID.pairing", places: 3,
      standing: .open(
        harm: "after the app locked, an earlier step's answer may replace the new request or store the Mac",
        status: "STATUS.md, 2026-12-27 01:15", decided: "advisor-round-4, 2026-12-27")),
  ]

  private static let made = Row(file: "Made.swift", id: "CancelID.made", standing: .toldApartBy("its number"))

  @Test
  func everyEffectThatReplacesOneBeforeSaysWhyALateActionDoesNoHarm() throws {
    let problems = ReplacedEffects.problems(in: try AppSources.all(), Self.rows)
    #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
  }

  @Test
  func onlyWhatWasDecidedStaysOpen() {
    #expect(
      Self.rows.filter { $0.standing?.isOpen == true }.map(\.file) == [
        "MessageBoxRest.swift", "AlertQueue.swift", "PairingFeature.swift",
      ])
  }

  @Test(arguments: [
    ".cancellable(id: CancelID.made, cancelInFlight: true)",
    ".cancellable(\n  id: CancelID.made,\n  cancelInFlight: replaces\n)",
    "withTaskCancellation(id: CancelID.made, cancelInFlight: !isFirst) {",
    ".debounce(id: CancelID.made, for: .seconds(1), scheduler: queue)",
    ".throttle(id: CancelID.made, for: .seconds(1), scheduler: queue, latest: true)",
  ])
  func aNewOneNeedsARowAndTheMessageNamesTheFix(_ source: String) {
    let missing = ReplacedEffects.problems(in: ["Made.swift": source], [])
    #expect(missing.count == 1 && missing.allSatisfy { $0.contains(ReplacedEffects.fix) }, "\(missing)")
    #expect(ReplacedEffects.problems(in: ["Made.swift": source], [Self.made]).isEmpty)
    let oneMore = ReplacedEffects.problems(in: ["Made.swift": source + "\n" + source], [Self.made])
    #expect(oneMore.count == 1 && oneMore.allSatisfy { $0.contains(ReplacedEffects.fix) }, "\(oneMore)")
  }

  @Test(arguments: [
    ".cancellable(id: CancelID.made)", ".cancellable(id: CancelID.made, cancelInFlight: false)",
    "  // .cancellable(id: CancelID.made, cancelInFlight: true)",
  ])
  func whatReplacesNothingNeedsNoRow(_ source: String) {
    #expect(ReplacedEffects.problems(in: ["Made.swift": source], []).isEmpty)
    #expect(ReplacedEffects.problems(in: ["Made.swift": source], [Self.made]).count == 1, "its effect is gone")
  }

  @Test
  func aRowSaysWhatItsClassAsksFor() {
    let source = ["Made.swift": ".cancellable(id: CancelID.made, cancelInFlight: true)"]
    let empty: [ReplacedEffects.Standing?] = [
      nil, .toldApartBy(""), .noneUnderWay(brokenBy: " "), .safeSide(""),
      .open(harm: "", status: "a line", decided: "somebody"), .open(harm: "harm", status: "", decided: "somebody"),
      .open(harm: "harm", status: "a line", decided: ""),
    ]
    for standing in empty {
      var row = Self.made
      row.standing = standing
      #expect(ReplacedEffects.problems(in: source, [row]).count == 1, "\(String(describing: standing))")
    }
  }
}
