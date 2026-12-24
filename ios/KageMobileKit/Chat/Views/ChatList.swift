import SwiftUI
import UIKit

/// The lines of a chat in a list that says itself where it stays when lines come, go or change their height.
struct ChatList<Row: View>: UIViewRepresentable {
  let lines: [ChatLine]
  let hasOlder: Bool
  /// Goes to the newest line each time it changes.
  let jumps: Int
  @Binding var isAtEnd: Bool
  let onNearStart: () -> Void
  /// A row calls `hold` before it changes its height, to stay where it is.
  @ViewBuilder let row: (_ line: ChatLine, _ hold: @escaping () -> Void) -> Row

  func makeCoordinator() -> ChatListCoordinator<Row> { ChatListCoordinator(self) }

  func makeUIView(context: Context) -> ChatCollectionView { context.coordinator.makeView() }

  func updateUIView(_ view: ChatCollectionView, context: Context) { context.coordinator.update(self, view) }
}

@MainActor
final class ChatListCoordinator<Row: View> {
  private var list: ChatList<Row>
  private var lines: [ChatLine.ID: ChatLine] = [:]
  private var source: UICollectionViewDiffableDataSource<Int, ChatLine.ID>?

  init(_ list: ChatList<Row>) { self.list = list }

  nonisolated deinit {}

  func makeView() -> ChatCollectionView {
    let view = ChatCollectionView()
    let registration = UICollectionView.CellRegistration<UICollectionViewCell, ChatLine.ID> {
      [weak self, weak view] cell, _, id in
      guard let self, let line = lines[id] else { return }
      let row = list.row(line) { view?.hold(id) }
      cell.contentConfiguration = UIHostingConfiguration { row }.margins(.all, 0).minSize(width: 0, height: 0)
    }
    let source = UICollectionViewDiffableDataSource<Int, ChatLine.ID>(collectionView: view) { view, path, id in
      view.dequeueConfiguredReusableCell(using: registration, for: path, item: id)
    }
    self.source = source
    view.lineID = { [weak source] in source?.itemIdentifier(for: $0) }
    view.path = { [weak source] in source?.indexPath(for: $0) }
    view.onPlaceChange = { [weak self] place in self?.moved(to: place) }
    return view
  }

  func update(_ list: ChatList<Row>, _ view: ChatCollectionView) {
    let before = self.list
    self.list = list
    view.hasOlder = list.hasOlder
    if list.jumps != before.jumps { view.goToEnd() }
    if view.isNearStart, list.hasOlder { Task { list.onNearStart() } }
    guard lines.isEmpty || list.lines != before.lines, let source else { return }
    let shown = lines
    lines = Dictionary(uniqueKeysWithValues: list.lines.map { ($0.id, $0) })
    var snapshot = NSDiffableDataSourceSnapshot<Int, ChatLine.ID>()
    snapshot.appendSections([0])
    snapshot.appendItems(list.lines.map(\.id))
    let changed = list.lines.compactMap { line in shown[line.id].flatMap { $0 != line ? (old: $0, new: line) : nil } }
    // UIKit doesn't draw a view that a reconfigured cell gets new, so a line that gets or loses one gets a new cell.
    snapshot.reloadItems(changed.filter { $0.old.saysPlanAnswer != $0.new.saysPlanAnswer }.map(\.new.id))
    snapshot.reconfigureItems(changed.filter { $0.old.saysPlanAnswer == $0.new.saysPlanAnswer }.map(\.new.id))
    view.keepPlace { source.apply(snapshot, animatingDifferences: false) }
  }

  private func moved(to place: ChatCollectionView.Place) {
    if list.isAtEnd != place.isAtEnd { list.isAtEnd = place.isAtEnd }
    if place.isNearStart, list.hasOlder { list.onNearStart() }
  }
}

final class ChatCollectionView: UICollectionView {
  struct Place: Equatable {
    var isAtEnd: Bool
    var isNearStart: Bool
    var lineCount: Int
  }

  private enum Anchor: Equatable {
    case end
    case line(ChatLine.ID, top: CGFloat)
  }

  private static let olderHeight: CGFloat = 44
  private static let margin: CGFloat = 12
  private static let endTolerance: CGFloat = 24
  private static let nudge: CGFloat = 30

  var lineID: (IndexPath) -> ChatLine.ID? = { _ in nil }
  var path: (ChatLine.ID) -> IndexPath? = { _ in nil }
  var onPlaceChange: (Place) -> Void = { _ in }

