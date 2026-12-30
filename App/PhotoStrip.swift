import Photos
import SwiftUI
import UIKit

// The session has a fixed order. Only the editor skips videos. Resolve the
// selected asset without walking the entire library when the slider moves.
struct StripLayout {
    var count: Int
    var width: CGFloat
    var gap: CGFloat
    var viewport: CGFloat
    var pitch: CGFloat { width + gap }
    var extent: CGFloat { max(0, CGFloat(count) * pitch - gap) }
    var inset: CGFloat { max(0, (viewport - extent) / 2) }

    func offset(_ index: Int) -> CGFloat {
        min(max(0, extent - viewport), max(0, CGFloat(index) * pitch + (width - viewport) / 2))
    }

    func visible(_ offset: CGFloat) -> Range<Int> {
        let start = min(count, max(0, Int(floor((offset - inset) / pitch)) - 2))
        let end = min(count, Int(ceil((offset + viewport - inset) / pitch)) + 2)
        return start..<max(start, end)
    }

    static func position(_ index: Int, in ids: [Int]?) -> Int? {
        guard let ids else { return index }
        var lo = 0
        var hi = ids.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ids[mid] < index { lo = mid + 1 } else { hi = mid }
        }
        return lo < ids.count && ids[lo] == index ? lo : nil
    }
}

struct PhotoStrip: UIViewRepresentable {
    let assets: [PHAsset]
    var indices: [Int]? = nil
    let selected: Int
    let size: CGSize
    var kept = Set<String>()
    var locked = Set<String>()
    var toggleKeep: ((String) -> Void)? = nil
    var drafts: [Int: Recipe] = [:]
    let choose: (Int) -> Void
    var series: Bool { toggleKeep != nil }
    var editor: Bool { indices != nil }
    var viewer: Bool { !series && !editor }

    func makeUIView(context: Context) -> Row { Row(self) }

    func updateUIView(_ row: Row, context: Context) {
        let previous = row.source
        row.source = self
        if previous.selected != selected || previous.size != size {
            row.centerSelection = true
            row.animateSelection = previous.selected != selected
            row.setNeedsLayout()
        } else if previous.drafts.count != drafts.count || previous.kept != kept || previous.locked != locked {
            row.setNeedsLayout()
        }
    }

    final class Row: UIScrollView {
        var source: PhotoStrip
        var centerSelection = true
        var animateSelection = false
        private var oldSize = CGSize.zero
        private var cells: [Int: Tile] = [:]
        private let options: PHImageRequestOptions = {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = false
            return o
        }()
        init(_ value: PhotoStrip) {
            source = value
            super.init(frame: .zero)
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            accessibilityIdentifier = value.editor ? "editorStrip" : "detailStrip"
        }
        required init?(coder: NSCoder) { fatalError() }

