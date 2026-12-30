import Photos
import SwiftUI
import UIKit

struct GridAlignment {
    static func columns(level: Int, wide: Bool) -> Int {
        let options = wide ? [4, 6, 9, 12] : [2, 3, 5, 7]
        return options[min(options.count - 1, max(0, level))]
    }

    static func nextLevel(_ level: Int, scale: CGFloat) -> Int {
        guard scale < 0.79 || scale > 1.26 else { return level }
        return max(0, min(3, level + (scale < 1 ? 1 : -1)))
    }

    static func leadingSlots(count: Int, columns: Int) -> Int {
        guard columns > 0, count >= columns else { return 0 }
        return (columns - count % columns) % columns
    }
}

// The full timeline is independent of the analysis. Reusing the visible cells
// bounds thumbnail memory and avoids changing the user's position as groups form.
struct Timeline: UIViewRepresentable {
    let assets: [PHAsset]
    let version: UUID
    let columns: Int
    @Binding var density: Int
    var padding: Int { GridAlignment.leadingSlots(count: assets.count, columns: columns) }
    func index(_ path: IndexPath) -> Int? {
        let i = path.item - padding
        return assets.indices.contains(i) ? i : nil
    }
    let topInset: CGFloat
    let bottomInset: CGFloat
    let active: Bool
    let jump: Int
    var showJump: (Bool) -> Void
    var onScroll: (Bool) -> Void
    var action: (MediaCommand, PHAsset) -> Void
    var open: (PHAsset) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Collection {
        let grid = Collection()
        grid.columns = columns
        grid.accessibilityValue = L10n.columns(columns)
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        grid.prefetchDataSource = context.coordinator
        grid.panGestureRecognizer.maximumNumberOfTouches = 1
        grid.addGestureRecognizer(
            UIPinchGestureRecognizer(
                target: context.coordinator, action: #selector(Coordinator.pinch(_:))))
        return grid
    }

    func updateUIView(_ grid: Collection, context: Context) {
        let previous = context.coordinator.source
        let changed = version != previous.version || columns != previous.columns
        let coordinator = context.coordinator
        let returning = !previous.active && active
        let requested = jump != previous.jump
        if requested {
            coordinator.followEnd()
            grid.setContentOffset(grid.contentOffset, animated: false)
        }
        if changed { coordinator.stopCaching() }
        coordinator.source = self
        let insets = UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
        let insetChanged = grid.contentInset != insets
        if insetChanged {
            grid.contentInset = insets
            grid.verticalScrollIndicatorInsets = insets
        }
        if changed {
            grid.columns = columns
            grid.accessibilityValue = L10n.columns(columns)
            grid.reloadData()
        }
        guard active && (changed || returning || requested || insetChanged) else { return }
        // During app switching UIKit can propose temporary bounds. The last user scroll
        // is the authority for whether to follow the newest row or restore an older one.
        if coordinator.anchor == nil {
            grid.pinBottom = true
            grid.setNeedsLayout()
        } else if changed || returning, let anchor = coordinator.anchor {
            grid.pinBottom = false
            grid.layoutIfNeeded()
            let fallback = min(assets.count - 1, anchor.index)
            let i = assets.firstIndex(where: { $0.localIdentifier == anchor.id }) ?? fallback
            if i >= 0,
                let attributes = grid.layoutAttributesForItem(at: IndexPath(item: i + padding, section: 0))
            {
                let top = attributes.frame.minY + attributes.frame.height * anchor.fraction - anchor.offset
                grid.setContentOffset(
                    CGPoint(x: 0, y: max(-topInset, min(grid.endOffset, top))), animated: false)
                coordinator.remember(grid)
            }
        }
    }

    static func dismantleUIView(_ uiView: Collection, coordinator: Coordinator) {
        coordinator.stopCaching()
    }

    final class Collection: UICollectionView {
        let flow = UICollectionViewFlowLayout()
        var pinBottom = true
        private var lastBounds: CGSize = .zero
        var columns = 3 {
            didSet {
                if oldValue != columns {
                    lastBounds = .zero
                    setNeedsLayout()
                }
            }
        }
        var endOffset: CGFloat {
            max(-contentInset.top, contentSize.height + contentInset.bottom - bounds.height)
        }
        var atBottom: Bool {
            contentOffset.y + bounds.height >= contentSize.height + contentInset.bottom - 3
        }

        init() {
            flow.minimumLineSpacing = 2
            flow.minimumInteritemSpacing = 2
            super.init(frame: .zero, collectionViewLayout: flow)
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .clear
            alwaysBounceVertical = true
            register(UICollectionViewCell.self, forCellWithReuseIdentifier: "spacer")
            register(Thumbnail.self, forCellWithReuseIdentifier: "thumbnail")
            accessibilityIdentifier = "timeline"
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            guard bounds.width > 0, bounds.height > 0 else {
                super.layoutSubviews()
                return
            }
            if lastBounds != bounds.size {
                if let coordinator = delegate as? Coordinator {
                    pinBottom = coordinator.anchor == nil
                }
                let columns = CGFloat(self.columns)
                let side = max(1, (bounds.width - 2 * (columns - 1)) / columns)
                flow.itemSize = CGSize(width: side, height: side)
                lastBounds = bounds.size
            }
            super.layoutSubviews()
            if pinBottom && contentSize.height > 0 {
                pinBottom = false
                contentOffset.y = endOffset
                super.layoutSubviews()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate,
        UICollectionViewDataSourcePrefetching
    {
        var source: Timeline
        let manager = PHCachingImageManager()
        let options: PHImageRequestOptions = {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            return options
        }()
        var size: CGSize {
            let side: CGFloat = [2, 4].contains(source.columns) ? 680 : (source.columns >= 7 ? 220 : 420)
            return CGSize(width: side, height: side)
        }

        private var pinchAnchor: Anchor?

        // Reflow only when a threshold is crossed, keeping the touched row in view.
        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let grid = gesture.view as? Collection, source.active else { return }
            if gesture.state == .began {
                grid.setContentOffset(grid.contentOffset, animated: false)
                notifyScroll(true)
                pinchAnchor = nil
            }
            if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
                notifyScroll(false)
                pinchAnchor = nil
                return
            }
            let level = GridAlignment.nextLevel(source.density, scale: gesture.scale)
            guard level != source.density else { return }
            if pinchAnchor == nil {
                let location = gesture.location(in: grid)
                let path = grid.indexPathForItem(at: location) ?? grid.visibleCells.min {
                    hypot($0.center.x - location.x, $0.center.y - location.y)
                        < hypot($1.center.x - location.x, $1.center.y - location.y)
                }.flatMap { grid.indexPath(for: $0) }
                if let path, let i = source.index(path),
                    let frame = grid.layoutAttributesForItem(at: path)?.frame
                {
                    let fraction = max(0, min(1, (location.y - frame.minY) / frame.height))
                    pinchAnchor = Anchor(
                        id: source.assets[i].localIdentifier, index: i,
                        offset: location.y - grid.contentOffset.y, fraction: fraction)
                }
            }
            if let pinchAnchor { anchor = pinchAnchor }
            gesture.scale = 1
            source.density = level
        }
        private var prefetched: [IndexPath: PHAsset] = [:]
        init(_ source: Timeline) {
            self.source = source
            super.init()
            manager.allowsCachingHighQualityImages = false
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            source.assets.count + source.padding
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath)
            -> UICollectionViewCell
        {
            guard let index = source.index(path) else {
                let spacer = collectionView.dequeueReusableCell(withReuseIdentifier: "spacer", for: path)
                spacer.isAccessibilityElement = false
                spacer.isUserInteractionEnabled = false
                return spacer
            }
            let cell =
                collectionView.dequeueReusableCell(withReuseIdentifier: "thumbnail", for: path) as! Thumbnail
            let asset = source.assets[index]
            cell.show(asset, index: index, manager: manager, size: size, options: options)
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
            collectionView.deselectItem(at: path, animated: false)
            guard let i = source.index(path) else { return }
            source.open(source.assets[i])
        }

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt paths: [IndexPath]) {
            let items = paths.compactMap { path -> PHAsset? in
                guard let index = source.index(path), prefetched[path] == nil else { return nil }
                let asset = source.assets[index]
                prefetched[path] = asset
                return asset
            }
            manager.startCachingImages(for: items, targetSize: size, contentMode: .aspectFill, options: options)
        }

        func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt paths: [IndexPath])
        {
            let items = paths.compactMap { prefetched.removeValue(forKey: $0) }
            guard !items.isEmpty else { return }
            manager.stopCachingImages(for: items, targetSize: size, contentMode: .aspectFill, options: options)
        }

        func collectionView(
            _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
            forItemAt path: IndexPath
        ) {
            self.collectionView(collectionView, cancelPrefetchingForItemsAt: [path])
        }

        func stopCaching() {
            prefetched.removeAll()
            manager.stopCachingImagesForAllAssets()
        }

        func collectionView(
            _ collectionView: UICollectionView,
            contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard indexPaths.count == 1, let path = indexPaths.first, let i = source.index(path) else {
                return nil
            }
            let asset = source.assets[i]
            return UIContextMenuConfiguration(identifier: asset.localIdentifier as NSString) {
                let preview = UIHostingController(rootView: MediaPreview(asset: asset))
                preview.preferredContentSize = MediaPreview.size(for: asset)
                preview.view.backgroundColor = .black
                return preview
            } actionProvider: { [weak self] _ in
                let actions = MediaCommand.options(for: asset).map { command in
                    UIAction(
                        title: command.title(for: asset),
                        image: UIImage(systemName: command.symbol(for: asset)),
                        attributes: command.attributes(for: asset)
                    ) { [weak self] _ in
                        guard let source = self?.source,
                            let current = source.assets.first(where: {
                                $0.localIdentifier == asset.localIdentifier
                            })
                        else { return }
                        source.action(command, current)
                    }
                }
                return UIMenu(children: actions)
            }
        }

        func collectionView(
            _ collectionView: UICollectionView,
            willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionCommitAnimating
        ) {
            guard let id = configuration.identifier as? String else { return }
            animator.addCompletion { [weak self] in
                guard let source = self?.source,
                    let asset = source.assets.first(where: { $0.localIdentifier == id })
                else { return }
                source.open(asset)
            }
        }

        struct Anchor {
            let id: String
            let index: Int
            let offset: CGFloat
            var fraction: CGFloat = 0
        }
        var anchor: Anchor?
        private var away = false
        private func updateJump(_ visible: Bool) {
            guard away != visible else { return }
            away = visible
            DispatchQueue.main.async { [weak self] in
                guard let self, self.away == visible else { return }
                self.source.showJump(visible)
            }
        }
        func followEnd() {
            anchor = nil
            updateJump(false)
        }
        func remember(_ scroll: UIScrollView) {
            guard source.active, let grid = scroll as? Collection, grid.bounds.height > 0 else { return }
            if grid.atBottom {
                followEnd()
                return
            }
            guard let path = grid.indexPathsForVisibleItems.filter({ source.index($0) != nil }).min(),
                let i = source.index(path), let frame = grid.layoutAttributesForItem(at: path)?.frame
            else { return }
            anchor = Anchor(
                id: source.assets[i].localIdentifier, index: i, offset: frame.minY - grid.contentOffset.y)
            updateJump(grid.endOffset - grid.contentOffset.y > 44)
        }

        // UIKit can finish deceleration during a SwiftUI layout pass.
        private func notifyScroll(_ moving: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.source.active else { return }
                self.source.onScroll(moving)
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { notifyScroll(true) }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollView.isDragging || scrollView.isDecelerating { remember(scrollView) }
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            remember(scrollView)
            if !decelerate { notifyScroll(false) }
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            remember(scrollView)
            notifyScroll(false)
        }
        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            remember(scrollView)
            notifyScroll(false)
        }
    }
}

