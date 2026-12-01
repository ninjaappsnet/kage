// Prints how many seconds macOS takes to report one file change through FSEvents, or "timeout".
import CoreServices
import Foundation

let timeout = CommandLine.arguments.count > 1 ? Double(CommandLine.arguments[1]) ?? 10 : 10
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ci-runner-gate-fslag-\(getpid())")
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let marker = directory.appendingPathComponent("marker-\(UUID().uuidString)")

final class Box: @unchecked Sendable {
    var seen: Date?
    let done = DispatchSemaphore(value: 0)
}
let box = Box()
var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: nil, release: nil, copyDescription: nil)
let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
    let names = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
    if names.contains(where: { $0.contains("marker-") }), let info {
        let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
        if box.seen == nil {
            box.seen = Date()
            box.done.signal()
        }
    }
}
guard let stream = FSEventStreamCreate(
    nil, callback, &context, [directory.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0,
    FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))
else { print("timeout"); exit(0) }
FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "fslag"))
FSEventStreamStart(stream)
let written = Date()
FileManager.default.createFile(atPath: marker.path, contents: Data("x".utf8))
_ = box.done.wait(timeout: .now() + timeout)
FSEventStreamStop(stream)
FSEventStreamInvalidate(stream)
if let seen = box.seen { print(String(format: "%.3f", seen.timeIntervalSince(written))) } else { print("timeout") }
