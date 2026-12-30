import Photos
import SwiftUI

enum PhotoStyle {
    static let canvas = Color(red: 0.055, green: 0.055, blue: 0.064)
    static let accent = Color(red: 1, green: 0.50, blue: 0.235)
    static let subtle = Color(white: 0.66)
    static let ink = Color(white: 0.96)
    static let primary = LinearGradient(
        colors: [.white, Color(white: 0.89)], startPoint: .top, endPoint: .bottom)
}

extension View {
    func photoCaption() -> some View {
        font(.caption2.weight(.medium)).tracking(1.05).textCase(.uppercase).lineLimit(1)
    }

    @ViewBuilder func floatingControls<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, macOS 26, *) {
            #if os(macOS)
            self.background(Color(white: 0.09).opacity(0.52), in: shape)
                .glassEffect(.regular, in: shape)
            #else
            self.glassEffect(.regular, in: shape)
            #endif
        } else {
            self.background(.thinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.20), lineWidth: 0.75))
        }
    }
}

#if os(iOS)
struct PhotoTitle: View {
    let asset: PHAsset
    var isSeries: Bool
    var position: Int
    var count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(isSeries ? L10n.series : L10n.library) · \(position) / \(count)")
                .photoCaption().foregroundStyle(.white.opacity(0.76))
            if let date = asset.creationDate {
                Text(date.formatted(.dateTime.day().month(.wide).year()))
                    .font(.headline.weight(.medium)).tracking(-0.25)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}
#endif

struct PhotoPill: ButtonStyle {
    var filled = false
    var selected = false
    var compact = false

    private var font: Font {
        #if os(macOS)
        .system(size: compact ? 13 : 15)
        #else
        compact ? .footnote : .subheadline
        #endif
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font.weight(filled ? .semibold : .medium))
            .foregroundStyle(filled ? PhotoStyle.canvas : selected ? PhotoStyle.ink : Color(white: 0.70))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 3 : (filled ? 19 : 14))
            .frame(minHeight: filled ? 42 : 36)
            .background {
                if filled {
                    Capsule().fill(PhotoStyle.primary)
                } else {
                    Capsule().fill(.white.opacity(selected ? 0.115 : 0.0))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(selected ? 0.24 : 0.14), lineWidth: 0.8))
            .frame(minHeight: 44).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.63 : 1)
    }
}

#if os(iOS)
// One stationary index. The scale moves in whole steps so dragging is independent of start position.
struct PhotoDial: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    let readout: String
    @State private var start: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func set(_ newValue: Double) {
        let clamped = min(range.upperBound, max(range.lowerBound, newValue))
        let snapped = (clamped / step).rounded() * step
        if value != snapped { value = snapped }
    }

    var body: some View {
        GeometryReader { geo in
            let gap = max(6, min(10, geo.size.width / 51))
            Canvas { context, size in
                let mid = size.width / 2
                let center = Int((value / step).rounded())
                let radius = Int(mid / gap) + 1
                for index in (center - radius)...(center + radius) {
                    let x = mid + Double(index - center) * gap
                    let within = range.contains(Double(index) * step)
                    let major = index.isMultiple(of: 5)
                    let height: CGFloat = index == 0 ? 21 : major ? 17 : 8
                    let width: CGFloat = major ? 1.4 : 1
                    let tick = CGRect(
                        x: x - width / 2, y: (size.height - height) / 2, width: width, height: height)
                    let fade = min(1.0, max(0.0, (mid - abs(x - mid)) / (mid * 0.33)))
                    let alpha = within ? (major ? 0.72 : 0.32) : 0.09
                    context.fill(
                        Path(roundedRect: tick, cornerRadius: 1), with: .color(.white.opacity(alpha * fade)))
                }
            }
            .overlay {
                Capsule().fill(PhotoStyle.accent).frame(width: 2.5, height: 32)
                    .shadow(color: PhotoStyle.accent.opacity(0.55), radius: 5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1).onChanged { drag in
                    let initial = start ?? value
                    if start == nil { start = initial }
                    set(initial - drag.translation.width / gap * step)
                }.onEnded { _ in start = nil })
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: value) { _, _ in start != nil && !reduceMotion }
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityIdentifier("photoDial").accessibilityValue(readout)
        .accessibilityAdjustableAction { direction in set(value + (direction == .increment ? step : -step)) }
    }
}
#endif

// Keep the slider's visual track thin and expose the value to VoiceOver.
struct TonalSlider: View {
    let name: String
    let controlID: String
    let readout: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let active: Bool
    let activate: () -> Void
    let reset: () -> Void

