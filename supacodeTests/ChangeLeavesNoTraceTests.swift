import Foundation
import Testing

@testable import supacode

nonisolated struct ChangeLeavesNoTraceTests {
  @Test func nothingIsLoggedOrKept() throws {
    let files = try KageSources.changeFiles()
    #expect(files.count >= 2)
    for (name, text) in files {
      for token in [
        "SupaLogger", "Logger", "print(", "NSLog", "os_log", "DeviceGateLog", "UserDefaults", "@Shared", "write(",
        "createFile", "Pasteboard", "static var", "Notification", "fatalError", "precondition", "assert",
      ] {
        #expect(!text.contains(token), "\(name) has \(token)")
      }
    }
  }

  @Test func theReasonIsOneOfAClosedListAndHoldsNothingElse() throws {
    #expect(MemoryLayout<ClaudeFileChange.Silence>.size == 1)
    for silence in ClaudeFileChange.Silence.allCases {
      #expect(silence.rawValue.allSatisfy { $0.isASCII && $0.isLetter }, "\(silence)")
      #expect(Mirror(reflecting: silence).children.isEmpty)
    }
  }

  @Test func theProjectIsAsItWasAfterwards() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let path = try project.put("a.txt", "one\n")
    let before = try state(of: project)
    #expect(try project.edit(path, "one", "two").problem == nil)
    #expect(try project.write(project.project + "/new.txt", "two\n").problem == nil)
    #expect(try project.write(project.project + "/.env", "two\n").problem == .hiddenName)
    #expect(try state(of: project) == before)
  }

  private func state(of project: ClaudeChangeProject) throws -> [String] {
    let names = try #require(FileManager.default.enumerator(atPath: project.scratch.path)).compactMap { $0 as? String }
    return try names.sorted().map { name in
      let info = try FileManager.default.attributesOfItem(atPath: project.scratch.appending(name))
      return "\(name) \(info[.size] ?? "") \(info[.modificationDate] ?? "") \(info[.systemFileNumber] ?? "")"
    }
  }
}