        override func touchesShouldCancel(in view: UIView) -> Bool {
            if source.series && view is UIControl { return true }
            return super.touchesShouldCancel(in: view)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0 else { return }
            let size = source.size
            let layout = StripLayout(
                count: source.indices?.count ?? source.assets.count,
                width: size.width, gap: source.editor ? 8 : (source.viewer ? 2 : 6), viewport: bounds.width)
            let extent = CGSize(width: max(layout.extent, bounds.width), height: bounds.height)
            if contentSize != extent { contentSize = extent }
            if centerSelection || oldSize != bounds.size {
                let animate =
                    animateSelection && oldSize == bounds.size && !UIAccessibility.isReduceMotionEnabled
                oldSize = bounds.size
                centerSelection = false
                animateSelection = false
                if let position = StripLayout.position(source.selected, in: source.indices) {
                    setContentOffset(CGPoint(x: layout.offset(position), y: 0), animated: animate)
                }
            }
            let visible = layout.visible(contentOffset.x)
            var pool: [Tile] = []
            for key in cells.keys where !visible.contains(key) {
                if let tile = cells.removeValue(forKey: key) {
                    tile.cancel()
                    pool.append(tile)
                }
            }
            for position in visible {
                let i = source.indices?[position] ?? position
                let tile: Tile
                if let ready = cells[position] {
                    tile = ready
                } else {
                    if let reuse = pool.popLast() {
                        tile = reuse
                    } else {
                        tile = Tile(series: source.series)
                        tile.preview.addTarget(self, action: #selector(selectedTile(_:)), for: .touchUpInside)
                        tile.mark?.addTarget(self, action: #selector(toggle(_:)), for: .touchUpInside)
                        addSubview(tile)
                    }
                    cells[position] = tile
                    tile.preview.tag = i
                    tile.preview.accessibilityIdentifier = (source.editor ? "frame-" : "detail-") + String(i)
                    tile.preview.accessibilityLabel = source.editor ? L10n.numberedPhoto(i + 1) : L10n.numberedShot(i + 1)
                    tile.mark?.tag = i
                    tile.mark?.accessibilityIdentifier = "stripKeep-\(i)"
                    tile.load(source.assets[i], options: options)
                }
                let inset: CGFloat = source.viewer && i != source.selected ? 4 : 0
                tile.layer.cornerRadius = source.viewer ? 4 : 11
                tile.frame = CGRect(
                    x: layout.inset + CGFloat(position) * layout.pitch,
                    y: (bounds.height - size.height) / 2, width: size.width, height: size.height).insetBy(dx: 0, dy: inset)
                tile.decorate(
                    selected: i == source.selected, draft: source.drafts[i] != nil,
                    first: source.series && i == 0,
                    kept: source.series && source.kept.contains(source.assets[i].localIdentifier),
                    locked: source.series && source.locked.contains(source.assets[i].localIdentifier))
            }
            for tile in pool { tile.removeFromSuperview() }
        }

        @objc private func selectedTile(_ sender: UIButton) { source.choose(sender.tag) }

        @objc private func toggle(_ sender: UIButton) {
            guard source.assets.indices.contains(sender.tag) else { return }
            let id = source.assets[sender.tag].localIdentifier
            guard !source.locked.contains(id) else { return }
            source.toggleKeep?(id)
        }
    }

    // Clip only the inner corner of the touch target so that a center tap
    // still previews a 70 × 64 thumbnail. The visible symbol is 22 pt.
    private final class KeepButton: UIButton {
        private let check = UIImageView()
        private static let keepIcon = UIImage(systemName: "checkmark.circle.fill")?.applyingSymbolConfiguration(
            UIImage.SymbolConfiguration(paletteColors: [.white, .systemOrange]))
        private static let lockIcon = UIImage(systemName: "lock.circle.fill")?.applyingSymbolConfiguration(
            UIImage.SymbolConfiguration(paletteColors: [.white, .black.withAlphaComponent(0.65)]))
        private static let emptyIcon = UIImage(systemName: "circle", withConfiguration:
            UIImage.SymbolConfiguration(weight: .medium))

        override init(frame: CGRect) {
            super.init(frame: frame)
            check.tintColor = .white
            check.backgroundColor = .black.withAlphaComponent(0.38)
            check.layer.cornerRadius = 11
            check.layer.shadowOpacity = 0.55
            check.layer.shadowOffset = .zero
            check.layer.shadowRadius = 2
            addSubview(check)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.contains(point) && hypot(bounds.maxX - point.x, point.y) <= bounds.width
        }

        override var isHighlighted: Bool {
            didSet { check.alpha = isHighlighted ? 0.55 : 1 }
        }

        func update(kept: Bool, locked: Bool) {
            check.frame = CGRect(x: bounds.width - 27, y: 5, width: 22, height: 22)
            guard check.image == nil || isSelected != kept || isEnabled == locked || displayedIndex != tag else { return }
            displayedIndex = tag
            isEnabled = !locked
            isSelected = kept
            check.image = locked ? Self.lockIcon : (kept ? Self.keepIcon : Self.emptyIcon)
            let action = locked ? L10n.keepProtected : (kept ? L10n.unmarkKeep : L10n.chooseKeep)
            accessibilityLabel = L10n.numberedShot(tag + 1) + ", " + action
        }
        private var displayedIndex: Int?
    }

    private final class Tile: UIView {
        let preview = UIButton(type: .custom)
        let mark: KeepButton?
        private let photo = UIImageView()
        private let badge = UIImageView()
        private var request: PHImageRequestID?
        private var token: UInt = 0
        init(series: Bool) {
            mark = series ? KeepButton(frame: .zero) : nil
            super.init(frame: .zero)
            clipsToBounds = true
            layer.cornerRadius = 11
            layer.cornerCurve = .continuous
            backgroundColor = UIColor(white: 0.11, alpha: 1)
            photo.contentMode = .scaleAspectFill
            photo.tintColor = .secondaryLabel
            badge.tintColor = .white
            badge.layer.shadowOpacity = 0.8
            badge.layer.shadowRadius = 2
            badge.layer.shadowOffset = .zero
            addSubview(photo)
            addSubview(badge)
            addSubview(preview)
            if let mark { addSubview(mark) }
        }
        required init?(coder: NSCoder) { fatalError() }
        deinit { if let request { Images.manager.cancelImageRequest(request) } }

        func cancel() {
            token &+= 1
            if let request { Images.manager.cancelImageRequest(request) }
            request = nil
            photo.image = nil
        }

        func load(_ asset: PHAsset, options: PHImageRequestOptions) {
            let generation = token
            request = Images.manager.requestImage(
                for: asset, targetSize: CGSize(width: 200, height: 200), contentMode: .aspectFill,
                options: options
            ) { [weak self] value, info in
                guard info?[PHImageCancelledKey] as? Bool != true else { return }
                let final = info?[PHImageResultIsDegradedKey] as? Bool != true
                DispatchQueue.main.async { [weak self] in
                    guard let self, token == generation else { return }
                    if final { request = nil }
                    if let value {
                        photo.contentMode = .scaleAspectFill
                        photo.image = value
                    } else if final && photo.image == nil {
                        photo.contentMode = .center
                        photo.image = UIImage(systemName: "icloud.slash")
                    }
                }
            }
        }

        func decorate(selected: Bool, draft: Bool, first: Bool, kept: Bool, locked: Bool) {
            preview.frame = bounds
            if preview.isSelected != selected { preview.isSelected = selected }
            if let mark {
                mark.frame = CGRect(x: bounds.width - 44, y: 0, width: 44, height: 44)
                mark.update(kept: kept && !locked, locked: locked)
            }
            layer.borderWidth = selected ? 2 : 0.6
            layer.borderColor = UIColor.white.withAlphaComponent(selected ? 1 : 0.13).cgColor
            photo.frame = bounds
            badge.isHidden = !draft && !first
            if draft || first {
                let side: CGFloat = first ? 14 : 6
                badge.frame = CGRect(
                    x: first ? 6 : bounds.width - 11, y: bounds.height - side - 5, width: side, height: side)
                badge.image = UIImage(systemName: first ? "sparkles" : "circle.fill")
            }
        }
    }
}