private final class Thumbnail: UICollectionViewCell {
    private let image = UIImageView()
    private let badge = UILabel()
    private let favorite = UIImageView(image: UIImage(systemName: "heart.fill"))
    private let offline = UIImageView(image: UIImage(systemName: "icloud.slash"))
    private weak var manager: PHImageManager?
    private var request: PHImageRequestID?
    private var identifier: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.1, alpha: 1)
        isAccessibilityElement = true
        accessibilityTraits = .button
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        badge.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        badge.textColor = .white
        badge.textAlignment = .right
        favorite.contentMode = .scaleAspectFit
        offline.contentMode = .scaleAspectFit
        for item in [image, offline, favorite, badge] {
            contentView.addSubview(item)
            if item !== image {
                item.tintColor = .white
                item.layer.shadowOpacity = 0.85
                item.layer.shadowOffset = .init(width: 0, height: 1)
                item.layer.shadowRadius = 2
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        image.frame = contentView.bounds
        offline.frame = CGRect(x: bounds.midX - 13, y: bounds.midY - 13, width: 26, height: 26)
        favorite.frame = CGRect(x: 6, y: bounds.height - 23, width: 16, height: 16)
        badge.frame = CGRect(x: 20, y: bounds.height - 24, width: max(0, bounds.width - 26), height: 20)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        identifier = nil
        if let request { manager?.cancelImageRequest(request) }
        request = nil
        image.image = nil
    }

    func show(
        _ asset: PHAsset, index: Int, manager: PHImageManager, size: CGSize, options: PHImageRequestOptions
    ) {
        let id = asset.localIdentifier
        identifier = id
        self.manager = manager
        offline.isHidden = true
        favorite.isHidden = !asset.isFavorite
        let video = asset.mediaType == .video
        badge.text = video ? asset.durationLabel : nil
        accessibilityIdentifier = "media-\(index)"
        accessibilityLabel = (video ? L10n.video : L10n.photo) + " " + (asset.creationDate?.formatted() ?? "")
        accessibilityValue = badge.text
        request = manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options)
        {
            [weak self] value, info in
            guard (info?[PHImageCancelledKey] as? Bool) != true else { return }
            DispatchQueue.main.async {
                guard let self, self.identifier == id else { return }
                if let value { self.image.image = value }
                self.offline.isHidden = self.image.image != nil
            }
        }
    }
}

extension PHAsset {
    var durationLabel: String {
        let seconds = Int(duration.rounded())
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
