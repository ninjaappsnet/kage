import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceGateRequestTests {
  private static let session = DeviceGateHost.session
  private static let tab = DeviceGateHost.tabID
  private static let mark = String(repeating: "0123456789abcdef", count: 4)
  private static let lastRow = DeviceChatLastRow(conversation: "s:1:2", upTo: 10, mark: mark)

  @Test(arguments: [
    "ls", "id", "rm -rf x; echo hi", "scp -t /tmp", "/usr/libexec/sftp-server", "internal-sftp", "sh -c id",
    "KAGE1 snapshot", "kage2 snapshot", " kage1 snapshot", "supacode host snapshot", "kage1", "kage1 ",
    "kage1 shell", "kage1 snapshot extra", "kage1  snapshot", "kage1 snapshot ", "kage1 snapshot; id",
    "kage1 snapshot\nid", "kage1 snapshot\tid", "kage1 snapshot&&id", "kage1 snapshot|id", "kage1 $(id)",
    "kage1 `id`", "kage1 files /etc", "kage1 files x", "kage1 snapshot x", "kage1 watch", "kage1 watch ../../x",
    "kage1 watch supa-x", "kage1 chat", "kage1 chat ", "kage1 chat supa-x", "kage1 chat ../../x",
    "kage1 chat \(session) \(session)", "kage1 chat \(session) /etc/passwd", "kage1 chat \(session)%2F..",
    "kage1 chat \(tab)", "kage1 chat \(session) 0", "kage1 chats \(session)",
    "kage1 chat \(session) c 10", "kage1 chat \(session) c 10 \(mark) x", "kage1 chat \(session) c 0 \(mark)",
    "kage1 chat \(session) c -1 \(mark)", "kage1 chat \(session) c 01 \(mark)", "kage1 chat \(session) c x \(mark)",
    "kage1 chat \(session) c %2B1 \(mark)", "kage1 chat \(session) c 9223372036854775808 \(mark)",
    "kage1 chat \(session) c 10 \(mark)0", "kage1 chat \(session) c 10 abc", "kage1 chat \(session) c%00 10 \(mark)",
    "kage1 chat \(session) c 10 \(mark.uppercased())", "kage1 chat supa-x c 10 \(mark)",
    "kage1 named", "kage1 named supa-x", "kage1 named \(tab)", "kage1 named \(session) /etc/passwd",
    "kage1 named \(session)%2F..", "kage1 named ../../x",
    "kage1 watch \(session) id", "kage1 watch \(session)%0Aid", "kage1 attach \(session) sh",
    "kage1 type", "kage1 type supa-x", "kage1 type \(session) sh", "kage1 type \(session)%0Aid",
    "kage1 type \(tab)", "kage1 types \(session)", "kage1 say",
    "kage1 say supa-x", "kage1 say \(session) hello", "kage1 say \(tab)", "kage1 fit", "kage1 fit \(session)",
    "kage1 fit \(session) 24",
    "kage1 fit 24 80", "kage1 fit 24 80 \(session)", "kage1 fit supa-x 24 80", "kage1 fit \(session) 24x80",
    "kage1 fit \(session) 1 80", "kage1 fit \(session) 24 1", "kage1 fit \(session) 1001 80",
    "kage1 fit \(session) 24 1001", "kage1 fit \(session) 0 0", "kage1 fit \(session) -24 80",
    "kage1 fit \(session) %2B24 80", "kage1 fit \(session) 024 80", "kage1 fit \(session) 24 80.0",
    "kage1 fit \(session) 24 %2080", "kage1 fit \(session) %D9%A2%D9%A4 80",
    "kage1 fit \(session) 99999999999999999999 80",
    "kage1 attach SUPA-x", "kage1 image exe", "kage1 image png png", "kage1 tab-start wt", "kage1 tab-start wt no",
    "kage1 tab-close wt \(tab) x", "kage1 tab-new wt \(tab) bash", "kage1 tab-new wt \(tab) claude a b",
    "kage1 notifications-read", "kage1 notifications-read wt no", "kage1 pull-request wt 1 delete",
    "kage1 pull-request wt", "kage1 pull-request wt merge", "kage1 pull-request wt 1", "kage1 pull-request wt merge 1",
    "kage1 pull-request wt 0 merge", "kage1 pull-request wt -1 merge", "kage1 pull-request wt %2B1 merge",
    "kage1 pull-request wt 01 merge", "kage1 pull-request wt 1%20 merge", "kage1 pull-request wt 1x merge",
    "kage1 pull-request wt 99999999999999999999 merge", "kage1 pull-request wt %D9%A1 merge",
    "kage1 tab-start %ZZ \(tab)", "kage1 tab-start w%00t \(tab)", "kage1 --help",
    "kage1 tab-new wt \(tab) --input=id", "kage1 tab-start 'wt' \(tab)",
    "kage1 chat starting", "kage1 chat \(session) starting x", "kage1 chat \(session) starting starting",
    "kage1 chat \(session) c starting", "kage1 chat \(session) c 10 starting", "kage1 chat supa-x starting",
    "kage1 claude-new", "kage1 claude-new wt", "kage1 claude-new wt \(tab)", "kage1 claude-new wt no work",
    "kage1 claude-new wt \(tab) work claude", "kage1 claude-new wt \(tab) ",
  ])
  func refusesWhatIsNotAKageAction(_ command: String) {
    #expect(throws: DeviceGateRefusal.self) { try DeviceGateRequest.parse(command).get() }
  }

  @Test func refusesAValidActionWithOneWordTooMany() {
    let worktree = DeviceGateHost.encodedWorktreeID
    for command in [
      "tab-start \(worktree) \(Self.tab)", "tab-close \(worktree) \(Self.tab)",
      "tab-new \(worktree) \(Self.tab) claude work", "notifications-read \(worktree) \(Self.tab)",
      "pull-request \(worktree) 1 merge", "watch \(Self.session)", "chat \(Self.session)",
      "named \(Self.session)", "attach \(Self.session)", "type \(Self.session)", "fit \(Self.session) 24 80",
      "say \(Self.session)", "image png",
      "chat \(Self.session) starting", "claude-new \(worktree) \(Self.tab) work",
    ] {
      #expect((try? DeviceGateRequest.parse("kage1 " + command).get()) != nil, "\(command)")
      #expect(throws: DeviceGateRefusal.self, "\(command)") { try DeviceGateRequest.parse("kage1 \(command) x").get() }
    }
  }

  @Test func refusesAShellAndAnEndlessCommand() {
    #expect(DeviceGateRequest.parse(nil) == .failure(.noCommand))
    #expect(DeviceGateRequest.parse("") == .failure(.noCommand))
    let long = "kage1 tab-start " + String(repeating: "a", count: 5000) + " " + Self.tab
    #expect(DeviceGateRequest.parse(long) == .failure(.malformed))
  }

  @Test func readsEveryKageAction() throws {
    let id = try #require(UUID(uuidString: Self.tab))
    let worktree = DeviceGateHost.worktreeID
    let encoded = DeviceGateHost.encodedWorktreeID
    let expected: [(String, DeviceGateRequest)] = [
      ("snapshot", .snapshot), ("files", .files), ("watch \(Self.session)", .watch(session: Self.session)),
      ("chat \(Self.session)", .chat(session: Self.session)),
      ("chat \(Self.session) s%3A1%3A2 10 \(Self.mark)", .chat(session: Self.session, lastRow: Self.lastRow)),
      ("chat \(Self.session) starting", .chat(session: Self.session, reportsStart: true)),
      (
        "chat \(Self.session) s%3A1%3A2 10 \(Self.mark) starting",
        .chat(session: Self.session, lastRow: Self.lastRow, reportsStart: true)
      ),
      ("claude-new \(encoded) \(Self.tab) work", .startClaude(worktreeID: worktree, tabID: id, accountID: "work")),
      ("named \(Self.session)", .named(session: Self.session)),
      ("attach \(Self.session)", .attach(session: Self.session)), ("image png", .image(.png)),
      ("type \(Self.session)", .type(session: Self.session)),
      ("say \(Self.session)", .say(session: Self.session)),
      ("fit \(Self.session) 2 1000", .fit(session: Self.session, rows: 2, columns: 1000)),
      ("fit \(Self.session) 1000 2", .fit(session: Self.session, rows: 1000, columns: 2)),
      ("tab-start \(encoded) \(Self.tab)", .startTab(worktreeID: worktree, tabID: id)),
      ("tab-close \(encoded) \(Self.tab)", .closeTab(worktreeID: worktree, tabID: id)),
      ("tab-new \(encoded) \(Self.tab)", .newTab(worktreeID: worktree, tabID: id, .shell)),
      ("tab-new \(encoded) \(Self.tab) claude", .newTab(worktreeID: worktree, tabID: id, .claude)),
      ("tab-new \(encoded) \(Self.tab) claude work", .newTab(worktreeID: worktree, tabID: id, .claudeAccount("work"))),
      ("notifications-read \(encoded)", .readNotifications(worktreeID: worktree, notificationID: nil)),
      ("notifications-read \(encoded) \(Self.tab)", .readNotifications(worktreeID: worktree, notificationID: id)),
      ("pull-request \(encoded) 150 merge", .pullRequest(worktreeID: worktree, number: 150, .merge)),
    ]
    for (command, request) in expected {
      #expect(DeviceGateRequest.parse("kage1 " + command) == .success(request), "\(command)")
    }
  }

  @Test func theActionListIsExactlyTheAgreedOne() {
    let view = DeviceGateAction.allCases.filter { $0.neededAccess == .view }.map(\.rawValue)
    let typing = DeviceGateAction.allCases.filter { $0.neededAccess == .typing }.map(\.rawValue)
    #expect(view == ["snapshot", "watch", "chat", "named", "files", "requests"])
    #expect(
      typing == [
        "attach", "type", "fit", "say", "image", "tab-start", "tab-close", "tab-new", "notifications-read",
        "pull-request",
        "push-register", "push-off", "forget-device", "answer", "claude-new",
      ])
    #expect(DeviceGateRequest.parse("kage1 exec") == .failure(.unknownAction))
  }
}
