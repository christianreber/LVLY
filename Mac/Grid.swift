import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor private func store(limitMB: Int) -> NSCache<NSString, NSImage> {
    let cache = NSCache<NSString, NSImage>()
    cache.totalCostLimit = limitMB * 1024 * 1024
    return cache
}
private let memoryGB = Int(ProcessInfo.processInfo.physicalMemory >> 30)
@MainActor private let smallTiles = store(limitMB: min(160, max(48, memoryGB * 5)))
@MainActor private let largeTiles = store(limitMB: min(224, max(80, memoryGB * 8)))
@MainActor private func thumbnailStore(_ edge: Int) -> NSCache<NSString, NSImage> {
    edge <= 96 ? smallTiles : largeTiles
}
@MainActor private func storeThumbnail(_ image: NSImage, edge: Int, key: String) {
    let rep = image.representations.first
    let cost = (rep?.pixelsWide ?? edge) * (rep?.pixelsHigh ?? edge) * 4
    thumbnailStore(edge).setObject(image, forKey: key as NSString, cost: max(1, cost))
}

@MainActor
func cachedPreview(_ item: MacMedia) -> NSImage? {
    for size in [480, 144, 96] {
        if let image = thumbnailStore(size).object(forKey: "\(item.versionKey):\(size)" as NSString) { return image }
    }
    return nil
}

struct Thumbnail: View {
    let item: MacMedia
    var edge = 480
    @State private var image: NSImage?
    @State private var unavailable = false

    private var key: String {
        "\(item.versionKey):\(edge)"
    }

    var body: some View {
        Color(white: 0.095)
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFill() }
                else if unavailable { Image(systemName: "icloud.slash").foregroundStyle(.secondary) }
            }
            .clipped()
            .task(id: key) {
                unavailable = false
                image = thumbnailStore(edge).object(forKey: key as NSString)
                guard image == nil, !Task.isCancelled else { return }
                // Keep a low-resolution tile on screen when crossing the mosaic threshold.
                image = cachedPreview(item)
                if image != nil && edge == 144 { return }
                let loaded = await PreviewQueue.shared.load(item, edge: edge)
                guard !Task.isCancelled else { return }
                if let loaded { storeThumbnail(loaded, edge: edge, key: key) }
                if let loaded { image = loaded }
                unavailable = image == nil
            }
    }
}

private actor PreviewQueue {
    static let shared = PreviewQueue()
    private var active = 0
    private var waiting = [CheckedContinuation<Void, Never>]()
    func load(_ item: MacMedia, edge: Int) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if active == 6 { await withCheckedContinuation { waiting.append($0) } }
        else { active += 1 }
        defer {
            if let next = waiting.popLast() { next.resume() }
            else { active -= 1 }
        }
        guard !Task.isCancelled else { return nil }
        return await item.image(edge: edge)
    }
}

// Share one layer-backed cell across zoom levels. Only items with badges need
// an overlay. A change of resolution keeps the existing pixels until ready.
private final class Marks: NSView {
    var favorite = false, movie = false, check = false, selected = false, missing = false
    var caption: String?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width >= 80 else { return }
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = .black
        shadow.shadowOffset = .zero
        shadow.set()
        func symbol(_ name: String, _ rect: NSRect) {
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.white]))?.draw(in: rect)
        }
        if missing { symbol("icloud.slash", NSRect(x: bounds.midX-12, y: bounds.midY-10, width: 24, height: 20)) }
        if check {
            let frame = NSRect(x: bounds.width-34, y: 10, width: 24, height: 24)
            if selected { NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: frame).fill() }
            symbol(selected ? "checkmark" : "circle", selected ? frame.insetBy(dx: 5, dy: 5) : frame)
        }
        var x: CGFloat = 8
        if favorite { symbol("heart.fill", NSRect(x:x, y:11, width:16, height:14)); x += 21 }
        if movie { symbol("video.fill", NSRect(x:x, y:12, width:17, height:12)); x += 21 }
        if let text = caption as NSString? {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                        .foregroundColor: NSColor.white, .paragraphStyle: style]
            let width = min(bounds.width - x - (check ? 42 : 6), text.size(withAttributes: attrs).width + 16)
            guard width > 25 else { return }
            let frame = NSRect(x: x, y: 7, width: width, height: 23)
            NSColor.black.withAlphaComponent(0.52).setFill()
            NSBezierPath(roundedRect: frame, xRadius: 11, yRadius: 11).fill()
            text.draw(in: frame.insetBy(dx: 7, dy: 4), withAttributes: attrs)
        }
    }
}

