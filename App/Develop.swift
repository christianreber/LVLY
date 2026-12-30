import CoreImage
#if os(macOS)
import AppKit
typealias PlatformPhoto = NSImage

extension NSImage {
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
#else
import UIKit
typealias PlatformPhoto = UIImage
#endif

enum PhotoTurn: Int, CaseIterable {
    case left = -1, right = 1
    var title: String { self == .left ? L10n.rotateLeft : L10n.rotateRight }
    var symbol: String { self == .left ? "rotate.left" : "rotate.right" }
}

struct Recipe: Equatable {
    var film: Film = .original
    var intensity = 1.0
    var values = [0.0, 0, 0, 0]
    private(set) var turns = 0
    var swapsAxes: Bool { turns % 2 == 1 }
    mutating func rotate(_ direction: PhotoTurn) {
        turns = (turns + direction.rawValue + 4) % 4
    }

    func applying(_ suggestion: Recipe) -> Recipe {
        var result = suggestion
        result.turns = turns
        return result
    }
    static let names = [L10n.exposure, L10n.contrast, L10n.warmth, L10n.saturation]
    static let icons = ["sun.max", "circle.lefthalf.filled", "thermometer.medium", "drop"]
    func value(_ i: Int) -> String {
        if i == 0 {
            return String(format: values[i] == 0 ? "%.1f EV" : "%+.1f EV", locale: Locale.current, values[i] / 10)
        }
        return (values[i] > 0 ? "+" : "") + String(Int(values[i] * 4))
    }
    // Develop the source before applying the creative look. Turning the look
    // down to zero must preserve every light and color adjustment.
    var tables: [Data] {
        var result: [Data] = []
        if values.contains(where: { $0 != 0 }) { result.append(adjustments()) }
        if film != .original && intensity > 0 { result.append(film.table(strength: intensity)) }
        return result
    }

    private func adjustments() -> Data {
        let n = Film.dimension
        let saturation = 1 + values[3] / 25
        let contrast = values[1] / 25 * (values[1] > 0 ? 0.48 : 0.88)
        let factors = [values[2] / 45, 0, -values[2] / 36].map { pow(2.0, (values[0] / 10 + $0) / 2.2) }
        let lut: [[Double]] = factors.map { gain in
            (0..<n).map { level in
                let t = Double(level) / Double(n - 1)
                let exposed = t * gain
                let x: Double
                if gain > 1, exposed > 0.62 {
                    let u = (exposed - 0.62) / (gain - 0.62)
                    x = 0.62 + (exposed - 0.62) / (1 + (gain - 1) * u / 0.38)
                } else {
                    x = exposed
                }
                // Vary the midtone slope without flattening blacks or blowing highlights.
                return x + contrast * 4 * x * (1 - x) * (x - 0.5)
            }
        }
        var rgba = [Float]()
        rgba.reserveCapacity(n * n * n * 4)
        for b in lut[2] {
            for g in lut[1] {
                for r in lut[0] {
                    let light = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    // Limit saturation as a unit to keep highly colored pixels in gamut.
                    var sat = saturation
                    if sat > 1 {
                        let high = max(r, g, b)
                        let low = min(r, g, b)
                        if high > light { sat = min(sat, (1 - light) / (high - light)) }
                        if low < light { sat = min(sat, light / (light - low)) }
                    }
                    let y = light * (1 - sat)
                    rgba.append(Float(y + r * sat))
                    rgba.append(Float(y + g * sat))
                    rgba.append(Float(y + b * sat))
                    rgba.append(1)
                }
            }
        }
        return rgba.withUnsafeBytes { Data($0) }
    }
}

actor Develop {
    // Limit continuously changing previews. The settled frame and export still
    // use the original input, so adjustment passes never compound.
    static let interactiveEdge: CGFloat = 900
    static let settleDelay: Duration = .milliseconds(130)
    static let shared = Develop()
    private let color = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.workingColorSpace: color, .outputColorSpace: color])
    private func process(_ image: PlatformPhoto, _ recipe: Recipe, edge: CGFloat?) -> CIImage? {
        #if os(macOS)
        guard let cg = image.cgImage else { return nil }
        var source = CIImage(cgImage: cg)
        #else
        // PhotoKit may return the same raw pixels with a UIImage orientation.
        // CIImage's metadata option alone misses that flag. Orient exactly once,
        // before resizing or applying a profile, for both preview and full export.
        guard let raw = image.cgImage.map({ CIImage(cgImage: $0) }) ?? image.ciImage else { return nil }
        let orientation: CGImagePropertyOrientation = switch image.imageOrientation {
        case .up: .up
        case .down: .down
        case .right: .right
        case .left: .left
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .rightMirrored: .rightMirrored
        case .leftMirrored: .leftMirrored
        @unknown default: .up
        }
        var source = raw.oriented(orientation)
        #endif
        switch recipe.turns {
        case 1: source = source.oriented(.right)
        case 2: source = source.oriented(.down)
        case 3: source = source.oriented(.left)
        default: break
        }
        if let edge {
            let scale = min(1, edge / max(source.extent.width, source.extent.height))
            source = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return Self.applyTables(source, recipe)
    }

    #if os(macOS)
    // Keep the source primaries through the whole export, including pure rotations.
    static func exportFrame(_ input: CGImage, orientation: Int, recipe: Recipe, color: CGColorSpace) -> CGImage? {
        let upright = CIImage(cgImage: input).oriented(forExifOrientation: Int32(orientation))
        guard let result = applyTables(upright, recipe) else { return nil }
        let renderer = CIContext(options: [.workingColorSpace: color, .outputColorSpace: color, .cacheIntermediates: false])
        return renderer.createCGImage(result, from: result.extent, format: .RGBA8, colorSpace: color)
    }
    #endif

    private static func applyTables(_ input: CIImage, _ recipe: Recipe) -> CIImage? {
        var source = input
        for table in recipe.tables {
            guard !Task.isCancelled else { return nil }
            source = source.applyingFilter(
                "CIColorCube", parameters: ["inputCubeDimension": Film.dimension, "inputCubeData": table])
        }
        return source
    }
    func render(_ image: PlatformPhoto, _ recipe: Recipe, edge: CGFloat = 1400) -> PlatformPhoto? {
        guard !Task.isCancelled, let source = process(image, recipe, edge: edge),
            !Task.isCancelled, let output = context.createCGImage(source, from: source.extent)
        else { return nil }
        return PlatformPhoto(cgImage: output)
    }
    func jpeg(_ image: PlatformPhoto, _ recipe: Recipe) -> Data? {
        guard let source = process(image, recipe, edge: nil) else { return nil }
        return context.jpegRepresentation(of: source, colorSpace: color, options: [:])
    }
    func histogram(_ image: PlatformPhoto) -> [Double] {
        guard let cg = image.cgImage else { return [] }
        var bins = Array(repeating: 0, count: 64)
        var samples = [UInt8](repeating: 0, count: 128 * 128)
        samples.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(
                data: bytes.baseAddress, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        for pixel in samples { bins[Int(pixel) / 4] += 1 }
        let peak = Double(max(1, bins.max() ?? 1))
        return bins.map { sqrt(Double($0) / peak) }
    }
}