  private let older = UIActivityIndicatorView(style: .medium)
  private var anchor = Anchor.end
  private var isArranging = false
  private var isKeepingPlace = false
  private var isHeld = false
  private var told: Place?

  init() {
    super.init(frame: .zero, collectionViewLayout: Self.layout)
    backgroundColor = .clear
    alwaysBounceVertical = true
    allowsSelection = false
    keyboardDismissMode = .interactive
    contentInset = UIEdgeInsets(top: Self.margin, left: 0, bottom: Self.margin, right: 0)
    older.hidesWhenStopped = true
    addSubview(older)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  nonisolated deinit {}

  var isNearStart: Bool { told?.isNearStart == true }

  var hasOlder = false {
    didSet {
      guard hasOlder != oldValue else { return }
      contentInset.top = hasOlder ? Self.olderHeight : Self.margin
      if hasOlder { older.startAnimating() } else { older.stopAnimating() }
    }
  }

  override var contentOffset: CGPoint {
    didSet { if !isArranging, contentOffset != oldValue { rememberPlace() } }
  }

  /// Stays where the reader is while `change` adds, removes or changes lines.
  func keepPlace(_ change: () -> Void) {
    let kept = anchor
    isArranging = true
    change()
    isArranging = false
    anchor = kept
    isKeepingPlace = true
    setNeedsLayout()
    layoutIfNeeded()
    isKeepingPlace = false
  }

  func hold(_ line: ChatLine.ID) {
    guard let top = top(of: line) else { return }
    anchor = .line(line, top: top - contentOffset.y)
    isHeld = true
  }

  func goToEnd() {
    anchor = .end
    isHeld = false
    setNeedsLayout()
  }

  override func layoutSubviews() {
    isArranging = true
    super.layoutSubviews()
    if bounds.height > 0, numberOfSections > 0, isKeepingPlace || !isFollowingFinger { arrange() }
    isArranging = false
    older.center = CGPoint(x: bounds.midX, y: -Self.olderHeight / 2)
    tell()
  }

  private var isFollowingFinger: Bool { isTracking || isDragging || isDecelerating }

  private func arrange() {
    for _ in 1...8 {
      guard let wanted = wantedOffset, abs(wanted - contentOffset.y) > 0.5 else { return }
      contentOffset.y = wanted
      super.layoutSubviews()
    }
  }

  private var endOffset: CGFloat {
    max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
  }

  private var wantedOffset: CGFloat? {
    switch anchor {
    case .end: endOffset
    case .line(let line, let top): self.top(of: line).map { max(-adjustedContentInset.top, $0 - top) }
    }
  }

  private func top(of line: ChatLine.ID) -> CGFloat? {
    path(line).flatMap { layoutAttributesForItem(at: $0)?.frame.minY }
  }

  private func rememberPlace() {
    guard !isNudgedWhileHeld else { return }
    isHeld = false
    guard contentOffset.y < endOffset - Self.endTolerance else {
      anchor = .end
      return
    }
    let visibleTop = contentOffset.y + adjustedContentInset.top
    let first = indexPathsForVisibleItems.sorted().first { path in
      layoutAttributesForItem(at: path).map { $0.frame.maxY > visibleTop } ?? false
    }
    guard let first, let line = lineID(first), let top = top(of: line) else { return }
    anchor = .line(line, top: top - contentOffset.y)
  }

  /// UIKit scrolls a line that VoiceOver opens away from the edge, by up to 22 points at the end of the list.
  private var isNudgedWhileHeld: Bool {
    guard isHeld, !isFollowingFinger, let wantedOffset else { return false }
    return abs(wantedOffset - contentOffset.y) < Self.nudge
  }

  private func tell() {
    guard bounds.height > 0, numberOfSections > 0, numberOfItems(inSection: 0) > 0 else { return }
    let place = Place(
      isAtEnd: contentOffset.y >= endOffset - Self.endTolerance, isNearStart: contentOffset.y < bounds.height / 2,
      lineCount: numberOfItems(inSection: 0))
    guard place != told else { return }
    told = place
    Task { onPlaceChange(place) }
  }

  private static var layout: UICollectionViewLayout {
    let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80))
    let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
    return UICollectionViewCompositionalLayout(section: NSCollectionLayoutSection(group: group))
  }
}
