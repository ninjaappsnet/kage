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

  var hints: [String] { elements.compactMap(\.accessibilityHint) }

  /// The texts with a link in them.
  var links: [String] {
    elements.filter { element in
      element.accessibilityCustomRotors?.contains { $0.systemRotorType == .link } == true
        || element.accessibilityTraits.contains(.link)
    }.compactMap(\.accessibilityLabel)
  }

  var messages: [(label: String, top: CGFloat)] {
    elements.compactMap { element in element.accessibilityLabel.map { ($0, element.accessibilityFrame.minY) } }
  }

  func element(_ label: String) -> NSObject? { elements.first { $0.accessibilityLabel == label } }

  func all(_ label: String) -> [NSObject] { elements.filter { $0.accessibilityLabel == label } }

  func finds(_ label: String) async -> NSObject? {
    _ = await window.becomes { self.element(label) != nil }
    return element(label)
  }

  func finds(where isWanted: (String) -> Bool) async -> NSObject? {
    _ = await window.becomes { self.labels.contains(where: isWanted) }
    return elements.first { $0.accessibilityLabel.map(isWanted) ?? false }
  }

  func menuTitles(inMenuOf label: String) async -> [String] {
    guard await finds(label)?.accessibilityActivate() == true else { return [] }
    var titles: [String] = []
    _ = await window.becomes {
      titles = self.openMenus().flatMap(\.actions).map(\.title)
      return !titles.isEmpty
    }
    return titles
  }

  func barMenuItem(_ title: String, inMenuOf label: String) async -> UIAction? {
    _ = await window.becomes { self.barControl(label) != nil }
    guard let control = barControl(label) else { return nil }
    Self.presentMenu(of: control)
    var item: UIAction?
    _ = await window.becomes {
      item = self.openMenus().flatMap(\.actions).first { $0.title == title }
      return item != nil
    }
    return item
  }

  private func barControl(_ label: String) -> UIControl? {
    window.window.all(UIControl.self).first { $0.accessibilityLabel == label }
  }

  /// Activates what has the label. A button in a bar answers only to a tap.
  func activate(_ element: NSObject) -> Bool {
    if element.accessibilityActivate() { return true }
    guard let control = element as? UIControl, control.isEnabled else { return false }
    control.sendActions(for: .touchUpInside)
    return true
  }

  /// What the elements offer besides being activated.
  var actions: [String] { elements.flatMap { $0.accessibilityCustomActions ?? [] }.map(\.name) }

  /// Performs the first action of that name, whichever element offers it.
  func act(_ name: String) async -> Bool {
    guard await window.becomes({ self.actions.contains(name) }) else { return false }
    let action = elements.flatMap { $0.accessibilityCustomActions ?? [] }.first { $0.name == name }
    return action.flatMap { $0.actionHandler?($0) } ?? false
  }

  func customActions(of label: String) async -> [String] {
    await finds(label)?.accessibilityCustomActions?.map(\.name) ?? []
  }

  func performCustomAction(_ name: String, of label: String) async -> Bool {
    guard let action = await finds(label)?.accessibilityCustomActions?.first(where: { $0.name == name }) else {
      return false
    }
    return action.actionHandler?(action) ?? false
  }

  func menuItem(_ title: String, inMenuOf label: String) async -> UIAction? {
    guard await finds(label)?.accessibilityActivate() == true else { return nil }
    var item: UIAction?
    _ = await window.becomes {
      item = self.openMenus().flatMap(\.actions).first { $0.title == title }
      return item != nil
    }
    return item
  }

  /// Performs a menu's item and closes the menu, as a tap does.
  func choose(_ title: String, inMenuOf label: String) async -> Bool {
    guard let item = await menuItem(title, inMenuOf: label) else { return false }
    item.performWithSender(nil, target: nil)
    for control in window.window.all(UIControl.self) { control.contextMenuInteraction?.dismissMenu() }
    return await window.becomes { self.openMenus().isEmpty }
  }

  private var elements: [NSObject] { Self.elements(in: window.window) }

  private static func presentMenu(of control: UIControl) {
    guard let interaction = control.contextMenuInteraction else { return }
    let selector = NSSelectorFromString("_presentMenuAtLocation:")
    guard interaction.responds(to: selector), let implementation = interaction.method(for: selector) else { return }
    typealias Present = @convention(c) (AnyObject, Selector, CGPoint) -> Void
    unsafeBitCast(implementation, to: Present.self)(
      interaction, selector, CGPoint(x: control.bounds.midX, y: control.bounds.midY))
  }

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

  static func elements(in object: NSObject) -> [NSObject] {
    if (object as? UICollectionViewCell)?.isHidden == true { return [] }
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

extension UIMenu {
  /// The items of the menu and its sections.
  fileprivate var actions: [UIAction] {
    children.flatMap { ($0 as? UIMenu)?.actions ?? [$0 as? UIAction].compactMap(\.self) }
  }
}

extension NSObject {
  /// SwiftUI's elements know what contains them, but not under a public type.
  var scrollViewsAround: [UIScrollView] {
    let container = Selector(("accessibilityContainer"))
    let around = sequence(first: self) { here in
      let next = here.responds(to: container) ? here.perform(container)?.takeUnretainedValue() as? NSObject : nil
      return next ?? (here as? UIView)?.superview
    }
    return around.dropFirst().compactMap { $0 as? UIScrollView }
  }
}

extension UIView {
  func all<Found: UIView>(_ kind: Found.Type) -> [Found] {
    [self as? Found].compactMap(\.self) + subviews.flatMap { $0.all(kind) }
  }
}
