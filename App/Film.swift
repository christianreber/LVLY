import Accelerate
import Foundation

enum Film: String, CaseIterable {
    case original = "Original"
    case studio = "Studio"
    case gold = "Gold 400"
    case nord = "Nord 100"
    case chrome = "Chrome 64"
    case fade = "Fade 200"
    case cine = "Cine 800"
    case mono = "Mono 400"

    // Lightness knots at 1/8 intervals in OKLab. Shadow/highlight offsets are
    // thousandths of the a,b axes. Hue changes are degrees, chroma is a gain.
    private var profile: FilmProfile {
        switch self {
        case .original:
            return FilmProfile([0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1])
        case .studio:
            return FilmProfile(
                [0.025, 0.121, 0.245, 0.385, 0.526, 0.658, 0.780, 0.893, 0.998],
                shade: (-1, -3), sun: (2, 3), foliage: (3, 0.94), sky: (-2, 1.02))
        case .gold:
            return FilmProfile(
                [0.115, 0.157, 0.239, 0.369, 0.518, 0.666, 0.796, 0.897, 0.991],
                shade: (6, -10), sun: (10, 25), foliage: (-11, 0.86), sky: (-10, 0.86), warm: (4, 1.09))
        case .nord:
            return FilmProfile(
                [0.102, 0.153, 0.254, 0.383, 0.522, 0.654, 0.776, 0.886, 0.993],
                shade: (-13, -15), sun: (-4, -6), foliage: (14, 0.68), sky: (-9, 0.94), warm: (-3, 0.86))
        case .chrome:
            return FilmProfile(
                [0.042, 0.102, 0.201, 0.339, 0.498, 0.660, 0.801, 0.904, 0.997],
                shade: (-3, -8), sun: (4, 6), foliage: (6, 1.04), sky: (4, 1.20), warm: (-4, 1.19),
                skyDepth: 0.041)
        case .fade:
            return FilmProfile(
                [0.198, 0.224, 0.294, 0.408, 0.541, 0.664, 0.771, 0.866, 0.967],
                shade: (11, -9), sun: (7, 15), foliage: (-7, 0.67), sky: (-4, 0.72), warm: (0, 0.84))
        case .cine:
            return FilmProfile(
                [0.075, 0.117, 0.219, 0.349, 0.493, 0.638, 0.769, 0.879, 0.983],
                shade: (-22, -18), sun: (13, 19), foliage: (15, 0.70), sky: (-17, 0.92), warm: (3, 1.07))
        case .mono:
            return FilmProfile([0.072, 0.118, 0.196, 0.325, 0.492, 0.672, 0.820, 0.922, 0.996], mono: true)
        }
    }

    static let dimension = 32

    // The Swift runtime builds each immutable cube on first use, shared across
    // editor and advisor. Changing strength only interpolates two buffers.
    private enum Tables {
        static let original = Film.original.makeCube()
        static let studio = Film.studio.makeCube()
        static let gold = Film.gold.makeCube()
        static let nord = Film.nord.makeCube()
        static let chrome = Film.chrome.makeCube()
        static let fade = Film.fade.makeCube()
        static let cine = Film.cine.makeCube()
        static let mono = Film.mono.makeCube()
    }
    private var cube: [Float] {
        switch self {
        case .original: Tables.original
        case .studio: Tables.studio
        case .gold: Tables.gold
        case .nord: Tables.nord
        case .chrome: Tables.chrome
        case .fade: Tables.fade
        case .cine: Tables.cine
        case .mono: Tables.mono
        }
    }

    func table(strength: Double) -> Data {
        let values: [Float]
        if self == .original || strength <= 0 {
            values = Tables.original
        } else if strength >= 1 {
            values = cube
        } else {
            values = vDSP.linearInterpolate(Tables.original, cube, using: Float(strength))
        }
        return values.withUnsafeBytes { Data($0) }
    }

    private func makeCube() -> [Float] {
        let n = Self.dimension
        let transform = profile
        let ramp = (0..<n).map { Double($0) / Double(n - 1) }
        let linear = ramp.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        var values = [Float]()
        values.reserveCapacity(n * n * n * 4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let rgb =
                        self == .original
                        ? (ramp[r], ramp[g], ramp[b])
                        : transform.grade(linear[r], linear[g], linear[b])
                    values.append(Float(rgb.0))
                    values.append(Float(rgb.1))
                    values.append(Float(rgb.2))
                    values.append(1)
                }
            }
        }
        return values
    }
}

private struct FilmProfile {
    typealias Pair = (Double, Double)
    let knots: [Double]
    let shade: Pair
    let sun: Pair
    let foliage: Pair
    let sky: Pair
    let warm: Pair
    let skyDepth: Double
    let mono: Bool

