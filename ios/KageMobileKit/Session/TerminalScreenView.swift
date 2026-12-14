import SwiftUI
import UIKit

/// Shows the session a paired Mac's open tab runs: as wide as the view until it is pinched, its history above it.
struct MacScreenView: View {
  private let screen: TerminalScreen

  init(mac: PairedMac.ID) { screen = TerminalScreens.shared.screen(for: mac) }

  var body: some View { TerminalScreenView(screen: screen) }
}

struct TerminalScreenView: UIViewRepresentable {
  var screen: TerminalScreen

  func makeUIView(context: Context) -> TerminalScrollView { TerminalScrollView(screen: screen) }

  func updateUIView(_ view: TerminalScrollView, context: Context) {
    view.screen = screen
    view.taps = context.environment.terminalTaps
  }
}

/// What a tap on the terminal does.
@MainActor
final class TerminalTaps {
  var tapped: () -> Void = {}

  nonisolated deinit {}
}

extension EnvironmentValues {
  @Entry var terminalTaps: TerminalTaps?
}

final class TerminalScrollView: UIScrollView, UIScrollViewDelegate {
  let canvas = TerminalCanvas()
  let tap = UITapGestureRecognizer()
  var taps: TerminalTaps?

  var screen: TerminalScreen {
    didSet {
      guard screen !== oldValue else { return }
      followsNewest = true
      watchChanges()
    }
  }

  private var picture = TerminalPicture.empty
  private(set) var layout = TerminalLayout(fontSize: 0, cell: .zero)
  private var zoom = TerminalZoom()
  private var zoomedAt: CGPoint?
  private var followsNewest = true
  private var isPlacing = false
  private var shownSize = CGSize.zero
  private var changes: Task<Void, Never>?
  private var frames: CADisplayLink?

  init(screen: TerminalScreen) {
    self.screen = screen
    super.init(frame: .zero)
    backgroundColor = .systemBackground
    alwaysBounceVertical = true
    isDirectionalLockEnabled = true
    delegate = self
    addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(fitWidth))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
    tap.addTarget(self, action: #selector(tapEnded))
    tap.require(toFail: doubleTap)
    addGestureRecognizer(tap)
    addSubview(canvas)
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
      (view: TerminalScrollView, _) in
      view.setNeedsLayout()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  nonisolated deinit {}

  override func didMoveToWindow() {
    super.didMoveToWindow()
    frames?.invalidate()
    frames = nil
    if window != nil {
      let frames = CADisplayLink(target: self, selector: #selector(showNewest))
      frames.add(to: .main, forMode: .common)
      self.frames = frames
    }
    watchChanges()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    canvas.frame = CGRect(origin: contentOffset, size: bounds.size)
    frames?.isPaused = false
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !isPlacing, bounds.size == shownSize else { return }
    followsNewest = contentOffset.y >= newestOffset - 1
  }

  func zoom(by scale: CGFloat, at point: CGPoint) {
    zoom = zoom.pinched(by: scale, from: layout, fitting: layout(TerminalZoom()))
    zoomedAt = point
    frames?.isPaused = false
  }

  @objc func fitWidth() {
    zoom = TerminalZoom()
    zoomedAt = CGPoint(x: bounds.midX - contentOffset.x, y: bounds.midY - contentOffset.y)
    frames?.isPaused = false
  }

  @objc private func tapEnded() { taps?.tapped() }

  @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
    guard pinch.state == .changed else { return }
    let point = pinch.location(in: self)
    zoom(by: pinch.scale, at: CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y))
    pinch.scale = 1
    showNewest()
  }

  @objc func showNewest() {
    frames?.isPaused = true
    let distanceToNewest = newestOffset - contentOffset.y
    let asked = visibleRows
    let next = screen.picture(asked)
    let isNewTerminal = next.terminal != picture.terminal
    picture = next
    isPlacing = true
    shownSize = bounds.size
    let before = layout.cell
    var offset = contentOffset
    fitLayout()
    if let zoomedAt, before != layout.cell {
      offset = TerminalZoom.offset(offset, keeping: zoomedAt, from: before, to: layout.cell)
    } else if isNewTerminal {
      offset.y = newestOffset - distanceToNewest
    }
    zoomedAt = nil
    if followsNewest { offset.y = newestOffset }
    place(at: offset)
    isPlacing = false
    if visibleRows != asked { picture = screen.picture(visibleRows) }
    canvas.frame = CGRect(origin: contentOffset, size: bounds.size)
    canvas.show(picture, layout: layout, offset: contentOffset)
  }

