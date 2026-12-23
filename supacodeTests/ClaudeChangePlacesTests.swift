import Foundation
import Testing

@testable import supacode

nonisolated struct ClaudeChangePlacesTests {
  @Test(arguments: [
    "id_rsa", "credentials.json", "secrets.yml", "server.pem", "auth.json", "kubeconfig", "Server.KEY",
    "secrets.d/../id_rsa",
  ])
  func aFileWithAKeysNameGivesNothing(_ name: String) throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    guard !name.contains("..") else {
      #expect(try project.write(project.project + "/" + name, "two\n").problem == .otherSpelling)
      return
    }
    let path = project.project + "/" + name
    #expect(try project.write(path, "two\n").problem == .keyFile)
    try project.put(name, "one\n")
    #expect(try project.write(path, "two\n").problem == .keyFile)
    #expect(try project.edit(path, "one", "two").problem == .keyFile)
  }

  @Test func aFileThatBeginsLikeAKeyGivesNothing() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let kind = ["OPENSSH", "PRIVATE", "KEY"].joined(separator: " ")
    let key = "-----BEGIN \(kind)-----\nmade up\n-----END \(kind)-----\n"
    let path = try project.put("a.txt", key)
    #expect(try project.edit(path, "made up", "other").problem == .keyFile)
    #expect(try project.write(path, "nothing\n").problem == .keyFile)
    #expect(try project.write(project.project + "/new.txt", key).problem == .keyFile)
    let plain = try project.put("b.txt", "one\n")
    #expect(try project.write(plain, key).problem == .keyFile)
    try project.put("c.txt", Data("kych".utf8) + Data([0, 0xFF]))
    #expect(try project.write(project.project + "/c.txt", "x\n").problem == .keyFile)
  }

  /// Whatever gives a change, the Files view opens too.
  @Test func nothingTheFilesViewRefusesIsEverInAChange() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    try project.put("a.txt", "one\n")
    try project.put("folder/b.txt", "one\n")
    try project.put("locked.txt", "one\n")
    try project.scratch.makeFile("home/away/a.txt", contents: "one\n")
    try project.scratch.makeFile("home/project-two/a.txt", contents: "one\n")
    for (name, target) in [("out", "away"), ("in", "project/folder"), ("out.txt", "away/a.txt")] {
      try FileManager.default.createSymbolicLink(
        atPath: project.project + "/" + name, withDestinationPath: project.home + "/" + target)
    }
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: project.project + "/locked.txt")
    let paths = [
      "project/a.txt", "project/folder/b.txt", "project/locked.txt", "project/out/a.txt", "project/in/b.txt",
      "project/out.txt", "project/folder", "project-two/a.txt", "away/a.txt", "project/../away/a.txt",
    ]
    var changes = 0
    for root in [project.project, project.home, project.scratch.path, "/"] {
      let files = DeviceGateFiles(
        projectRoots: [root], homes: [project.home], handler: RemoteFileRequestHandler(kageVersion: nil))
      for path in paths.map({ project.home + "/" + $0 }) {
        let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
        guard let change = try? project.change(message, project: root).get() else { continue }
        changes += 1
        let read = RemoteFileRequest.read(id: 1, path: change.place, maxBytes: 1024)
        let line = files.answer(read).line
        let answer = try JSONDecoder().decode(RemoteFileResponse<RemoteFileReadResult>.self, from: line)
        #expect(answer.result?.data == Data("one\n".utf8), "\(path)")
      }
    }
    #expect(changes == 2)
  }

  /// What is checked and what is read come from one open file, so there is one open of the file and one of its folder.
  @Test func nothingIsOpenedASecondTime() throws {
    let text = try KageSources.changeFiles().map(\.text).joined()
    func found(_ pattern: some RegexComponent<Substring>) -> [String] {
      text.matches(of: pattern).map { String($0.output) }.sorted()
    }
    #expect(
      found(/DeviceOpenFile(?:\.init)?\([^)]*\)/) == [
        "DeviceOpenFile(name, in: folder, links: .refused)", "DeviceOpenFile(path, links: .refused)",
      ])
    #expect(
      found(/DeviceOpenFile\.\w+[^)]*\)/) == [
        "DeviceOpenFile.contains(path, in: root)", "DeviceOpenFile.realPlace(walked, links: .refused)",
      ])
    #expect(found(/Self\.folder\(/).count == 1)
    #expect(found(/Self\.text\(of: [^)]*\)/) == ["Self.text(of: file)"])
    #expect(found(/\w+\.read\(/) == ["file.read("])
    #expect(Set(found(/\bfiles\.\w+/)) == ["files.isInsideProject"])
  }

  @Test func theDiskIsReachedOnlyThroughTheGuards() throws {
    let files = try KageSources.changeFiles()
    #expect(files.count >= 2)
    let own = [
      "FileManager", "FileHandle", "contentsOf", "contentsOfFile", "URL(", "InputStream", "open(", "openat", "fopen",
      "stat(", "lstat", "fcntl", "realpath", "readlink", "Darwin", "Process(", "mmap", "NSData", "DispatchIO",
    ]
    for (name, text) in files {
      for token in own where text.contains(token) && token != "stat(" { Issue.record("\(name) has \(token)") }
      let looks = text.matches(of: /(\w+)\.stat\(\)/).map { String($0.1) }
      #expect(Set(looks).isSubset(of: ["file", "folder"]), "\(name)")
      #expect(text.matches(of: /stat\(/).count == looks.count, "\(name)")
    }
    let all = files.map(\.text).joined()
    for guardName in [
      "DeviceOpenFile(", "DeviceGateFiles(", "DeviceKeyFiles.isNamedLikeOne", "DeviceKeyFiles.startsLikeOne",
      "MacGuardedPlaces(",
    ] {
      #expect(all.contains(guardName), "\(guardName)")
    }
    for rule in ["id_rsa", "PRIVATE KEY", "credentials", ".ssh", "kych", "/Users"] {
      #expect(!all.contains(rule), "a copy of a guard's rule: \(rule)")
    }
  }
}
