import Foundation
import Vision

struct PhotoSuggestion {
    let recipe: Recipe
    let preview: PlatformPhoto
    let reason: String
    let films: [Film]
}

// Read tone and color from a small, orientation-corrected copy. Statistics use
// sRGB display values, the same domain in which the editor defines its curves.
struct PhotoLight {
    let mean: Double
    let contrast: Double
    let warmth: Double
    let chroma: Double
    let clipped: Double
    let highlights: Double
    let neutralCast: Double

    init?(_ image: CGImage) {
        let side = 48
        guard
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var sum = 0.0
        var squares = 0.0
        var cast = 0.0
        var color = 0.0
        var extremes = 0.0
        var whites = 0.0
        var neutralSum = 0.0
        var neutrals = 0.0
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            let r = Double(pixels[i]) / 255
            let g = Double(pixels[i + 1]) / 255
            let b = Double(pixels[i + 2]) / 255
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sum += l
            squares += l * l
            cast += r - b
            let spread = max(r, g, b) - min(r, g, b)
            color += spread
            // A blue sky or orange sunset is not itself a white balance reference.
            if spread < 0.105, l > 0.25, l < 0.91 {
                let w = 1 - spread / 0.105
                neutrals += w
                neutralSum += w * (r - b)
            }
            if l < 0.015 || l > 0.985 { extremes += 1 }
            if l > 0.90 { whites += 1 }
        }
        let count = Double(side * side)
        mean = sum / count
        contrast = sqrt(max(0, squares / count - mean * mean))
        warmth = cast / count
        chroma = color / count
        clipped = extremes / count
        highlights = whites / count
        neutralCast = neutrals > count * 0.04 ? neutralSum / neutrals : 0
    }

    var corrections: [Double] {
        let cap = highlights > 0.08 ? 2.0 : 8.0
        let exposure = max(-5, min(cap, (0.46 - mean) * 19)).rounded()
        // Boosting contrast around middle gray would cancel exposure correction
        // near black or white. Protect those tones before adding contrast.
        let depthCap = max(0, 5 - abs(exposure))
        let depth = max(-3, min(depthCap, (0.20 - contrast) * 34)).rounded()
        let balance = max(-3, min(3, -neutralCast * 51)).rounded()
        let saturation = chroma < 0.025 ? 0 : max(-3, min(2, (0.16 - chroma) * 15)).rounded()
        return [exposure, depth, balance, saturation].map { $0 == 0 ? 0 : $0 }
    }

    var candidates: [Film] {
        if mean < 0.30 { return [.studio, .cine, .gold, .nord] }
        if mean > 0.65 { return [.nord, .fade, .studio, .chrome] }
        if chroma < 0.025 { return [.mono, .studio, .fade, .nord] }
        if contrast < 0.14 { return [.chrome, .studio, .gold, .cine] }
        if chroma > 0.26 { return [.fade, .nord, .studio, .cine] }
        if warmth > 0.07 { return [.nord, .studio, .cine, .fade] }
        if warmth < -0.035 { return [.gold, .cine, .studio, .chrome] }
        return [.cine, .gold, .chrome, .studio]
    }

    func reason(for film: Film) -> String {
        if corrections[0] >= 2 { return L10n.moreLight }
        if corrections[0] <= -2 { return L10n.lessLight }
        if corrections[1] >= 2 { return L10n.moreContrast }
        if corrections[1] <= -2 { return L10n.lessContrast }
        if chroma > 0.26 { return L10n.muteColors }
        switch film {
        case .mono: return L10n.monochrome
        case .cine: return L10n.cool
        case .chrome: return L10n.vivid
        case .gold: return L10n.warm
        case .nord: return L10n.clear
        case .fade: return L10n.soft
        default: return L10n.natural
        }
    }
}

actor PhotoAdvisor {
    static let shared = PhotoAdvisor()
    private let renderer = Develop()

    private func score(_ image: CGImage) -> Double? {
        guard Analyzer.visionAvailable else { return nil }
        let request = VNCalculateImageAestheticsScoresRequest()
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return nil }
        guard let score = request.results?.first?.overallScore, score.isFinite else { return nil }
        return Double(score)
    }

    // Only the open image incurs the extra renders. Evaluate exactly the same
    // curves as the saved copy, with no writes to the original or the library.
    func suggest(_ original: PlatformPhoto) async -> PhotoSuggestion? {
        guard let source = await renderer.render(original, Recipe(), edge: 384),
            let cg = source.cgImage, let light = PhotoLight(cg), !Task.isCancelled
        else { return nil }
        let baseline = score(cg)
        let restrained = light.chroma > 0.26 || light.contrast > 0.31
        let corrections = light.corrections
        var results: [(recipe: Recipe, image: PlatformPhoto, score: Double)] = []
        for (i, film) in light.candidates.enumerated() {
            let intensity: Double
            switch film {
            case .mono, .studio: intensity = 1
            case .cine, .fade: intensity = restrained ? 0.42 : 0.64
            default: intensity = restrained ? 0.56 : 0.78
            }
            let recipe = Recipe(film: film, intensity: intensity, values: corrections)
            guard !Task.isCancelled else { return nil }
            guard let image = await renderer.render(source, recipe, edge: 384), let frame = image.cgImage,
                let adjusted = PhotoLight(frame)
            else { continue }
            // Reject looks that undo a material exposure correction. Check
            // the rendered pixels, since a strong toe or shoulder can override it.
            if corrections[0] >= 2 && adjusted.mean <= light.mean { continue }
            if corrections[0] <= -2 && adjusted.mean >= light.mean { continue }
            let delta: Double
            if let baseline, let value = score(frame) { delta = value - baseline } else { delta = 0 }
            let loss =
                abs(0.46 - adjusted.mean) * 0.20 + abs(0.21 - adjusted.contrast) * 0.22
                + max(0, adjusted.clipped - light.clipped) * 1.5 + Double(i) * 0.012
            results.append((recipe, image, delta - loss))
        }
        guard !Task.isCancelled else { return nil }
        results.sort { $0.score > $1.score }
        guard let best = results.first else { return nil }
        let ranked = results.map { $0.recipe.film }
        let rest = Film.allCases.filter { $0 != .original && !ranked.contains($0) }
        return PhotoSuggestion(
            recipe: best.recipe, preview: best.image,
            reason: light.reason(for: best.recipe.film), films: [.original] + ranked + rest)
    }
}
