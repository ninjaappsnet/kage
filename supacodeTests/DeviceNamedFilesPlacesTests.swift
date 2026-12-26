import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceNamedFilesPlacesTests {
  static let places = DeviceNamedPlaces(
    homes: ["/Users/ada"],
    closed: [
      "/Users/ada/.claude", "/Users/ada/Developer/second-account", "/Users/ada/dotfiles/ssh", "/Volumes/Work/chats",
    ],
    worktreeFolders: ["/Users/ada/.kage/repos"],
    temporaryFolders: ["/private/tmp/claude-501"])

  static let closedByItself = [
    "/", "/Applications", "/Library", "/Users", "/private", "/Volumes", "/tmp", "/etc", "/opt", "/cores",
    "/private/etc", "/private/tmp", "/private/var", "/private/var/folders", "/private/var/log", "/private/var/tmp",
    "/private/var/folders/gk", "/private/var/folders/gk/n_98", "/private/var/folders/gk/n_98/T",
    "/private/var/folders/gk/n_98/C", "/private/var/folders/gk/n_98/0", "/private/var/folders/gk/n_98/X",
    "/Users/ada", "/Users/grace", "/Users/Shared", "/Volumes/Work", "/Volumes/Backup",
    "/Users/ada/.kage/repos", "/Users/ada/.kage/repos/app",
  ]

  static let closedWithAllBelow = [
    "/Users/ada/Library", "/Users/ada/.ssh", "/Users/ada/.claude", "/Users/ada/.claude.json", "/Users/ada/.codex",
    "/Users/ada/.config", "/Users/ada/.kage", "/Users/ada/.kage/claude-accounts", "/Users/ada/.kage/dotfiles",
    "/Users/ada/.zsh_history", "/Users/ada/.Trash", "/Users/ada/..odd", "/Users/ada/Developer/second-account",
    "/Users/ada/dotfiles/ssh", "/Volumes/Work/chats", "/private/tmp/claude-501",
    "/private/tmp/claude-501/-Users-ada-app/session/tasks", "/private/tmp/claude-501/scratchpads",
    "/private/tmp/claude-501/my-scratchpad", "/private/tmp/claude-501/Scratchpad",
    "/Volumes/Backup/Users/ada/.claude/projects", "/Volumes/Backup/2026/claude-accounts/work/projects",
    "/Users/ada/Developer/old/.claude/projects", "/Users/ada/.kage/repos/app/fix/.claude/projects",
    "/private/tmp/claude-501/s/1/scratchpad/.claude/projects", "/Users/grace/.claude/projects",
  ]

  static let open = [
    "/Applications/Preview.app", "/Users/ada/Developer", "/Users/ada/Developer/app/README.md",
    "/Users/ada/Desktop/shot.png", "/Users/ada/Developer/.hidden/notes.md", "/Users/ada/Developer/Library/a.md",
    "/Users/ada/Developer/second-account-notes.md", "/Users/ada/dotfiles/sshd.md", "/Users/ada/Library.md",
    "/Users/ada/.kage/repos/app/fix-login", "/Users/ada/.kage/repos/app/fix-login/Sources/a.swift",
    "/Users/ada/.kage/repos/app/fix-login/.github/ci.yml", "/private/tmp/report.html", "/private/tmp/build/out.log",
    "/private/tmp/claude-502.md", "/private/tmp/claude-501-notes/a.md", "/private/tmp/.hidden/a.md",
    "/private/tmp/claude-501/-Users-ada-app/session/scratchpad",
    "/private/tmp/claude-501/-Users-ada-app/session/scratchpad/shot.png",
    "/private/tmp/claude-501/s/12/scratchpad/.cache/a.txt", "/private/var/folders/gk/n_98/T/shots",
    "/private/var/folders/gk/n_98/T/shots/a.png", "/private/var/folders/gk/n_98/C/a/b.txt",
    "/private/var/tmp/a.txt", "/Volumes/Work/film/a.png", "/Volumes/Work/chats.md",
    "/Users/ada/Developer/app/.claude/skills/a/SKILL.md", "/Volumes/Backup/.claude/projects.md",
    "/Volumes/Backup/claude/projects/a.md", "/Volumes/Backup/claude-accounts/projects/a.md",
    "/Volumes/Backup/claude-accounts/work/notes/projects/a.md",
  ]

  /// Open because the contract's list is closed and they lie below a place on it.
  static let openByTheLetter = [
    "/private/etc/hosts", "/Library/Fonts/a.ttf", "/usr/bin/true", "/System/Volumes/Preboot/a",
    "/Users/grace/notes.md", "/Volumes/Backup/Users/ada/notes.md",
  ]

  @Test(arguments: closedByItself + closedWithAllBelow)
  func thesePlacesNeverOpen(_ place: String) {
    #expect(!Self.places.isOpen(place))
    #expect(!Self.places.isOpen(place + "/"))
    #expect(!Self.places.isOpen("/System/Volumes/Data" + place))
    #expect(!Self.places.isOpen("/system/volumes/data" + place))
  }

  @Test(arguments: closedWithAllBelow)
  func nothingBelowThemOpens(_ place: String) {
    var random = SeededGenerator(state: place.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) })
    let names = ["a", "projects", "x.jsonl", ".git", "Library", "repos", "b c", "T", "é", "ada", "Users", "tmp"]
    for _ in 0..<200 {
      let below = (0..<Int.random(in: 1...6, using: &random)).map { _ in names.randomElement(using: &random) ?? "a" }
      let isWorktree = place == "/Users/ada/.kage" && below.first == "repos" && below.count > 2
      guard !isWorktree else { continue }
      #expect(!Self.places.isOpen(place + "/" + below.joined(separator: "/")), "\(below)")
    }
  }

  @Test(arguments: closedByItself.filter { !$0.contains("claude-501") } + closedWithAllBelow)
  func anotherSpellingDoesNotOpenThem(_ place: String) {
    guard place != "/private/tmp/claude-501/Scratchpad" else { return }
    #expect(!Self.places.isOpen(place.uppercased()))
    #expect(!Self.places.isOpen(place.lowercased()))
    #expect(!Self.places.isOpen(place.decomposedStringWithCanonicalMapping))
  }

  @Test(arguments: closedWithAllBelow)
  func anAccentAfterASlashOrADotDoesNotOpenThem(_ place: String) {
    #expect(!Self.places.isOpen(place + "/\u{301}x"))
    #expect(!Self.places.isOpen(place + "/\u{301}x/y"))
    #expect(!Self.places.isOpen("/Users/ada/.\u{301}x/y"))
    #expect(!Self.places.isOpen("/\u{301}x"))
  }

  @Test(arguments: open + openByTheLetter)
  func whatLiesBelowAnOpenPlaceIsOpen(_ place: String) {
    #expect(Self.places.isOpen(place))
    #expect(Self.places.isOpen("/System/Volumes/Data" + place))
  }

  @Test(arguments: ["", "a", "Users/ada/x/y", "~/x/y", "./private/tmp/a/b"])
  func whatIsNoPlaceNeverOpens(_ place: String) { #expect(!Self.places.isOpen(place)) }

  @Test func whateverHoldsTheHomeFolderNeverOpens() {
    let places = DeviceNamedPlaces(homes: ["/Volumes/Work/people/team/ada", "/Users/ada"])
    for place in ["/Volumes/Work/people/team/ada", "/Volumes/Work/people/team", "/Volumes/Work/people"] {
      #expect(!places.isOpen(place), "\(place)")
    }
    #expect(places.isOpen("/Volumes/Work/people/team/grace"))
    #expect(places.isOpen("/Volumes/Work/people/team/ada/notes"))
    #expect(!places.isOpen("/Volumes/Work/people/team/ada/.ssh/config"))
    #expect(!places.isOpen("/Users/ada/Library/a"))
  }

  @Test func anAccountInsideAScratchpadOrAWorktreeStaysClosed() {
    let scratchpad = "/private/tmp/claude-501/s/1/scratchpad"
    let worktree = "/Users/ada/.kage/repos/app/fix"
    var places = Self.places
    places.closed += [scratchpad + "/account", worktree + "/account"]
    for folder in [scratchpad, worktree] {
      #expect(places.isOpen(folder + "/a.txt"))
      #expect(!places.isOpen(folder + "/account"))
      #expect(!places.isOpen(folder + "/account/projects/-a/b.jsonl"))
    }
  }

  static let keyNames = [
    ".env", ".env.local", ".ENV", "prod.env", ".envrc", "server.pem", "server.key", "AuthKey_AB12.p8", "cert.p12",
    "cert.pfx", "release.jks", "release.keystore", "debug.keystore", "putty.ppk", "passwords.kdbx",
    "login.keychain-db", "System.keychain", "id_rsa", "id_rsa.pub", "id_rsa.bak", "id_ed25519", "ID_ED25519",
    "id_ecdsa_sk", "id_work", ".netrc", "_netrc", ".npmrc", ".pypirc", ".pgpass", ".git-credentials",
    ".htpasswd", ".dockercfg", "credentials", "credentials.json", "Credentials.csv", ".credentials.json",
    "secrets.yml", "secrets.json", "client_secret_1.json", "auth.json", ".claude.json", "terraform.tfstate",
    "prod.tfvars", "kubeconfig", "key.agekey", ".vault-token", ".zsh_history", ".bash_history",
  ]

  @Test(arguments: keyNames)
  func aFileNamedLikeAKeyIsOne(_ name: String) {
    #expect(DeviceKeyFiles.isNamedLikeOne("/private/tmp/work/" + name))
  }

  @Test(arguments: [
    "claude-accounts.json", "claude-mcp-servers.json", "claude-mcp-removed.json",
    "claude-mcp-servers.json.unreadable-1800000000", "claude-mcp-removed.json.unreadable-1800000000",
    ".claude-mcp-servers.json.6D0F0C5E", "Claude-MCP-Removed.json",
  ])
  func kagesFilesWithServerSettingsNeverOpenWhereverTheConfigFolderIs(_ name: String) {
    #expect(DeviceKeyFiles.isNamedLikeOne("/Volumes/Work/config/kage/" + name))
    #expect(!Self.places.isOpen("/Users/ada/.config/kage/" + name))
  }

  @Test(arguments: [
    ".git/config", ".git", ".ssh/config", ".ssh", ".gnupg/a/b", ".aws/config", ".kube/cache/x", ".GIT/HEAD",
  ])
  func aFolderThatHoldsKeysHoldsThemAnywhere(_ name: String) {
    #expect(DeviceKeyFiles.isNamedLikeOne("/private/tmp/work/" + name))
  }

  @Test(arguments: [
    "a.md", "shot.png", "id_card.png", "identity.swift", "keys.md", "monkey", "environment.ts", "App.mobileprovision",
    ".gitignore", ".github/workflows/ci.yml", "env.example.md", "token.swift", "pem.txt", "author.json",
    "key/readme.md", "history.md",
  ])
  func anOrdinaryFileIsNot(_ name: String) {
    #expect(!DeviceKeyFiles.isNamedLikeOne("/private/tmp/work/" + name))
  }

  @Test(arguments: [
    "-----BEGIN PRIVATE KEY-----\nMII", "-----BEGIN RSA PRIVATE KEY-----", "-----BEGIN EC PRIVATE KEY-----",
    "-----BEGIN ENCRYPTED PRIVATE KEY-----", "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjE",
    "-----BEGIN PGP PRIVATE KEY BLOCK-----", "---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----",
    "PuTTY-User-Key-File-2: ssh-rsa", "PuTTY-User-Key-File-3: ssh-ed25519", "openssh-key-v1\0",
    "Bag Attributes\n    friendlyName: x\n-----BEGIN PRIVATE KEY-----\n", "\u{FEFF}-----BEGIN PRIVATE KEY-----",
    #"{"type":"service_account","private_key":"-----BEGIN PRIVATE KEY-----\n"}"#, "# created\nAGE-SECRET-KEY-1AB",
  ])
  func aFileThatStartsLikeAKeyIsOne(_ text: String) { #expect(DeviceKeyFiles.startsLikeOne(Data(text.utf8))) }

  @Test(arguments: [
    "", "# Notes", "-----BEGIN CERTIFICATE-----\nMII", "-----BEGIN PUBLIC KEY-----", "private key", "PRIVATE KEY",
  ])
  func anyOtherFileIsNot(_ text: String) { #expect(!DeviceKeyFiles.startsLikeOne(Data(text.utf8))) }

  @Test func keyFilesThatAreNotTextAreKnownByTheirFirstBytes() {
    #expect(DeviceKeyFiles.startsLikeOne(Data("kych".utf8) + Data([0, 1, 0, 0])))
    #expect(DeviceKeyFiles.startsLikeOne(Data([0x03, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5])))
    #expect(DeviceKeyFiles.startsLikeOne(Data([0xFE, 0xED, 0xFE, 0xED, 0, 0, 0, 2])))
    #expect(!DeviceKeyFiles.startsLikeOne(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])))
  }
}

nonisolated struct NamedPlacesOnDisk {
  let scratch: RemoteFileScratchDirectory

  var home: String { scratch.appending("home") }

  init() throws {
    scratch = try RemoteFileScratchDirectory()
    for folder in ["home/.claude/projects/-a", "home/.kage/claude-accounts/work", "home/.kage/repos/app/fix"] {
      try scratch.makeDirectory(folder)
    }
  }

  func link(_ name: String, to target: String) throws {
    let path = scratch.appending(name)
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
  }

  func places(accounts: [String] = []) -> DeviceNamedPlaces {
    DeviceNamedPlaces.onThisMac(
      homes: [home], accountFolders: [home + "/.claude"] + accounts,
      temporaryFolders: [scratch.appending("claude-tmp")])
  }
}

nonisolated extension DeviceNamedFilesPlacesTests {
  @Test func linksOutOfAnAccountOrAHiddenPlaceCloseWhereTheyLead() throws {
    let disk = try NamedPlacesOnDisk()
    defer { disk.scratch.remove() }
    let shared = try disk.scratch.makeDirectory("shared/projects")
    let ssh = try disk.scratch.makeDirectory("home/dotfiles/ssh")
    let profile = try disk.scratch.makeFile("home/dotfiles/zshrc")
    let library = try disk.scratch.makeDirectory("elsewhere/Library")
    try disk.link("account/projects", to: shared)
    try disk.link("home/.ssh", to: "dotfiles/ssh")
    try disk.link("home/.zshrc", to: profile)
    try disk.link("home/Library", to: library)
    try disk.link("home/.here", to: disk.home)
    try disk.link("home/.up", to: "..")
    try disk.link("home/.disk", to: "/private/var/tmp")
    try disk.link("home/shown", to: "/private/var/log")
    let places = disk.places(accounts: [disk.scratch.appending("account")])
    for place in [
      shared, shared + "/-a/b.jsonl", ssh, ssh + "/config", profile, library, library + "/a",
      disk.scratch.appending("account"), disk.scratch.appending("account/settings.json"), disk.home + "/.ssh/config",
      "/private/var/tmp/a", "/private/var/tmp/a/b.txt",
    ] {
      #expect(!places.isOpen(place), "\(place)")
    }
    for place in [
      disk.scratch.appending("shared/notes.md"), disk.home + "/dotfiles/vimrc", disk.home + "/notes/a.md",
      disk.home + "/.kage/repos/app/fix/a.md", "/private/var/log/a/b.txt",
    ] {
      #expect(places.isOpen(place), "\(place)")
    }
  }

  @Test func anAccountReachedThroughALinkIsClosedWhereItReallyIs() throws {
    let disk = try NamedPlacesOnDisk()
    defer { disk.scratch.remove() }
    let real = try disk.scratch.makeDirectory("real-account")
    try disk.link("account", to: real)
    let places = disk.places(accounts: [disk.scratch.appending("account") + "/"])
    #expect(!places.isOpen(real + "/projects/-a/b.jsonl"))
    #expect(places.isOpen(disk.scratch.appending("real-account-notes.md")))
  }

  @Test func claudesTemporaryFolderIsClosedWhereItReallyIs() throws {
    let disk = try NamedPlacesOnDisk()
    defer { disk.scratch.remove() }
    let real = try disk.scratch.makeDirectory("real-tmp")
    try disk.link("claude-tmp", to: real)
    let places = disk.places()
    #expect(!places.isOpen(real + "/s/1/tasks/a.output"))
    #expect(places.isOpen(real + "/s/1/scratchpad/a.png"))
    #expect(!places.isOpen("/private/tmp/claude-\(getuid())/s/1/tasks/a.output"))
    #expect(places.isOpen("/private/tmp/claude-\(getuid())/s/1/scratchpad/a.png"))
  }

  @Test func everyAccountKageKnowsIsFound() throws {
    let disk = try NamedPlacesOnDisk()
    defer { disk.scratch.remove() }
    try disk.scratch.makeFile(
      "home/.config/kage/claude-accounts.json",
      contents: #"{"accounts":[{"id":"a","name":"A","configDirectoryPath":"/Volumes/Work/a"},{"id":"b","name":"B"}]}"#)
    try disk.scratch.makeFile(
      "xdg/kage/claude-accounts.json", contents: #"{"accounts":[{"configDirectoryPath":"/Volumes/Work/x"}]}"#)
    let running = [
      ProcessLaunch(arguments: ["claude"], environment: ["CLAUDE_CONFIG_DIR": "/Volumes/Work/running"]),
      ProcessLaunch(arguments: ["claude"], environment: [:]),
    ]
    let found = ClaudeFolders.accounts(
      home: disk.home,
      environment: ["XDG_CONFIG_HOME": disk.scratch.appending("xdg"), "CLAUDE_CONFIG_DIR": "/Volumes/Work/own"],
      running: running)
    #expect(
      Set(found) == [
        disk.home + "/.claude", disk.home + "/.kage/claude-accounts/work", "/Volumes/Work/a", "/Volumes/Work/x",
        "/Volumes/Work/running", "/Volumes/Work/own",
      ])
  }

  @Test func aClaudeWithAnotherTemporaryFolderKeepsItClosedToo() {
    let running = ["/Volumes/Work/tmp", "relative"].map {
      ProcessLaunch(arguments: ["claude"], environment: ["CLAUDE_CODE_TMPDIR": $0])
    }
    #expect(ClaudeFolders.temporary(of: running, user: 7) == ["/Volumes/Work/tmp/claude-7"])
  }

  @Test func theRealFoldersOfThisMacAreClosedHoweverTheyAreSpelled() throws {
    let home = try #require(NSHomeDirectoryForUser(NSUserName()))
    let places = DeviceNamedPlaces.onThisMac(homes: [home], accountFolders: [home + "/.claude"], temporaryFolders: [])
    let folders =
      ["/", "/Users", "/tmp", "/private", "/var", "/var/folders", "/Volumes", "/etc", home]
      + [home + "/Library", home + "/.claude"].filter { access($0, F_OK) == 0 } + [NSTemporaryDirectory()]
    for folder in folders {
      var info = stat()
      try #require(stat(folder, &info) == 0)
      for spelling in [
        folder, folder + "/", folder + "/.", folder.uppercased(), "/System/Volumes/Data" + folder,
        "/.vol/\(info.st_dev)/\(info.st_ino)", "/.nofollow" + folder, "/tmp/../.." + folder,
      ] {
        guard let real = DeviceGateFiles.canonicalPath(spelling) else { continue }
        #expect(!places.isOpen(real), "\(spelling) is \(real)")
      }
    }
  }
}