private final class ImageCell: NSCollectionViewItem {
    private var request: Task<Void, Never>?
    private var key: String?
    private var marks: Marks?
    private var small = false
    private var missing = false
    private var check = false, favorite = false, movie = false
    private var caption: String?
    var focused = false { didSet { if oldValue != focused { decorate() } } }
    override var isSelected: Bool { didSet { if oldValue != isSelected { decorate() } } }
    deinit { request?.cancel() }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.contentsGravity = .resizeAspectFill
        view.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
    }

    private func decorate() {
        view.layer?.borderColor = (isSelected ? NSColor.systemOrange : NSColor.white).cgColor
        view.layer?.borderWidth = focused || isSelected ? 2 : 0
        guard !small && (check || favorite || movie || caption != nil || missing) else {
            marks?.isHidden = true
            return
        }
        let badge = marks ?? Marks(frame: view.bounds)
        if marks == nil {
            marks = badge
            badge.autoresizingMask = [.width, .height]
            view.addSubview(badge)
        }
        badge.isHidden = false
        badge.check = check
        badge.selected = isSelected
        badge.favorite = favorite
        badge.movie = movie
        badge.caption = caption
        badge.missing = missing
        badge.needsDisplay = true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        request?.cancel()
        key = nil
        view.layer?.contents = nil
        marks?.isHidden = true
    }

    func display(_ item: MacMedia, grid: MediaCollection, model: Catalog, caption: String?) {
        self.caption = caption
        small = grid.mosaic
        check = model.selectingItems || model.canKeep
        favorite = !small && model.liked(item)
        movie = item.movie
        focused = grid.isFocused(item.id)
        decorate()
        let edge = small ? 96 : 480
        let next = "\(item.versionKey):\(edge)"
        guard next != key else { return }
        key = next
        request?.cancel()
        if missing { missing = false; decorate() }
        view.setAccessibilityLabel(item.title)
        view.toolTip = small ? nil : item.title
        let cached = thumbnailStore(edge).object(forKey: next as NSString)
        let fallback = cached ?? cachedPreview(item)
        view.layer?.contents = fallback?.cgImage
        guard cached == nil, !small || fallback == nil else { return }
        request = Task { [weak self] in
            let image = await PreviewQueue.shared.load(item, edge: edge)
            guard !Task.isCancelled, let self, self.key == next else { return }
            if let image {
                storeThumbnail(image, edge: edge, key: next)
                view.layer?.contents = image.cgImage
            } else if fallback == nil {
                missing = true
                decorate()
            }
        }
    }
}

final class LibraryScroll: NSScrollView {
    weak var model: Catalog?
    var onScroll: ((Bool) -> Void)?
    private var idle: DispatchWorkItem?
    private var pending: Int?
    private var pinchingFrom: Double?
    private var pinchEdge = 0.0
    private var pivot = CGPoint.zero
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var focus: (index: Int, y: CGFloat, fraction: CGFloat)?
    private var updateQueued = false
    private var revision = 0

    func trackPosition() {
        contentView.wantsLayer = true
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(positionChanged),
            name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @objc func positionChanged() {
        guard !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.updateQueued = false
            self?.checkPosition()
        }
    }

    override func magnify(with event: NSEvent) {
        guard let grid = documentView as? MediaCollection else { return }
        magnify(by: event.magnification, phase: event.phase, at: grid.convert(event.locationInWindow, from: nil))
    }