  private func place(at offset: CGPoint) {
    let scale = max(1, traitCollection.displayScale)
    let right = max(0, contentSize.width - bounds.width)
    let place = CGPoint(
      x: (min(max(0, offset.x), right) * scale).rounded() / scale, y: max(-adjustedContentInset.top, offset.y))
    if place != contentOffset { contentOffset = place }
  }

  private var newestOffset: CGFloat {
    max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
  }

  private var visibleRows: TerminalWindow {
    guard layout.cell.height > 0 else { return .sessionRows }
    let height = Int((bounds.height / layout.cell.height).rounded(.up)) + 1
    return TerminalWindow(height: height, top: followsNewest ? nil : max(0, Int(contentOffset.y / layout.cell.height)))
  }

  private func fitLayout() {
    layout = layout(zoom)
    let width = CGFloat(picture.columns) * layout.cell.width
    let size = CGSize(
      width: width > bounds.width + 0.5 ? width : bounds.width, height: CGFloat(picture.totalRows) * layout.cell.height)
    if size != contentSize { contentSize = size }
  }

  private func layout(_ zoom: TerminalZoom) -> TerminalLayout {
    zoom.layout(
      columns: picture.columns, width: bounds.width, displayScale: traitCollection.displayScale,
      largestFontSize: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).pointSize)
  }

  private func watchChanges() {
    changes?.cancel()
    changes = nil
    guard window != nil else { return }
    changes = Task { [weak self, changes = screen.changes()] in
      for await _ in changes { self?.frames?.isPaused = false }
    }
  }
}

final class TerminalCanvas: UIView {
  private let drawing = TerminalDrawing()
  private var shown = TerminalDrawing.Frame()

  init() {
    super.init(frame: .zero)
    isOpaque = true
    backgroundColor = .systemBackground
    isAccessibilityElement = true
    accessibilityTraits = [.staticText, .updatesFrequently]
    let surface = UIHostingConfiguration { TerminalDrawingView(drawing: drawing) }.margins(.all, 0).makeContentView()
    surface.isUserInteractionEnabled = false
    surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(surface)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  nonisolated deinit {}

  override var accessibilityLabel: String? {
    get {
      let height = shown.layout.cell.height
      guard height > 0 else { return "Empty terminal" }
      let rows = Int((shown.offset.y / height).rounded())..<Int(((shown.offset.y + bounds.height) / height).rounded())
      let text = shown.picture.text(ofRows: rows).trimmingCharacters(in: .newlines)
      return text.isEmpty ? "Empty terminal" : text
    }
    set { super.accessibilityLabel = newValue }
  }

  func show(_ picture: TerminalPicture, layout: TerminalLayout, offset: CGPoint) {
    let next = TerminalDrawing.Frame(picture: picture, layout: layout, offset: offset, traits: traitCollection)
    let isSamePlace = layout == shown.layout && offset == shown.offset && next.traits == shown.traits
    let isSame = isSamePlace && picture.linesChanged(since: shown.picture).isEmpty
    shown = next
    if !isSame { drawing.frame = next }
  }
}

@MainActor
@Observable
final class TerminalDrawing {
  struct Frame {
    var picture = TerminalPicture.empty
    var layout = TerminalLayout(fontSize: 0, cell: .zero)
    var offset = CGPoint.zero
    var traits = UITraitCollection()
  }

  var frame = Frame()
  @ObservationIgnored private var painter: TerminalPainter?

  nonisolated deinit {}

  func draw(_ frame: Frame, size: CGSize, in context: CGContext) {
    guard frame.layout.cell.height > 0 else { return }
    painter(for: frame)
      .draw(frame.picture, offset: frame.offset, area: CGRect(origin: .zero, size: size), in: context)
  }

  private func painter(for frame: Frame) -> TerminalPainter {
    if let painter, painter.layout == frame.layout, painter.traits == frame.traits { return painter }
    let painter = TerminalPainter(layout: frame.layout, traits: frame.traits)
    self.painter = painter
    return painter
  }
}

struct TerminalDrawingView: View {
  var drawing: TerminalDrawing

  var body: some View {
    let frame = drawing.frame
    Canvas(opaque: true) { context, size in
      context.withCGContext { target in
        MainActor.assumeIsolated { drawing.draw(frame, size: size, in: target) }
      }
    }
    .ignoresSafeArea()
  }
}
