import AVFoundation
import Photos
import SwiftUI

// Keep paging motion in UIScrollView. Only a settled page changes SwiftUI
// state, so dragging never rebuilds the toolbar, strip or PhotoKit menus.
struct ViewerPager: UIViewRepresentable {
    let assets: [PHAsset]
    @Binding var index: Int
    var player: AVPlayer?
    let tap: () -> Void
    let vertical: (Bool) -> Void

    func makeUIView(context: Context) -> Pages { Pages(self) }
    func updateUIView(_ view: Pages, context: Context) { view.apply(self) }
    static func dismantleUIView(_ view: Pages, coordinator: ()) { view.stop() }

    final class Pages: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        private var source: ViewerPager
        private let scroll = UIScrollView()
        private let upDown = UIPanGestureRecognizer()
        private var current: Int
        private var pages: [Int: Page] = [:]
        private var lastSize: CGSize = .zero
        private let movie = MovieSurface()
        private var stride: CGFloat { bounds.width + 12 }

        init(_ value: ViewerPager) {
            source = value
            current = value.index
            super.init(frame: .zero)
            clipsToBounds = true
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.isPagingEnabled = true
            scroll.isDirectionalLockEnabled = true
            scroll.showsHorizontalScrollIndicator = false
            scroll.scrollsToTop = false
            scroll.panGestureRecognizer.maximumNumberOfTouches = 1
            scroll.delegate = self
            addSubview(scroll)
            upDown.maximumNumberOfTouches = 1
            upDown.addTarget(self, action: #selector(dragVertical(_:)))
            upDown.delegate = self
            scroll.addGestureRecognizer(upDown)
            scroll.panGestureRecognizer.require(toFail: upDown)
        }
        required init?(coder: NSCoder) { fatalError() }

        func stop() {
            movie.layerPlayer.player = nil
            for page in pages.values { page.cancel() }
            pages.removeAll()
        }

        func apply(_ value: ViewerPager) {
            let jump = current != value.index
            source = value
            if jump {
                current = value.index
                scroll.isScrollEnabled = true
                lastSize = .zero
                setNeedsLayout()
            }
            attachPlayer()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, bounds.size != lastSize else { return }
            lastSize = bounds.size
            scroll.frame = CGRect(x: 0, y: 0, width: stride, height: bounds.height)
            scroll.contentSize = CGSize(width: stride * CGFloat(source.assets.count), height: bounds.height)
            scroll.contentOffset = CGPoint(x: stride * CGFloat(current), y: 0)
            preparePages()
        }

        private func preparePages() {
            let range = max(0, current - 1)..<min(current + 2, source.assets.count)
            for i in pages.keys where !range.contains(i) {
                pages.removeValue(forKey: i)?.cancel()
            }
            for i in range {
                let active = i == current
                let page: Page
                if let existing = pages[i] {
                    page = existing
                } else {
                    page = Page(asset: source.assets[i], tap: { [weak self] in
                        guard let self, current == i else { return }
                        source.tap()
                    }, zoom: { [weak self] enlarged in
                        guard let self, current == i else { return }
                        scroll.isScrollEnabled = !enlarged
                    })
                    pages[i] = page
                    scroll.addSubview(page.canvas)
                }
                page.canvas.frame = bounds.offsetBy(dx: stride * CGFloat(i), dy: 0)
                page.activate(active)
            }
            attachPlayer()
        }

        private func attachPlayer() {
            guard let player = source.player, let canvas = pages[current]?.canvas,
                source.assets[current].mediaType == .video else {
                movie.layerPlayer.player = nil
                movie.removeFromSuperview()
                return
            }
            if movie.superview !== canvas.photo {
                movie.frame = canvas.photo.bounds
                movie.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                canvas.photo.addSubview(movie)
            }
            if movie.layerPlayer.player !== player { movie.layerPlayer.player = player }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            // A new flick can interrupt the previous page's deceleration.
            // Prepare the next neighbour before it enters the viewport.
            if abs(scrollView.contentOffset.x / stride - CGFloat(current)) > 0.5 { settle() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
            if !willDecelerate { settle() }
        }

        // If a second flick interrupts deceleration, keep the current viewport
        // populated even before SwiftUI receives the final page.
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView.isDragging || scrollView.isDecelerating else { return }
            let i = Int((scrollView.contentOffset.x / stride).rounded())
            guard source.assets.indices.contains(i), pages[i] == nil else { return }
            settle()
        }

        private func settle() {
            let i = Int((scroll.contentOffset.x / stride).rounded())
            guard source.assets.indices.contains(i), i != current else { return }
            source.player?.pause()
            source.player = nil
            movie.removeFromSuperview()
            movie.layerPlayer.player = nil
            current = i
            source.index = i
            // Do not attach the previous player's last frame to the next video.
            preparePages()
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === upDown else { return true }
            let delta = upDown.velocity(in: self)
            return abs(delta.y) > abs(delta.x) && scroll.isScrollEnabled && !scroll.isDecelerating
        }

        @objc private func dragVertical(_ gesture: UIPanGestureRecognizer) {
            let y = gesture.translation(in: self).y
            switch gesture.state {
            case .changed:
                let shrink = UIAccessibility.isReduceMotionEnabled ? 1 : max(0.75, 1 - max(0, y) / bounds.height)
                scroll.transform = CGAffineTransform(translationX: 0, y: y > 0 ? y : y * 0.32)
                    .scaledBy(x: shrink, y: shrink)
            case .ended, .cancelled, .failed:
                let end = y + gesture.velocity(in: self).y * 0.12
                if gesture.state == .ended && abs(y) > 30 && abs(end) > 70 {
                    source.vertical(y > 0)
                }
                UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) {
                    self.scroll.transform = .identity
                }
            default: break
            }
        }
    }

    private final class MovieSurface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var layerPlayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    // One stable zoom surface per page, including empty, loading and video
    // states. A late image or AVPlayer cannot replace an in-progress gesture.
    @MainActor private final class Page {
        let asset: PHAsset
        let canvas: ZoomSurface.Canvas
        private var request: PHImageRequestID?
        private var ticket = 0
        private var delivered = 0
        private var preview: UIImage?
        private var started = false
        private var active = false
        private let unavailable = UIImageView(image: UIImage(systemName: "icloud.slash"))

        init(asset: PHAsset, tap: @escaping () -> Void, zoom: @escaping (Bool) -> Void) {
            self.asset = asset
            let size = CGSize(width: max(1, asset.pixelWidth), height: max(1, asset.pixelHeight))
            canvas = ZoomSurface.Canvas(ZoomSurface(
                image: UIImage(), fit: true, tap: tap, mediaSize: size, zoomChanged: zoom))
            canvas.scrollsToTop = false
            canvas.photo.image = nil
            canvas.source.needsDetail = { [weak self] in
                guard let self, asset.mediaType == .image, max(asset.pixelWidth, asset.pixelHeight) > 1600 else { return }
                load(3400)
            }
            unavailable.isHidden = true
            unavailable.tintColor = .secondaryLabel
            unavailable.contentMode = .center
            unavailable.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            unavailable.frame = canvas.photo.bounds
            canvas.photo.addSubview(unavailable)
        }

        func activate(_ selected: Bool) {
            let video = asset.mediaType == .video
            canvas.isAccessibilityElement = selected
            canvas.accessibilityElementsHidden = !selected
            canvas.accessibilityIdentifier = selected ? (video ? "videoZoom" : "photoZoom") : "neighbour"
            canvas.accessibilityLabel = video ? L10n.video : L10n.photo
            if active && !selected {
                canvas.setZoomScale(1, animated: false)
                if delivered > 1600, let preview {
                    canvas.photo.image = preview
                    delivered = 1600
                }
                canvas.resetDetailRequest()
            }
            active = selected
            if !started {
                started = true
                load(1600)
            }
        }

        func cancel() {
            ticket += 1
            if let request { Images.manager.cancelImageRequest(request) }
            canvas.removeFromSuperview()
        }

        private func load(_ size: Int) {
            if let request { Images.manager.cancelImageRequest(request) }
            ticket += 1
            let generation = ticket
            let extent = min(size, max(1, asset.pixelWidth, asset.pixelHeight))
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = false
            options.resizeMode = .exact
            request = Images.manager.requestImage(
                for: asset, targetSize: CGSize(width: extent, height: extent),
                contentMode: .aspectFit, options: options
            ) { [weak self] image, info in
                guard info?[PHImageCancelledKey] as? Bool != true else { return }
                let final = info?[PHImageResultIsDegradedKey] as? Bool != true
                let quality = final ? size : 1
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket == generation else { return }
                    if final { self.request = nil }
                    guard let image else {
                        self.unavailable.isHidden = !final || self.canvas.photo.image != nil
                        return
                    }
                    guard quality > self.delivered else { return }
                    image.prepareForDisplay { [weak self] ready in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.ticket == generation, quality > self.delivered else { return }
                            if size > 1600, !self.active, self.preview != nil { return }
                            if size == 1600, final { self.preview = ready ?? image }
                            self.canvas.photo.image = ready ?? image
                            self.delivered = quality
                            self.unavailable.isHidden = true
                        }
                    }
                }
            }
        }
    }
}
