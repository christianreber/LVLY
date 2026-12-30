import Photos
import SwiftUI
import UIKit

struct ZoomLayout {
    let imageSize: CGSize
    let initial: CGFloat
    static let maximum: CGFloat = 6

    init(image: CGSize, viewport: CGSize, fit: Bool) {
        let w = viewport.width / max(image.width, 1)
        let h = viewport.height / max(image.height, 1)
        let factor = max(0.00001, min(w, h))
        imageSize = CGSize(width: image.width * factor, height: image.height * factor)
        initial = fit ? 1 : min(Self.maximum, max(w, h) / factor)
    }

    static func page(translation: CGPoint, scale: CGFloat) -> Int {
        guard scale <= 1.001, abs(translation.x) > 30,
            abs(translation.x) > abs(translation.y) * 1.2
        else { return 0 }
        return translation.x > 0 ? -1 : 1
    }
}

// One image view is reused when the editor replaces a preview, even mid-gesture.
// Only changing the asset, the viewport or the explicit fit mode resets the zoom.
struct ZoomSurface: UIViewRepresentable {
    let image: UIImage
    let fit: Bool
    var identifier = "photoZoom"
    var tap: () -> Void
    var page: ((Int) -> Void)?
    var compare: ((Bool) -> Void)?
    var needsDetail: (() -> Void)?
    var mediaSize: CGSize?
    var zoomChanged: ((Bool) -> Void)?

    func makeUIView(context: Context) -> Canvas { Canvas(self) }

    func updateUIView(_ view: Canvas, context: Context) {
        let prior = view.source.image.size
        let aspectChanged = abs(prior.width / max(1, prior.height) - image.size.width / max(1, image.size.height)) > 0.01
        if view.source.fit != fit || (mediaSize == nil && aspectChanged) {
            view.viewport = .zero
            view.setNeedsLayout()
        }
        if view.source.identifier != identifier {
            view.accessibilityIdentifier = identifier
            view.isAccessibilityElement = identifier != "neighbour"
            if !view.isAccessibilityElement { view.setZoomScale(1, animated: false) }
        }
        view.source = self
        if image !== view.photo.image { view.photo.image = image }
    }

    final class Canvas: UIScrollView, UIScrollViewDelegate {
        var source: ZoomSurface
        let photo = UIImageView()
        var viewport: CGSize = .zero
        private var changing = false
        private var requestedDetail = false
        private let paging = UIPanGestureRecognizer()
        private let hold = UILongPressGestureRecognizer()

