import Photos
import SwiftUI

struct GridSelection {
    let count: Int
    let columns: Int
    let padding: Int

    // The grid has square cells separated by two points. Round the gutter
    // toward its nearest cell, including the leading alignment slots.
    func index(_ point: CGPoint, width: CGFloat, clamp: Bool) -> Int? {
        guard width > 0, count > 0, columns > 0 else { return nil }
        let pitch = (width + 2) / CGFloat(columns)
        let column = max(0, min(columns - 1, Int(floor((point.x + 1) / pitch))))
        let row = Int(floor((point.y + 1) / pitch))
        let index = row * columns + column - padding
        if clamp { return min(count - 1, max(0, index)) }
        return (0..<count).contains(index) ? index : nil
    }

    struct Drag {
        let start: Int
        let initial: Set<String>
        let selecting: Bool
        private var last: Int?

        init(start: Int, id: String, initial: Set<String>) {
            self.start = start
            self.initial = initial
            selecting = !initial.contains(id)
        }

        // If the user reverses direction, restore the previous state of every
        // cell left behind. Touch only the range between the two endpoints.
        mutating func extend(to end: Int, selected: inout Set<String>, item: (Int) -> String?) {
            guard last != end else { return }
            let previous = last ?? start
            let active = min(start, end)...max(start, end)
            for i in min(previous, end)...max(previous, end) {
                guard let id = item(i) else { continue }
                if active.contains(i) ? selecting : initial.contains(id) {
                    selected.insert(id)
                } else {
                    selected.remove(id)
                }
            }
            last = end
        }
    }
}

// Install one directional gesture on the enclosing scroll view. Buttons keep
// their taps and VoiceOver actions, vertical drags still scroll normally.
struct GridSweep: UIViewRepresentable {
    let review: Review
    let layout: GridSelection
    @Binding var chosen: Set<String>

    func makeUIView(context: Context) -> Probe { Probe(self) }
    func updateUIView(_ probe: Probe, context: Context) {
        if review.revision != probe.source.review.revision || layout.columns != probe.source.layout.columns {
            probe.finish()
        }
        probe.source = self
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var source: GridSweep
        private let pan = UIPanGestureRecognizer()
        private weak var scroll: UIScrollView?
        private var drag: GridSelection.Drag?
        private var start: Int?
        private var timer: CADisplayLink?

        init(_ value: GridSweep) {
            source = value
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.addTarget(self, action: #selector(sweepSelection))
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            guard let scroll = parent as? UIScrollView else { return }
            self.scroll = scroll
            scroll.addGestureRecognizer(pan)
            scroll.panGestureRecognizer.require(toFail: pan)
        }

        func detach() {
            finish()
            scroll?.removeGestureRecognizer(pan)
            scroll = nil
        }

        private func id(_ i: Int) -> String? {
            guard source.review.assets.indices.contains(i) else { return nil }
            let asset = source.review.assets[i]
            return source.review.kind == .kept || asset.canDelete ? asset.localIdentifier : nil
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan else { return true }
            let v = pan.velocity(in: self)
            guard abs(v.x) > abs(v.y), window != nil else { return false }
            let point = pan.location(in: self)
            let delta = pan.translation(in: self)
            let origin = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            guard let i = source.layout.index(origin, width: bounds.width, clamp: false), id(i) != nil
            else { return false }
            start = i
            return true
        }

        @objc private func sweepSelection() {
            switch pan.state {
            case .began:
                guard let start, let key = id(start) else { return }
                drag = GridSelection.Drag(start: start, id: key, initial: source.chosen)
                extend()
                let link = CADisplayLink(target: self, selector: #selector(scrollAtEdge(_:)))
                timer = link
                link.add(to: .main, forMode: .common)
            case .changed: extend()
            case .ended:
                extend()
                finish()
            default:
                if let drag { source.chosen = drag.initial }
                finish()
            }
        }

        private func extend() {
            guard drag != nil, let i = source.layout.index(
                pan.location(in: self), width: bounds.width, clamp: true)
            else { return }
            var next = source.chosen
            drag?.extend(to: i, selected: &next, item: id)
            if next != source.chosen { source.chosen = next }
        }

        @objc private func scrollAtEdge(_ link: CADisplayLink) {
            guard let scroll, window != nil else { finish(); return }
            let y = pan.location(in: scroll).y - scroll.bounds.minY
            let edge: CGFloat = min(54, scroll.bounds.height * 0.14)
            let speed = max(-1, min(1, (max(0, y - scroll.bounds.height + edge) - max(0, edge - y)) / max(1, edge)))
            guard speed != 0 else { return }
            let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            let dy = speed * 650 * (link.targetTimestamp - link.timestamp)
            let target = max(-scroll.adjustedContentInset.top, min(bottom, scroll.contentOffset.y + dy))
            if target != scroll.contentOffset.y {
                scroll.contentOffset.y = target
                extend()
            }
        }

        func finish() {
            timer?.invalidate()
            timer = nil
            start = nil
            drag = nil
        }
    }
}