    var body: some View {
        VStack(spacing: -5) {
            HStack {
                Text(name).foregroundStyle(PhotoStyle.ink)
                Spacer(minLength: 8)
                Button(action: reset) {
                    Text(readout).monospacedDigit().foregroundStyle(active ? PhotoStyle.accent : PhotoStyle.ink)
                        .frame(minWidth: 44, minHeight: 32, alignment: .trailing)
                }.buttonStyle(.plain).accessibilityLabel(L10n.resetValue(name))
            }
            #if os(macOS)
            .font(.system(size: 15, weight: .medium))
            #else
            .font(.subheadline.weight(.medium))
            #endif
            GeometryReader { box in
                let width = max(0, box.size.width - 18)
                let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.13)).frame(height: 4)
                    Capsule().fill(active ? PhotoStyle.accent : Color(white: 0.81))
                        .frame(width: 9 + width * fraction, height: 4)
                    Circle().fill(PhotoStyle.primary).frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.45), radius: 3, y: 2).offset(x: width * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1).onChanged { gesture in
                        if !active { activate() }
                        let relative = min(1, max(0, (gesture.location.x - 9) / max(1, width)))
                        let raw = range.lowerBound + (range.upperBound - range.lowerBound) * relative
                        let next = (raw / step).rounded() * step
                        if next != value { value = next }
                    }
                )
                .onTapGesture { location in
                    activate()
                    let relative = min(1, max(0, (location.x - 9) / max(1, width)))
                    let raw = range.lowerBound + (range.upperBound - range.lowerBound) * relative
                    value = (raw / step).rounded() * step
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityIdentifier(
                    "slider-" + controlID
                ).accessibilityValue(readout)
                .accessibilityAdjustableAction { direction in
                    activate()
                    value = min(
                        range.upperBound,
                        max(range.lowerBound, value + (direction == .increment ? step : -step)))
                }
            }.frame(height: 36)
        }
    }
}

struct LuminanceGraph: View {
    let samples: [Double]
    var body: some View {
        Canvas { context, size in
            guard !samples.isEmpty else { return }
            let spacing = size.width / Double(samples.count)
            let sum = samples.reduce(0) { $0 + $1 * $1 }
            var running = 0.0
            var median: Int?
            for (i, sample) in samples.enumerated() {
                running += sample * sample
                if median == nil && running >= sum / 2 { median = i }
                let height = max(2, sample * (size.height - 2))
                let bar = CGRect(
                    x: CGFloat(i) * spacing, y: size.height - height,
                    width: min(2, spacing * 0.52), height: height)
                context.fill(
                    Path(roundedRect: bar, cornerRadius: 1),
                    with: .color(i == median ? PhotoStyle.accent : .white.opacity(0.31)))
            }
        }.accessibilityLabel(L10n.histogram)
    }
}

// The outline tracks navigation. Only this button changes the keep decision.
struct SeriesMark: View {
    let index: Int
    let kept: Bool
    let locked: Bool
    let toggle: () -> Void

    var body: some View {
        let label = locked ? L10n.keepProtected : (kept ? L10n.unmarkKeep : L10n.chooseKeep)
        Button(action: toggle) {
            Image(systemName: locked ? "lock.fill" : kept ? "checkmark.circle.fill" : "circle")
                .font(.system(size: locked ? 16 : 27, weight: .medium))
                .symbolRenderingMode(.palette).foregroundStyle(.white, PhotoStyle.accent)
                .frame(width: 34, height: 34).background(.black.opacity(0.42), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(locked).padding(8)
        .accessibilityLabel(L10n.numberedShot(index + 1) + ", " + label)
        .accessibilityIdentifier("keepShot-\(index)")
        .accessibilityAddTraits(kept && !locked ? .isSelected : [])
        .help(label)
    }
}

struct SeriesActions: View {
    let total: Int
    let deleting: Int
    let removable: Int
    let keepAll: () -> Void
    let apply: () -> Void
    let deleteAll: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(L10n.keepAll, action: keepAll)
                .buttonStyle(PhotoPill(filled: deleting == 0))
            if deleting > 0 && deleting < total {
                Button(L10n.seriesAction(total - deleting, deleting), action: apply)
                    .buttonStyle(PhotoPill(filled: true))
                    .accessibilityIdentifier("applySeries")
            } else if deleting == total {
                Text(L10n.chooseKeep).font(.footnote).foregroundStyle(.secondary)
            }
            if removable > 0 {
                Menu {
                    Button(role: .destructive, action: deleteAll) {
                        Label(removable == total ? L10n.deleteAll : L10n.deleteCount(removable), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.bold()).frame(width: 42, height: 44)
                        .contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                #endif
                .accessibilityLabel(L10n.more).accessibilityIdentifier("seriesMenu")
            }
        }
    }
}