        init(_ source: ZoomSurface) {
            self.source = source
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = ZoomLayout.maximum
            contentInsetAdjustmentBehavior = .never
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            clipsToBounds = true
            photo.image = source.image
            addSubview(photo)
            isAccessibilityElement = source.identifier != "neighbour"
            accessibilityIdentifier = source.identifier
            accessibilityTraits = [.image, .adjustable]
            accessibilityLabel = source.compare == nil ? L10n.photo : L10n.preview
            accessibilityHint =
                source.compare == nil ? L10n.zoomHint : L10n.originalHint
            let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            twice.numberOfTapsRequired = 2
            let once = UITapGestureRecognizer(target: self, action: #selector(singleTap))
            once.require(toFail: twice)
            addGestureRecognizer(once)
            addGestureRecognizer(twice)
            if source.page != nil {
                paging.maximumNumberOfTouches = 1
                paging.addTarget(self, action: #selector(movePage))
                addGestureRecognizer(paging)
                panGestureRecognizer.require(toFail: paging)
            }
            if source.mediaSize != nil {
                // In the full-screen viewer the outer pager owns one-finger
                // drags at 1x. The pinch recognizer stays live at every scale.
                panGestureRecognizer.isEnabled = false
                photo.contentMode = .scaleAspectFit
            }
            if source.compare != nil {
                hold.minimumPressDuration = 0.19
                hold.allowableMovement = 9
                hold.addTarget(self, action: #selector(compareOriginal))
                addGestureRecognizer(hold)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, !changing, viewport != bounds.size else { return }
            changing = true
            viewport = bounds.size
            let layout = ZoomLayout(image: source.mediaSize ?? source.image.size, viewport: viewport, fit: source.fit)
            setZoomScale(1, animated: false)
            photo.frame = CGRect(origin: .zero, size: layout.imageSize)
            contentSize = layout.imageSize
            setZoomScale(layout.initial, animated: false)
            centerImage()
            contentOffset = CGPoint(
                x: (contentSize.width - viewport.width) / 2,
                y: (contentSize.height - viewport.height) / 2)
            changing = false
            updatePan()
        }

        // The pager spans the screen. Its accessible target stays between the
        // floating toolbars, where a two-finger gesture can begin unobstructed.
        override var accessibilityFrame: CGRect {
            get {
                let frame = super.accessibilityFrame
                guard source.mediaSize != nil else { return frame }
                return frame.insetBy(dx: 0, dy: min(145, frame.height * 0.19))
            }
            set { super.accessibilityFrame = newValue }
        }

        private func centerImage() {
            let x = max(0, (bounds.width - contentSize.width) / 2)
            let y = max(0, (bounds.height - contentSize.height) / 2)
            let insets = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            if contentInset != insets { contentInset = insets }
            accessibilityValue = Double(zoomScale).formatted(.percent.precision(.fractionLength(0)))
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
        func resetDetailRequest() { requestedDetail = false }

        private func updatePan() {
            guard source.mediaSize != nil else { return }
            let enlarged = zoomScale > 1.001
            if panGestureRecognizer.isEnabled != enlarged {
                panGestureRecognizer.isEnabled = enlarged
                source.zoomChanged?(enlarged)
            }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard !changing else { return }
            centerImage()
            updatePan()
            if !requestedDetail, zoomScale > 1.25, let request = source.needsDetail {
                requestedDetail = true
                DispatchQueue.main.async { request() }
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGestureRecognizer, source.mediaSize != nil, zoomScale <= 1.001 { return false }
            if gestureRecognizer === paging {
                return zoomScale <= 1.001 && !isZooming && !isZoomBouncing
            }
            if gestureRecognizer === hold {
                return !isZooming && !isDragging && !isDecelerating
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        @objc private func singleTap() { source.tap() }
        @objc private func doubleTap(_ sender: UITapGestureRecognizer) {
            if zoomScale > 1.01 {
                setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
            } else {
                let point = sender.location(in: photo)
                let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
                zoom(
                    to: CGRect(
                        x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height),
                    animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }

        @objc private func compareOriginal() {
            source.compare?(hold.state == .began || hold.state == .changed)
        }

        @objc private func movePage() {
            guard paging.state == .ended else { return }
            let step = ZoomLayout.page(translation: paging.translation(in: self), scale: zoomScale)
            if step != 0 { source.page?(step) }
        }

        override func accessibilityIncrement() {
            setZoomScale(min(maximumZoomScale, zoomScale * 1.5), animated: false)
        }
        override func accessibilityDecrement() {
            setZoomScale(max(1, zoomScale / 1.5), animated: false)
        }
        override func accessibilityActivate() -> Bool {
            source.tap()
            return true
        }
    }
}

struct ZoomPhoto: View {
    let asset: PHAsset
    var fit = true
    var identifier = "photoZoom"
    var tap: () -> Void
    var page: ((Int) -> Void)?
    @State private var image: UIImage?
    @State private var missing = false
    @State private var detail = false

    var body: some View {
        ZStack {
            PhotoStyle.canvas
            if let image {
                ZoomSurface(
                    image: image, fit: fit, identifier: identifier, tap: tap, page: page,
                    needsDetail: { detail = true })
            } else {
                Group {
                    if missing {
                        Image(systemName: "icloud.slash").accessibilityLabel(L10n.unavailable)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: tap)
                .gesture(
                    DragGesture(minimumDistance: 25).onEnded { value in
                        let step = ZoomLayout.page(
                            translation: CGPoint(x: value.translation.width, y: value.translation.height),
                            scale: 1)
                        if step != 0 { page?(step) }
                    })
            }
        }.task(id: detail) {
            if detail && max(asset.pixelWidth, asset.pixelHeight) <= 1600 { return }
            let result = await Images.load(asset, size: detail ? 3400 : 1600)
            guard !Task.isCancelled else { return }
            if let result { image = result }
            missing = image == nil
        }
    }
}
