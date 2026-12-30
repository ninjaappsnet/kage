import SwiftUI
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct AccessibilityClientTests {
  @Observable
  final class Bar {
    var hasMenu: Bool

    init(hasMenu: Bool) { self.hasMenu = hasMenu }

    nonisolated deinit {}
  }

  struct Page: View {
    let bar: Bar

    var body: some View {
      NavigationStack {
        Text("A page")
          .toolbar {
            if bar.hasMenu {
              Menu("Workspace", systemImage: "line.3.horizontal.decrease") { Button("Home") {} }
            }
          }
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aBarsMenuIsFoundAtOnceAndWhenItComesLater(_ isThereAtOnce: Bool) async throws {
    let bar = Bar(hasMenu: isThereAtOnce)
    let window = try ShownWindow(Page(bar: bar))
    let reader = AccessibilityClient(window)
    try #require(await reader.finds("A page") != nil)

    let title = Task { await reader.barMenuItem("Home", inMenuOf: "Workspace")?.title }
    var frames = 0
    _ = await window.becomes {
      frames += 1
      return frames == 5
    }
    bar.hasMenu = true

    #expect(await title.value == "Home")
  }

  @Test
  func whatIsInAHiddenViewIsReadOnlyOnceItIsShown() throws {
    let window = try ShownWindow(Text("A page"))
    let reader = AccessibilityClient(window)
    let word = UILabel()
    word.text = "A word"
    let box = UIView()
    box.addSubview(word)
    window.window.addSubview(box)
    #expect(reader.labels.contains("A word"))
    box.isHidden = true
    #expect(!reader.labels.contains("A word"))
    box.isHidden = false
    #expect(reader.labels.contains("A word"))
  }
}
