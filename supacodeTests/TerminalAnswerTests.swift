import AppKit
import Foundation
import GhosttyKit
import Testing

@testable import supacode

@MainActor
struct TerminalAnswerTests {
  /// zmx takes the rest of an answer cut in two for typing, and drops the answer of the terminal that leads.
  @Test(.timeLimit(.minutes(1)))
  func theAnswerAboutStatusReportsArrivesInOnePiece() async throws {
    let folder = URL.temporaryDirectory.appending(path: "kage-answer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = folder.appending(path: "ask.pl")
    let answers = folder.appending(path: "answers")
    let ask = #"""
      system("stty raw -echo"); $| = 1; my @reads;
      for (1..20) {
        print "\e]7501;?\a";
        my $all = "";
        until ($all =~ /\a/) {
          sysread(STDIN, my $read, 4096) or last;
          $all .= $read; push @reads, unpack("H*", $read);
        }
      }
      open(my $out, ">", "$ARGV[0].part"); print $out join("\n", @reads); close($out);
      rename("$ARGV[0].part", $ARGV[0]); sleep 60;
      """#
    try Data(ask.utf8).write(to: program)
    let surface = GhosttySurfaceView(
      id: UUID(), runtime: GhosttyRuntime(), workingDirectory: folder,
      command: "/usr/bin/perl \(program.path(percentEncoded: false)) \(answers.path(percentEncoded: false))",
      environmentVariables: [:], commandWrapper: [], disableShellIntegration: true, fontSize: nil,
      initialGeometry: ContentGeometry.fallback, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { surface.closeSurface() }
    while !FileManager.default.fileExists(atPath: answers.path(percentEncoded: false)) {
      try await ContinuousClock().sleep(for: .milliseconds(50))
    }
    let reads = try String(contentsOf: answers, encoding: .utf8).split(separator: "\n")
    #expect(reads.count == 20)
    #expect(reads.allSatisfy { $0.hasPrefix("1b5d373530313b") && $0.hasSuffix("07") })
  }
}
