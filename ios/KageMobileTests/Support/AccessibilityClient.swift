import Synchronization
import UIKit

/// SwiftUI builds its accessibility tree only while a client such as a UI test has switched automation on.
@MainActor
final class AccessibilityClient {
  private nonisolated static let clients = Mutex(0)
  private let window: ShownWindow

  init(_ window: ShownWindow) {
    self.window = window
    Self.clients.withLock { clients in
      if clients == 0 { Self.switchAutomation(on: true) }
      clients += 1
    }
  }

  nonisolated deinit {
    Self.clients.withLock { clients in
      clients -= 1
      if clients == 0 { Self.switchAutomation(on: false) }
    }
  }

  var labels: [String] { elements.compactMap(\.accessibilityLabel) }

  func element(_ label: String) -> NSObject? { elements.first { $0.accessibilityLabel == label } }

  func finds(_ label: String) async -> NSObject? {
    _ = await window.becomes { self.element(label) != nil }
    return element(label)
  }

  func finds(where isWanted: (String) -> Bool) async -> NSObject? {
    _ = await window.becomes { self.labels.contains(where: isWanted) }
    return elements.first { $0.accessibilityLabel.map(isWanted) ?? false }
  }

  func menuItem(_ title: String, inMenuOf label: String) async -> UIAction? {
    guard await finds(label)?.accessibilityActivate() == true else { return nil }
    var item: UIAction?
    _ = await window.becomes {
      item = self.openMenus().flatMap(\.children).compactMap { $0 as? UIAction }.first { $0.title == title }
      return item != nil
    }
    return item
  }

  private var elements: [NSObject] { Self.elements(in: window.window) }

  private func openMenus() -> [UIMenu] {
    var menus: [UIMenu] = []
    for control in window.window.all(UIControl.self) {
      control.contextMenuInteraction?.updateVisibleMenu { menu in
        menus.append(menu)
        return menu
      }
    }
    return menus
  }

  private static func elements(in object: NSObject) -> [NSObject] {
    if object.isAccessibilityElement { return [object] }
    let children = object.accessibilityElements as? [NSObject] ?? (object as? UIView)?.subviews ?? []
    return children.flatMap(elements)
  }

  private nonisolated static func switchAutomation(on isOn: Bool) {
    typealias Switch = @convention(c) (Int32) -> Void
    let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW)
    guard let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
    unsafeBitCast(symbol, to: Switch.self)(isOn ? 1 : 0)
  }
}

extension UIView {
  func all<Found: UIView>(_ kind: Found.Type) -> [Found] {
    [self as? Found].compactMap(\.self) + subviews.flatMap { $0.all(kind) }
  }
}
