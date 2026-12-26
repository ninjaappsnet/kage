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

  /// Whatever isn't declared in these files or listed here could take a path or a content out of them.
  @Test func theyCallNothingThatIsNotListed() throws {
    let walk = KageSources.root.appending(path: "supacode/DeviceGate/MacGuardedPlaces.swift")
    let files = try KageSources.changeFiles() + [("MacGuardedPlaces.swift", String(contentsOf: walk, encoding: .utf8))]
    let declared = Set(
      files.flatMap { $0.text.matches(of: /\b(?:func|struct|enum|case|init) *(\w+)/).map { String($0.1) } })
    let listed: Set = [
      "Data", "Int", "Int64", "Set", "String", "Substring", "UInt8", "init", "Self",
      "JSONDecoder", "container", "decode", "hash", "success", "failure",
      "stat", "lstat", "readlink", "look", "target", "tool", "isFolder",
      "getpwuid_r", "getuid", "passwd", "home", "withUnsafeMutableBufferPointer", "DevicePlace", "DeviceGateFiles",
      "DeviceOpenFile",
      "RemoteFileRequestHandler", "hasSecondName", "head", "isAtOrBelow", "isFileOrFolder", "isInsideProject",
      "isNamedLikeOne", "read", "realPlace", "startsLikeOne",
      "abs", "allSatisfy", "append", "compactMap", "contains", "count", "dropFirst", "dropLast", "elementsEqual",
      "enumerated",
      "filter", "firstIndex", "flatMap", "insert", "isSuperset", "joined", "map", "max", "min", "popFirst", "prefix",
      "reduce", "reversed", "sorted", "split", "starts", "stride", "zip",
      "throws",
    ]
    for (name, text) in files {
      let called = Set(
        text.matches(of: /(\w+)[?!]?\(/).map { String($0.1) }
          + text.matches(of: /\.(\w+) *\{/).map { String($0.1) })
      #expect(called.subtracting(declared).subtracting(listed) == [], "\(name)")
      let words = Set(text.matches(of: /\w+/).map { String($0.output) })
      let writers: Set = [
        "print", "debugPrint", "dump", "syslog", "vsyslog", "NSLog", "Logger", "SupaLogger", "puts", "fputs",
        "stdout", "stderr", "standardOutput", "standardError",
      ]
      #expect(words.isDisjoint(with: writers), "\(name)")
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
