import AppKit
import SwiftUI

// Share a position in the photo, independent of resolution and pane dimensions.
@MainActor @Observable final class InspectionZoom {
    @ObservationIgnored private let panes = NSHashTable<InspectionScroll>.weakObjects()
    @ObservationIgnored private(set) var scale: CGFloat = 1
    @ObservationIgnored private(set) var center = CGPoint(x: 0.5, y: 0.5)
    private(set) var enlarged = false

    func attach(_ pane: InspectionScroll) {
        panes.add(pane)
        pane.follow(scale, center)
    }

    func moved(_ pane: InspectionScroll) {
        let factor = max(1, min(8, pane.magnification))
        scale = factor
        center = factor > 1.001 ? pane.relativeCenter : CGPoint(x: 0.5, y: 0.5)
        if enlarged != (factor > 1.001) { enlarged = factor > 1.001 }
        for other in panes.allObjects where other !== pane { other.follow(scale, center) }
    }

    func set(_ factor: CGFloat) {
        scale = max(1, min(8, factor))
        enlarged = scale > 1.001
        if !enlarged { center = CGPoint(x: 0.5, y: 0.5) }
        for pane in panes.allObjects { pane.follow(scale, center) }
    }
}

private final class CenteringClip: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let frame = documentView?.frame else { return rect }
        if frame.width < rect.width { rect.origin.x = (frame.width - rect.width) / 2 }
        if frame.height < rect.height { rect.origin.y = (frame.height - rect.height) / 2 }
        return rect
    }
}

final class InspectionScroll: NSScrollView {
    private let canvas = NSView()
    private var updating = false
    private var photoSize = CGSize.zero
    private var viewport = CGSize.zero
    private var fill = false
    private var start: CGPoint?
    private var last = CGPoint.zero
    weak var zoom: InspectionZoom?
    var tapped: () -> Void = {}
    var swipe: (Int) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = CenteringClip()
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        canvas.wantsLayer = true
        canvas.layer?.contentsGravity = .resize
        documentView = canvas
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 8
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(positionChanged),
            name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ photo: NSImage, fill: Bool, zoom: InspectionZoom) {
        let changed = self.zoom !== zoom
        self.zoom = zoom
        if changed || photoSize != photo.size || self.fill != fill {
            photoSize = photo.size
            self.fill = fill
            viewport = .zero
            sizePhoto()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.layer?.contents = photo.cgImage
        CATransaction.commit()
        if changed { zoom.attach(self) }
    }

    override func layout() {
        super.layout()
        sizePhoto()
    }

    private func sizePhoto() {
        let size = contentView.frame.size
        guard size != viewport, size.width > 0, size.height > 0, photoSize.width > 0, photoSize.height > 0 else { return }
        viewport = size
        let x = size.width / photoSize.width, y = size.height / photoSize.height
        let factor = fill && max(x/y, y/x) < 1.48 ? max(x,y) : min(x,y)
        updating = true
        canvas.setFrameSize(CGSize(width: photoSize.width * factor, height: photoSize.height * factor))
        updating = false
        if let zoom { follow(zoom.scale, zoom.center) }
    }

    var relativeCenter: CGPoint {
        let bounds = contentView.bounds
        return CGPoint(x: bounds.midX / max(1, canvas.frame.width), y: bounds.midY / max(1, canvas.frame.height))
    }

    func follow(_ scale: CGFloat, _ center: CGPoint) {
        guard !updating, viewport.width > 0 else { return }
        updating = true
        defer { updating = false }
        if abs(magnification - scale) > 0.0001 { magnification = scale }
        let bounds = contentView.bounds
        contentView.scroll(to: CGPoint(x: center.x * canvas.frame.width - bounds.width/2,
                                       y: center.y * canvas.frame.height - bounds.height/2))
        reflectScrolledClipView(contentView)
    }

    @objc private func positionChanged() {
        guard !updating, canvas.frame.width > 0, viewport == contentView.frame.size else { return }
        zoom?.moved(self)
    }

    override func smartMagnify(with event: NSEvent) {
        let point = contentView.convert(event.locationInWindow, from: nil)
        let target: CGFloat = magnification > 1.001 ? 1 : 2.5
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setMagnification(target, centeredAt: point)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                animator().setMagnification(target, centeredAt: point)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(singleTap), object: nil)
        if event.clickCount == 2 { smartMagnify(with: event); start = nil; return }
        last = event.locationInWindow
        start = last
    }

    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        if magnification > 1.001 {
            let origin = contentView.bounds.origin
            contentView.scroll(to: CGPoint(x: origin.x - (point.x - last.x) / magnification,
                                           y: origin.y - (point.y - last.y) / magnification))
            reflectScrolledClipView(contentView)
        }
        last = point
    }

    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        self.start = nil
        let dx = event.locationInWindow.x - start.x, dy = event.locationInWindow.y - start.y
        if magnification <= 1.001, abs(dx) > 85, abs(dx) > abs(dy) { swipe(dx < 0 ? 1 : -1) }
        else if abs(dx) + abs(dy) < 7 {
            perform(#selector(singleTap), with: nil, afterDelay: min(0.25, NSEvent.doubleClickInterval))
        }
    }

    @objc private func singleTap() { if window != nil { tapped() } }
}

private struct InspectionPane: NSViewRepresentable {
    let image: NSImage
    let fill: Bool
    let zoom: InspectionZoom
    let tapped: () -> Void
    let swipe: (Int) -> Void
    func makeNSView(context: Context) -> InspectionScroll { InspectionScroll(frame: .zero) }
    func updateNSView(_ pane: InspectionScroll, context: Context) {
        pane.tapped = tapped
        pane.swipe = swipe
        pane.show(image, fill: fill, zoom: zoom)
    }
}

struct InspectPhoto: View {
    let item: MacMedia
    let preview: NSImage
    let zoom: InspectionZoom
    var fill = false
    var recipe = Recipe()
    var swipe: (Int) -> Void = { _ in }
    let tapped: () -> Void
    @State private var detail: NSImage?
    @State private var full: NSImage?
    private struct Key: Equatable { let id: String; let recipe: Recipe; let enlarged: Bool }

    var body: some View {
        let key = Key(id: item.versionKey, recipe: recipe, enlarged: zoom.enlarged)
        InspectionPane(image: detail ?? preview, fill: fill, zoom: zoom, tapped: tapped, swipe: swipe)
            .task(id: key) {
                detail = nil
                guard key.enlarged else { full = nil; return }
                try? await Task.sleep(for: .milliseconds(130))
                guard !Task.isCancelled else { return }
                if full == nil {
                    let loaded = await item.image(edge: 0)
                    guard !Task.isCancelled else { return }
                    full = loaded
                }
                guard let full else { return }
                let result = recipe.hasChanges
                    ? await Develop.shared.render(full, recipe, edge: .greatestFiniteMagnitude) : full
                if !Task.isCancelled { detail = result }
            }
    }
}