    init(
        _ knots: [Double], shade: Pair = (0, 0), sun: Pair = (0, 0), foliage: Pair = (0, 1),
        sky: Pair = (0, 1), warm: Pair = (0, 1), skyDepth: Double = 0, mono: Bool = false
    ) {
        self.knots = knots
        self.shade = shade
        self.sun = sun
        self.foliage = foliage
        self.sky = sky
        self.warm = warm
        self.skyDepth = skyDepth
        self.mono = mono
    }
    private func smooth(_ lo: Double, _ hi: Double, _ value: Double) -> Double {
        let x = min(1, max(0, (value - lo) / (hi - lo)))
        return x * x * (3 - 2 * x)
    }
    private func curve(_ input: Double) -> Double {
        let x = min(1, max(0, input)) * 8
        let i = min(Int(x), 7)
        let f = x - Double(i)
        let v0 = knots[i]
        let v1 = knots[i + 1]
        let start = i == 0 ? v1 - v0 : (v1 - knots[i - 1]) / 2
        let end = i == 7 ? v1 - v0 : (knots[i + 2] - v0) / 2
        return v0 + (v1 - v0) * f * f * (3 - 2 * f) + f * (1 - f) * (start * (1 - f) - end * f)
    }

    // Standard OKLab D65 transform. Grade lightness independently from color,
    // preserving the direction of neutrals and avoiding per-channel clipping.
    func grade(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let light = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
        let y = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        if mono {
            // Lighten oranges and darken sky blues as a yellow lens filter would.
            let v = curve(light + 0.18 * y + 0.045 * a)
            let gray = encode(v * v * v)
            return (gray, gray, gray)
        }
        let c = hypot(a, y)
        let angle = atan2(y, a) * 180 / Double.pi
        func sector(_ center: Double, _ radius: Double) -> Double {
            let d = abs(angle - center)
            return 1 - smooth(radius * 0.18, radius, min(d, 360 - d))
        }

        // Soft overlapping hue masks prevent seams. Protect orange midtones
        // across a wide brightness range without detecting or storing faces.
        let skin =
            sector(50, 41) * smooth(0.018, 0.055, c) * (1 - smooth(0.14, 0.22, c))
            * smooth(0.15, 0.34, light) * (1 - smooth(0.86, 0.99, light))
        let green = sector(135, 63)
        let blue = sector(-115, 75)
        let orange = sector(41, 63)
        let guardColor = 1 - 0.84 * skin
        let rotation = (green * foliage.0 + blue * sky.0 + orange * warm.0) * guardColor * Double.pi / 180
        let gain = green * (foliage.1 - 1) + blue * (sky.1 - 1) + orange * (warm.1 - 1)
        let saturation = 1 + gain * guardColor * (1 - 0.7 * smooth(0.16, 0.29, c))
        let cosR = cos(rotation) * saturation
        let sinR = sin(rotation) * saturation
        let target = curve(light) - blue * smooth(0.025, 0.14, c) * skyDepth
        let weight =
            smooth(0.05, 0.29, light) * (1 - smooth(0.77, 1, light))
            * (1 - 0.55 * smooth(0.08, 0.23, c)) * guardColor * 0.001
        let hi = smooth(0.28, 0.72, light)
        let aa = a * cosR - y * sinR + weight * (shade.0 + (sun.0 - shade.0) * hi)
        let bb = y * cosR + a * sinR + weight * (shade.1 + (sun.1 - shade.1) * hi)
        return rgb(target, aa, bb)
    }

    private func encode(_ linear: Double) -> Double {
        let x = min(1, max(0, linear))
        return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    private func rgb(_ light: Double, _ a: Double, _ b: Double) -> (Double, Double, Double) {
        func cube(_ x: Double) -> Double { x * x * x }
        func convert(_ scale: Double) -> (Double, Double, Double) {
            let l = cube(light + scale * (0.3963377774 * a + 0.2158037573 * b))
            let m = cube(light - scale * (0.1055613458 * a + 0.0638541728 * b))
            let s = cube(light - scale * (0.0894841775 * a + 1.291485548 * b))
            let red = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
            let green = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
            let blue = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
            return (red, green, blue)
        }
        func inGamut(_ rgb: (Double, Double, Double)) -> Bool {
            min(rgb.0, rgb.1, rgb.2) >= -0.000001 && max(rgb.0, rgb.1, rgb.2) <= 1.000001
        }
        var color = convert(1)
        if !inGamut(color) {
            // Project out-of-gamut colors along their OKLab hue at constant lightness.
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<9 {
                let t = (lo + hi) * 0.5
                if inGamut(convert(t)) { lo = t } else { hi = t }
            }
            color = convert(lo)
        }
        return (encode(color.0), encode(color.1), encode(color.2))
    }
}
