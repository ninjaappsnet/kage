import Foundation
import Testing

@testable import KageMobileKit

extension MacLinkTests {
  @Test(.timeLimit(.minutes(1)))
  func onlyTheEndOfALongStandardErrorIsKeptAndItsLastLineIsTheReason() async throws {
    let link = try await ScriptedTypingGate().open(
      """
      s='€'; i=0; while [ $i -lt 14 ]; do s="$s$s"; i=$((i+1)); done
      printf '%s\\n%s\\n' "$s" "Error: the forge said no" >&2
      exit 1
      """, options: "restrict")
    let output = try await link.run(.closeTab(worktreeID: "/app", tabID: UUID()), .whileConnected)
    await link.close()
    #expect(output.exitStatus == 1)
    #expect(output.errors.count <= 4_096)
    #expect(output.errors.count >= 4_090)
    #expect(String(bytes: output.errors, encoding: .utf8) != nil, "the kept end starts inside a character")
    #expect(ActionOutcome(.success(output)) == .failed("the forge said no"))
  }
}