    // Keep the scale in screen points. A requested size may be quite different
    // from the actual tile after rounding to a whole number of columns.
    func magnify(by delta: CGFloat, phase: NSEvent.Phase, at point: CGPoint) {
        guard let model, let grid = documentView as? MediaCollection,
              let flow = grid.collectionViewLayout as? NSCollectionViewFlowLayout,
              delta.isFinite, !grid.entries.isEmpty else { return }
        if phase == .began || pinchingFrom == nil {
            pinchingFrom = grid.preferred
            pinchEdge = flow.itemSize.width
            revision &+= 1
            pending = nil
            contentView.layer?.removeAnimation(forKey: "scale")
            pivot = CGPoint(x: point.x - grid.visibleRect.minX, y: point.y - grid.visibleRect.minY)
            if let index = grid.indexPathForItem(at: point)?.item ?? grid.nearestIndex(to: point),
               let frame = grid.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame {
                focus = (index, pivot.y, min(1, max(0, (point.y - frame.minY) / max(1, frame.height))))
            }
        }
        let ending = phase == .ended || phase == .cancelled || phase.isEmpty
        let minEdge = grid.fittedEdge(Catalog.minimumEdge)
        let maxEdge = grid.fittedEdge(Catalog.maximumEdge)
        pinchEdge = min(maxEdge, max(minEdge, pinchEdge * (1 + delta)))
        let ratio = pinchEdge / flow.itemSize.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if ending || ratio < 1 || (delta > 0 && ratio > 1.34) {
            let wasSmall = grid.mosaic
            if ending {
                grid.preferred = phase == .cancelled ? pinchingFrom ?? grid.preferred :
                    min(Catalog.maximumEdge, max(Catalog.minimumEdge, pinchEdge))
                grid.interactiveEdge = nil
            } else {
                // Add a small overscan when shrinking to cover both edges until the next reflow.
                // Limit the number of extra cells when hundreds of tiles are already visible.
                let visible = contentSize.width * contentSize.height / max(1, pinchEdge * pinchEdge)
                let overscan = max(0.78, min(0.93, sqrt(visible / (visible + 155))))
                grid.interactiveEdge = max(minEdge, pinchEdge * (ratio < 1 ? overscan : 1))
            }
            grid.lastWidth = 0
            let previous = flow.itemSize.width
            grid.updateMetrics()
            if previous != flow.itemSize.width {
                // Resolve the new viewport before AppKit creates cells. Laying out
                // the old scroll offset first would decode an unrelated set of photos.
                let pitch = flow.itemSize.width + flow.minimumLineSpacing
                let rows = (grid.entries.count + grid.columns - 1) / grid.columns
                let height = flow.sectionInset.top + CGFloat(rows) * pitch - flow.minimumLineSpacing + flow.sectionInset.bottom
                grid.setFrameSize(CGSize(width: contentSize.width, height: max(height, contentSize.height)))
                if let focus, grid.entries.indices.contains(focus.index) {
                    let y = flow.sectionInset.top + CGFloat(focus.index / grid.columns) * pitch + flow.itemSize.height * focus.fraction
                    let origin = max(0, min(grid.bounds.height - contentSize.height, y - focus.y))
                    contentView.scroll(to: NSPoint(x: 0, y: origin))
                    reflectScrolledClipView(contentView)
                    pivot.y = min(contentSize.height, max(0, y - grid.visibleRect.minY))
                }
            }
            if wasSmall != grid.mosaic { grid.refreshCells() }
        }

        let residual = pinchEdge / max(1, flow.itemSize.width)
        if ending {
            pinchingFrom = nil
            focus = nil
            model.gridSize = grid.preferred
            contentView.layer?.sublayerTransform = CATransform3DIdentity
            if !reduceMotion && abs(residual - 1) > 0.001 {
                animateScale(residual, at: pivot)
            }
            positionChanged()
        } else if !reduceMotion {
            contentView.layer?.sublayerTransform = transform(max(1, residual), at: pivot)
        }
    }

    private func transform(_ scale: CGFloat, at pivot: CGPoint) -> CATransform3D {
        guard let layer = contentView.layer else { return CATransform3DIdentity }
        let x = pivot.x - layer.bounds.width * layer.anchorPoint.x
        let y = (contentView.isFlipped ? pivot.y : layer.bounds.height - pivot.y) - layer.bounds.height * layer.anchorPoint.y
        return CATransform3DMakeAffineTransform(CGAffineTransform(translationX: x, y: y)
            .scaledBy(x: scale, y: scale).translatedBy(x: -x, y: -y))
    }

    private func animateScale(_ ratio: CGFloat, at point: CGPoint) {
        let zoom = CABasicAnimation(keyPath: "sublayerTransform")
        zoom.fromValue = transform(ratio, at: point)
        zoom.toValue = CATransform3DIdentity
        zoom.duration = 0.24
        zoom.timingFunction = CAMediaTimingFunction(name: .easeOut)
        contentView.layer?.add(zoom, forKey: "scale")
    }

