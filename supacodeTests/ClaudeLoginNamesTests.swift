import Foundation
import Testing

@testable import supacode

struct ClaudeLoginNamesTests {
  private typealias Folder = ClaudeLoginNames.Folder

  private func names(_ takes: [Folder]...) -> ClaudeLoginNames {
    var names = ClaudeLoginNames()
    for folders in takes { names.take(folders) }
    return names
  }

  private let anna = Folder(accountID: "main", name: "Anna", login: "a")
  private let ben = Folder(accountID: "work", name: "Ben", login: "b")

  @Test func eachFoldersNameGoesToItsLogin() {
    let names = names([anna, ben])
    #expect(names.entry(of: "main") == .init(name: "Anna"))
    #expect(names.entry(of: "work") == .init(name: "Ben"))
  }

  @Test func anotherLoginIsUnnamedAndTheOldOneBringsItsNameBack() {
    var names = names([anna, ben], [Folder(accountID: "work", name: "Ben", login: "c")])
    #expect(names.entry(of: "work") == .init(name: "Unnamed login", isNamed: false))
    names.take([Folder(accountID: "work", name: "Unnamed login", login: "b")])
    #expect(names.entry(of: "work") == .init(name: "Ben"))
  }

  @Test func aLoginThatMovesToAnotherFolderKeepsItsName() {
    let names = names([anna, ben], [Folder(accountID: "work", name: "Ben", login: "a")])
    #expect(names.entry(of: "work")?.name == "Anna")
  }

  @Test func furtherUnnamedLoginsAreNumbered() {
    let names = names(
      [anna, ben],
      [Folder(accountID: "main", name: "Anna", login: "c"), Folder(accountID: "work", name: "Ben", login: "d")])
    #expect(names.entry(of: "main")?.name == "Unnamed login")
    #expect(names.entry(of: "work")?.name == "Unnamed login 2")
  }

  @Test func twoNamesForOneLoginAreOffered() {
    let names = names([anna, Folder(accountID: "work", name: "Ben", login: "a")])
    #expect(names.entry(of: "main") == .init(name: "Unnamed login", isNamed: false, offered: ["Anna", "Ben"]))
    #expect(names.entry(of: "work") == names.entry(of: "main"))
  }

  @Test func oneNameInTwoSpellingsIsNoQuestion() {
    let names = names([anna, Folder(accountID: "work", name: "anna", login: "a")])
    #expect(names.entry(of: "work") == .init(name: "Anna"))
  }

  @Test func aNewFolderNamesALoginWithoutAName() {
    let names = names([anna], [Folder(accountID: "main", name: "Anna", login: "b")], [ben])
    #expect(names.entry(of: "main") == .init(name: "Ben"))
  }

  @Test func aNewFolderDoesNotRenameALogin() {
    let names = names([anna], [Folder(accountID: "work", name: "Ben", login: "a")])
    #expect(names.entry(of: "work")?.name == "Anna")
  }

  @Test func afterTheNamesAreLostAPlaceholderIsNoName() {
    let names = names([Folder(accountID: "work", name: "Unnamed login 2", login: "b")])
    #expect(names.entry(of: "work") == .init(name: "Unnamed login", isNamed: false))
  }
}

struct ClaudeLoginReadTests {
  private let key = Data("made-up key".utf8)

  private func withFile(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claude-login-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder.appending(path: ".claude.json"))
  }

  private func state(account: String, organisation: String) -> Data {
    Data(
      """
      {"projects": {}, "oauthAccount": {"accountUuid": "\(account)", "organizationUuid": "\(organisation)",
       "emailAddress": "anna@example.com", "organizationName": "Example"}}
      """.utf8)
  }

  @Test func theFingerprintTellsAccountOrganisationAndMacApart() throws {
    try withFile { url in
      try state(account: "a", organisation: "o").write(to: url)
      let login = try #require(ClaudeLogin.read(globalStateURL: url, key: key))
      #expect(login.email == "anna@example.com")
      #expect(login.organisation == "Example")
      #expect(ClaudeLogin.read(globalStateURL: url, key: key) == login)
      #expect(ClaudeLogin.read(globalStateURL: url, key: Data("another".utf8))?.fingerprint != login.fingerprint)
      for (account, organisation) in [("b", "o"), ("a", "p")] {
        try state(account: account, organisation: organisation).write(to: url)
        #expect(ClaudeLogin.read(globalStateURL: url, key: key)?.fingerprint != login.fingerprint)
      }
    }
  }

  @Test func aFileWithoutALoginHoldsNone() throws {
    try withFile { url in
      #expect(ClaudeLogin.read(globalStateURL: url, key: key) == nil)
      for text in ["{}", #"{"oauthAccount": null}"#, #"{"oauthAccount": {"accountUu"#] {
        try Data(text.utf8).write(to: url)
        #expect(ClaudeLogin.read(globalStateURL: url, key: key) == nil)
      }
    }
  }

  @Test func aReplacedFileHasAnotherStamp() throws {
    try withFile { url in
      #expect(ClaudeLoginStamp.read(url) == nil)
      try Data("one".utf8).write(to: url)
      let stamp = try #require(ClaudeLoginStamp.read(url))
      #expect(ClaudeLoginStamp.read(url) == stamp)
      try Data("two".utf8).write(to: url, options: .atomic)
      #expect(ClaudeLoginStamp.read(url) != stamp)
    }
  }
}
