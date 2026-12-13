import SwiftUI
import UIKit

struct ZoomableImage: UIViewRepresentable {
  let image: FileImage
  let label: String

  func makeUIView(context: Context) -> ImageScrollView { ImageScrollView() }

  func updateUIView(_ view: ImageScrollView, context: Context) { view.show(image, label: label) }
}

/// Shows an image fitted to the view, and zooms it with a pinch or a double tap.
final class ImageScrollView: UIScrollView, UIScrollViewDelegate {
  private static let closestZoom: CGFloat = 8
  private static let doubleTapZoom: CGFloat = 3

  private let imageView = UIImageView()
  private var shown: FileImage?
  private var fittedIn = CGSize.zero

  init() {
    super.init(frame: .zero)
    delegate = self
    showsVerticalScrollIndicator = false
    showsHorizontalScrollIndicator = false
    imageView.isAccessibilityElement = true
    imageView.accessibilityTraits = .image
    imageView.accessibilityIgnoresInvertColors = true
    addSubview(imageView)
    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
    doubleTap.numberOfTapsRequired = 2
    addGestureRecognizer(doubleTap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  nonisolated deinit {}

  func show(_ image: FileImage, label: String) {
    imageView.accessibilityLabel = label
    guard image != shown else { return }
    shown = image
    imageView.image = UIImage(cgImage: image.picture)
    fittedIn = .zero
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let space = bounds.inset(by: adjustedContentInset).size
    if space != fittedIn, space.width > 0, space.height > 0 { fit(in: space) }
    center(in: space)
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

  private func fit(in space: CGSize) {
    guard let image = imageView.image else { return }
    fittedIn = space
    let scale = min(space.width / image.size.width, space.height / image.size.height)
    zoomScale = 1
    imageView.frame = CGRect(
      origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    contentSize = imageView.frame.size
    maximumZoomScale = max(Self.closestZoom, 2 / scale)
  }

  private func center(in space: CGSize) {
    imageView.frame.origin = CGPoint(
      x: max(0, (space.width - imageView.frame.width) / 2), y: max(0, (space.height - imageView.frame.height) / 2))
  }

  @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
    guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
    let point = tap.location(in: imageView)
    let size = CGSize(width: bounds.width / Self.doubleTapZoom, height: bounds.height / Self.doubleTapZoom)
    zoom(
      to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
      animated: true)
  }
}