    func transition(from old: CGFloat, to new: CGFloat) {
        guard !reduceMotion, window != nil else { return }
        animateScale(min(1.35, max(0.74, old / new)), at: CGPoint(x: contentSize.width / 2, y: contentSize.height / 2))
    }

    func preserveFocus(_ grid: MediaCollection, selected: Int?) {
        if let selected, grid.entries.indices.contains(selected),
                  let frame = grid.layoutAttributesForItem(at: IndexPath(item: selected, section: 0))?.frame,
                  grid.visibleRect.intersects(frame) {
            reveal(selected)
        } else if let index = grid.nearestIndex(to: CGPoint(x: grid.visibleRect.midX, y: grid.visibleRect.midY)) {
            let latest = model?.section == .library && grid.bounds.height > contentSize.height &&
                grid.bounds.height - grid.visibleRect.maxY < 2
            reveal(latest ? grid.entries.count - 1 : index)
        }
    }

    // An already-loaded library can arrive before AppKit measures the new grid.
    // Wait for a real document height before restoring the scroll position.
    func reveal(_ index: Int) {
        revision &+= 1
        pending = index
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let index = pending, contentSize.height > 0, contentSize.width > 0,
            let grid = documentView as? MediaCollection, grid.entries.indices.contains(index)
        else { return }
        pending = nil
        let version = revision
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, let model = self.model, self.revision == version,
                grid.entries.indices.contains(index) else { return }
            grid.layoutSubtreeIfNeeded()
            if index == grid.entries.count - 1 && model.section == .library {
                grid.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .bottom)
                grid.scroll(NSPoint(x: 0, y: max(0, grid.bounds.height - self.contentSize.height)))
            } else if index == 0 {
                grid.scroll(.zero)
            } else {
                grid.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .centeredVertically)
            }
            self.checkPosition()
            self.onScroll?(false)
            model.scrollTo = nil
        }
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onScroll?(true)
        positionChanged()
        idle?.cancel()
        let restore = DispatchWorkItem { [weak self] in self?.onScroll?(false) }
        idle = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: restore)
    }

    func checkPosition() {
        guard let model, model.section == .library, let view = documentView as? MediaCollection else { return }
        let remaining = view.bounds.height - documentVisibleRect.maxY
        let show = remaining > max(160, contentSize.height / 2)
        if model.showLatest != show { model.showLatest = show }
        let rect = view.visibleRect
        guard let index = view.nearestIndex(to: CGPoint(x: rect.midX, y: rect.midY)) else { return }
        let current = remaining < 2 ? view.entries.last : rect.minY < 2 ? view.entries.first : view.entries[index]
        let year = current?.capture.map { String($0.year) }
        if model.visibleYear != year { model.visibleYear = year }
    }
}

final class MediaCollection: NSCollectionView {
    weak var catalog: Catalog?
    var entries: [MacMedia] = []
    var preferred = 172.0
    var lastWidth: CGFloat = 0
    var positions: [String: Int] = [:]
    private var anchorID: String?
    private var cursorID: String? {
        didSet {
            if let oldValue, let index = positions[oldValue] { showFocus(index, false) }
            if let cursorID, let index = positions[cursorID] { showFocus(index, true) }
        }
    }
    func showFocus(_ index: Int, _ focused: Bool) {
        (item(at: IndexPath(item: index, section: 0)) as? ImageCell)?.focused = focused
    }
    func isFocused(_ id: String) -> Bool { cursorID == id }

    private(set) var columns = 1

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The collection is recreated when leaving the viewer. Wait for the
        // hosting view to finish installing its responder chain.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.attachedSheet == nil,
                  !(window.firstResponder is NSTextView), self.catalog?.inspecting == nil else { return }
            window.makeFirstResponder(self)
        }
    }

    func resetCursor(to id: String?) {
        cursorID = id
        anchorID = id
    }

    func refreshCells() {
        guard let catalog else { return }
        for case let cell as ImageCell in visibleItems() {
            guard let path = indexPath(for: cell), entries.indices.contains(path.item) else { continue }
            let item = entries[path.item]
            let caption = catalog.section == .dates ? item.capture?.label(upTo: .day) ?? mac("unknown")
                : catalog.section == .review ? catalog.ranking.reasons[item.id] : nil
            cell.display(item, grid: self, model: catalog, caption: caption)
        }
    }

    var interactiveEdge: CGFloat?
    var mosaic: Bool { (interactiveEdge ?? preferred) < 92 }
    func fittedEdge(_ target: CGFloat) -> CGFloat {
        let width = enclosingScrollView?.contentSize.width ?? bounds.width
        let gap: CGFloat = target < 92 ? 1 : 2
        let count = max(1, ((width + gap) / (target + gap)).rounded())
        return max(1, floor((width + gap) / count - gap))
    }
    override func magnify(with event: NSEvent) {
        enclosingScrollView?.magnify(with: event)
    }

    func nearestIndex(to point: CGPoint) -> Int? {
        guard !entries.isEmpty, let flow = collectionViewLayout as? NSCollectionViewFlowLayout else { return nil }
        let pitch = max(1, flow.itemSize.width + flow.minimumInteritemSpacing)
        let row = max(0, Int((point.y - flow.sectionInset.top) / pitch))
        let column = max(0, min(columns - 1, Int((point.x - flow.sectionInset.left) / pitch)))
        return min(entries.count - 1, row * columns + column)
    }
    func updateMetrics() {
        if let layout = collectionViewLayout as? NSCollectionViewFlowLayout, let scroll = enclosingScrollView {
            let width = scroll.contentSize.width
            if width > 0 && lastWidth != width {
                lastWidth = width
                let gap: CGFloat = mosaic ? 1 : 2
                // Settle on whole columns. Scale continuously between these sizes
                // on the compositor so no unused strip appears along either edge.
                let requested = interactiveEdge ?? preferred
                let count = (width + gap) / (requested + gap)
                columns = max(1, Int(interactiveEdge == nil ? count.rounded() : ceil(count)))
                let edge = floor((width + gap) / CGFloat(columns) - gap)
                let inset = max(0, floor((width + gap - CGFloat(columns) * (edge + gap)) / 2))
                layout.sectionInset = NSEdgeInsets(top: 88, left: inset, bottom: 86, right: inset)
                layout.minimumInteritemSpacing = gap
                layout.minimumLineSpacing = gap
                if edge > 1 { layout.itemSize = CGSize(width: edge, height: edge) }
            }
        }
    }

    override func layout() {
        updateMetrics()
        super.layout()
    }

    private func at(_ event: NSEvent) -> IndexPath? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
              entries.indices.contains(path.item) else { return nil }
        return path
    }

    override func mouseDown(with event: NSEvent) {
        guard let path = at(event), let catalog, !catalog.saving else { super.mouseDown(with: event); return }
        window?.makeFirstResponder(self)
        let item = entries[path.item]
        let frame = layoutAttributesForItem(at: path)?.frame ?? .zero
        let point = convert(event.locationInWindow, from: nil)
        let check = (catalog.canKeep || catalog.selectingItems) &&
            point.x > frame.maxX - 44 && point.y > frame.maxY - 44
        cursorID = item.id
        catalog.focusedID = item.id
        if event.modifierFlags.contains(.shift), let anchorID, let first = positions[anchorID] {
            let range = min(first, path.item)...max(first, path.item)
            catalog.selected.formUnion(entries[range].map(\.id))
            catalog.selecting = true
        } else if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) ||
                    check || (catalog.selectingItems && !catalog.canKeep && event.clickCount == 1) {
            anchorID = item.id
            catalog.toggleSelection(item.id)
        } else {
            anchorID = item.id
            catalog.open(item)
        }
    }

    override func selectAll(_ sender: Any?) {
        guard let catalog, !catalog.saving else { return }
        resetCursor(to: nil)
        catalog.selecting = true
        catalog.selected = Set(entries.map(\.id))
    }

    private func currentIndex(_ catalog: Catalog) -> Int? {
        if let cursorID, let index = positions[cursorID] { return index }
        return catalog.selected.compactMap { positions[$0] }.min()
    }

    private func moveCursor(_ step: Int, extending: Bool, catalog: Catalog) {
        guard !entries.isEmpty else { return }
        let current = currentIndex(catalog)
        let next: Int
        if let current {
            // Down from a longer row can still reach a short final row.
            if step == columns && current / columns == (entries.count - 1) / columns { return }
            next = min(entries.count - 1, current + step)
            guard next >= 0, next != current else { return }
        } else {
            // Start inside the visible part of the timeline, even after manual scrolling.
            let visible = indexPathsForVisibleItems().map(\.item).filter { index in
                guard let frame = layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return false }
                return frame.midY >= visibleRect.minY + 80 && frame.midY <= visibleRect.maxY - 86
            }
            next = catalog.section == .library ? (visible.max() ?? entries.count - 1) : (visible.min() ?? 0)
        }
        let id = entries[next].id
        catalog.focusedID = id
        if extending, let current {
            let start = anchorID.flatMap { positions[$0] } ?? current
            anchorID = entries[start].id
            cursorID = id
            catalog.selected = Set(entries[min(start, next)...max(start, next)].map(\.id))
        } else {
            resetCursor(to: id)
            if !catalog.selecting { catalog.selected = [] }
        }
        let path = IndexPath(item: next, section: 0)
        if let frame = layoutAttributesForItem(at: path)?.frame {
            // Reveal only the obscured edge, accounting for the floating controls.
            scrollToVisible(frame.insetBy(dx: 0, dy: -86))
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let catalog, !catalog.saving, catalog.removal == nil, catalog.inspecting == nil,
              window?.attachedSheet == nil else { return }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = Int(event.keyCode)
        if modifiers.isEmpty || modifiers == .shift {
            let step: Int
            switch key {
            case kVK_LeftArrow: step = -1
            case kVK_RightArrow: step = 1
            case kVK_UpArrow: step = -columns
            case kVK_DownArrow: step = columns
            default: step = 0
            }
            if step != 0 {
                moveCursor(step, extending: modifiers == .shift, catalog: catalog)
                return
            }
        }
        if modifiers.isEmpty && [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter].contains(key) {
            if !event.isARepeat, let i = currentIndex(catalog) { catalog.open(entries[i]) }
            return
        }
        if (key == kVK_Delete || key == kVK_ForwardDelete) && (modifiers.isEmpty || modifiers == .command) {
            if !event.isARepeat && catalog.section != .dates {
                if catalog.selected.isEmpty, !catalog.selecting, let i = currentIndex(catalog),
                   catalog.focusedID == entries[i].id {
                    catalog.requestRemoval([entries[i]])
                } else {
                    catalog.requestRemoval(entries.filter { catalog.selected.contains($0.id) })
                }
            }
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = at(event), let catalog, !catalog.saving else { return nil }
        let item = entries[path.item]
        resetCursor(to: item.id)
        if !selectionIndexPaths.contains(path) {
            selectionIndexPaths = [path]
            catalog.selected = [item.id]
        }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
            let command = NSMenuItem(title: title, action: #selector(performAction(_:)), keyEquivalent: "")
            command.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            command.target = self
            command.representedObject = action
            menu.addItem(command)
        }
        add(L10n.enlarge, "arrow.up.left.and.arrow.down.right") { catalog.open(item) }
        if !item.movie { add(L10n.filter, "slider.horizontal.3") { catalog.open(item, edit: true) } }
        add(catalog.liked(item) ? L10n.unfavorite : L10n.favorite, "heart") { catalog.favorite(item) }
        let selected = entries.filter { catalog.selected.contains($0.id) }
        if selected.count == 1 && !item.movie {
            for turn in PhotoTurn.allCases {
                add(turn.title, turn.symbol) { catalog.rotate(item, turn) }
            }
        }
        if !catalog.resolvingDates { add(mac("adjustDate"), "calendar") { catalog.editDates(selected) } }
        if let url = item.file?.url {
            add(mac("finder"), "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        if catalog.canKeep {
            add(catalog.section == .kept ? L10n.reviewAgain : L10n.keep, "checkmark") { catalog.keep(selected) }
        }
        if catalog.section != .kept && catalog.section != .dates {
            add(L10n.deleteCount(selected.count), "trash") { catalog.requestRemoval(selected) }
        }
        return menu
    }
    @objc private func performAction(_ item: NSMenuItem) { (item.representedObject as? () -> Void)?() }
}

struct MediaGrid: NSViewRepresentable {
    let model: Catalog
    let items: [MacMedia]
    let selected: Set<String>
    let preferred: Double
    let section: SectionID
    let scrollTo: String?
    let captions: [String: String]
    let onScroll: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let grid = context.coordinator.grid
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        layout.sectionInset = NSEdgeInsets(top: 88, left: 0, bottom: 86, right: 0)
        layout.itemSize = CGSize(width: preferred, height: preferred)
        grid.collectionViewLayout = layout
        grid.wantsLayer = true
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
        grid.register(ImageCell.self, forItemWithIdentifier: Coordinator.identifier)
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        let scroll = LibraryScroll()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = grid
        scroll.trackPosition()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        let grid = coord.grid
        grid.catalog = model
        let libraryScroll = scroll as? LibraryScroll
        libraryScroll?.model = model
        libraryScroll?.onScroll = onScroll
        coord.syncing = true
        defer { coord.syncing = false }
        let wasMosaic = grid.mosaic
        if grid.preferred != preferred {
            // Selection and zoom can arrive together before AppKit has updated the cells.
            let index = selected.count == 1 ? selected.first.flatMap { grid.positions[$0] } : nil
            libraryScroll?.preserveFocus(grid, selected: index)
            libraryScroll?.transition(from: grid.preferred, to: preferred)
            grid.preferred = preferred
            grid.lastWidth = 0
            grid.updateMetrics()
            grid.needsLayout = true
        }
        let initial = coord.section != section || grid.entries.isEmpty
        let ids = section == .library ? [] : items.map(\.id)
        let changed = initial || coord.rowVersion != model.rowVersion || coord.ids != ids || coord.captions != captions
        if !initial, section == .library, coord.rowVersion != model.rowVersion, scrollTo == nil, !items.isEmpty {
            // Metadata can finish arriving after someone has already started browsing.
            if grid.bounds.height - grid.visibleRect.maxY < 2 {
                libraryScroll?.reveal(items.count - 1)
            } else if let center = grid.nearestIndex(to: NSPoint(x: grid.visibleRect.midX, y: grid.visibleRect.midY)),
                      let next = model.positions[grid.entries[center].id], next != center {
                libraryScroll?.reveal(next)
            }
        }
        grid.entries = items
        if changed {
            coord.rowVersion = model.rowVersion
            coord.ids = ids
            coord.captions = captions
            coord.section = section
            grid.positions = section == .library ? model.positions : Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
            grid.reloadData()
            libraryScroll?.positionChanged()
        }
        let checks = model.selectingItems || model.canKeep
        if checks != coord.checks || coord.favorites != model.favoriteIDs || wasMosaic != grid.mosaic {
            coord.checks = checks
            coord.favorites = model.favoriteIDs
            grid.refreshCells()
        }
        if changed || selected != coord.selection {
            coord.selection = selected
            grid.selectionIndexPaths = Set(selected.compactMap { grid.positions[$0].map { IndexPath(item: $0, section: 0) } })
        }
        if !items.isEmpty && (initial || scrollTo != nil) {
            grid.resetCursor(to: scrollTo == model.focusedID ? scrollTo : nil)
            let index = scrollTo.flatMap { grid.positions[$0] } ?? (section == .library ? items.count - 1 : 0)
            libraryScroll?.reveal(index)
        }
    }

    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        static let identifier = NSUserInterfaceItemIdentifier("LVLY.Photo")
        var checks = false
        var favorites = Set<String>()
        let grid = MediaCollection()
        var rowVersion = -1
        var ids = [String]()
        var selection = Set<String>()
        var captions = [String: String]()
        var syncing = false
        var section: SectionID?

        func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { grid.entries.count }
        func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            let cell = view.makeItem(withIdentifier: Self.identifier, for: path)
            if let model = grid.catalog {
                let item = grid.entries[path.item]
                let caption = section == .dates ? item.capture?.label(upTo: .day) ?? mac("unknown") : captions[item.id]
                (cell as? ImageCell)?.display(item, grid: grid, model: model, caption: caption)
            }
            return cell
        }

        func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { sync() }
        func collectionView(_ view: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { sync() }
        private func sync() {
            guard !syncing else { return }
            selection = Set(grid.selectionIndexPaths.compactMap { path in
                grid.entries.indices.contains(path.item) ? grid.entries[path.item].id : nil
            })
            grid.catalog?.selected = selection
        }
    }
}
