import Accelerate
import CoreML
import CryptoKit
import Foundation
import Photos
import ImageIO
import Vision

struct Assessment {
    let id: String
    let time: Date
    let favorite: Bool
    let sharpness: Double
    let aesthetics: Double?
    let utility: Bool
    let print: VNFeaturePrintObservation?
    let pixels: [UInt8]
    var soft: Bool { sharpness < 2.8 }
    let score: Double
    let reviewReason: String?

    // Compute once per image, never inside a comparison sort or during progress reporting.
    init(
        id: String, time: Date, favorite: Bool, sharpness: Double, aesthetics: Double?,
        utility: Bool, print: VNFeaturePrintObservation?, pixels: [UInt8]
    ) {
        self.id = id
        self.time = time
        self.favorite = favorite
        self.sharpness = sharpness
        self.aesthetics = aesthetics
        self.utility = utility
        self.print = print
        self.pixels = pixels
        var total = 0
        var clipped = 0
        var blacks = 0
        var whites = 0
        var low = 255
        var high = 0
        for pixel in pixels {
            let v = Int(pixel)
            total += v
            if v < 5 || v > 250 { clipped += 1 }
            if v < 19 { blacks += 1 }
            if v > 240 { whites += 1 }
            low = min(low, v)
            high = max(high, v)
        }
        let count = max(1, pixels.count)
        let mean = Double(total) / Double(count)
        let fallback = 0.4 - abs(mean - 125) / 520 - 0.35 * Double(clipped) / Double(count)
        let blurry = sharpness < 2.8
        score =
            (aesthetics ?? fallback) + min(sharpness / 160, 0.24) + (favorite ? 0.5 : 0)
            - (blurry ? 0.35 : 0) - (utility ? 0.8 : 0)
        if favorite || pixels.isEmpty {
            reviewReason = nil
        } else if blacks * 10 > count * 9 || mean < 23 {
            reviewReason = L10n.dark
        } else if whites * 10 > count * 9 || mean > 237 {
            reviewReason = L10n.bright
        } else if blurry {
            reviewReason = L10n.blurry
        } else if utility {
            reviewReason = L10n.note
        } else if let aesthetics, aesthetics < -0.48 {
            reviewReason = L10n.lowRated
        } else if high - low < 33 {
            reviewReason = L10n.lowContrast
        } else {
            reviewReason = nil
        }
    }
    func matches(_ other: Assessment, elapsed: TimeInterval? = nil) -> Bool {
        guard !pixels.isEmpty, pixels.count == other.pixels.count else { return false }
        let seconds = abs(elapsed ?? time.timeIntervalSince(other.time))
        if pixels == other.pixels { return true }
        guard seconds <= 180 else { return false }
        let limit = (print != nil && other.print != nil ? 53 : 9) * pixels.count
        var delta = 0
        for i in pixels.indices {
            delta += abs(Int(pixels[i]) - Int(other.pixels[i]))
            if delta >= limit { return false }
        }
        let error = Double(delta) / Double(pixels.count)
        if let a = print, let b = other.print {
            var distance: Float = 0
            if (try? a.computeDistance(&distance, to: b)) != nil, distance.isFinite, distance > 0.00001 {
                return distance < 0.49 && error < 53
            }
        }
        // Never treat a zero distance by itself as a duplicate.
        return error < 9
    }

}

struct Ranking {
    var groups: [[String]] = []
    var suggestions: [String] = []
    var soft: [String] = []
    var review: [String] = []
    var reasons: [String: String] = [:]
    var duplicates: [[String]] = []
    var skipped = 0
    var withoutVision = 0

    init(_ input: [Assessment] = [], limit: Int = 20, captureTimes: [String: Date]? = nil) {
        func clock(_ image: Assessment) -> Date? {
            if let captureTimes { return captureTimes[image.id] }
            return image.time
        }
        let sorted = input.sorted {
            $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score
        }
        soft = sorted.filter { $0.soft && !$0.favorite }.map(\.id)
        for item in sorted.reversed() {
            if let reason = item.reviewReason {
                review.append(item.id)
                reasons[item.id] = reason
            }
        }
        withoutVision = sorted.filter { $0.aesthetics == nil }.count
        var leaders: [Assessment] = []
        var clusters: [[String]] = []
        // An identical preview may be years away. Other matches are only
        // possible in the same or a neighboring three-minute bucket.
        var exact: [[UInt8]: Int] = [:]
        var nearby: [Int: [Int]] = [:]
        for image in sorted {
            if Task.isCancelled { return }
            let time = clock(image)
            let bucket = time.map { Int(floor($0.timeIntervalSince1970 / 180)) }
            var match = exact[image.pixels]
            if match == nil, let time, let bucket {
                for key in (bucket - 1)...(bucket + 1) {
                    for index in nearby[key] ?? [] {
                        if let match, index >= match { break }
                        if let other = clock(leaders[index]), image.matches(leaders[index], elapsed: time.timeIntervalSince(other)) {
                            match = index
                            break
                        }
                    }
                }
            }
            if let i = match {
                exact[image.pixels] = i
                clusters[i].append(image.id)
            } else {
                if !image.pixels.isEmpty { exact[image.pixels] = leaders.count }
                if let bucket { nearby[bucket, default: []].append(leaders.count) }
                leaders.append(image)
                clusters.append([image.id])
            }
        }
        groups = clusters.filter { $0.count > 1 }
        // Prefer different moments before filling spare slots from the same five minutes.
        let candidates = leaders.filter { $0.favorite || (!$0.utility && !$0.soft) }
        var moments = Set<Int>()
        var first: [String] = []
        var rest: [String] = []
        for image in candidates {
            guard let time = clock(image) else { first.append(image.id); continue }
            let bin = Int(time.timeIntervalSince1970 / 300)
            if moments.insert(bin).inserted { first.append(image.id) } else { rest.append(image.id) }
        }
        suggestions = Array((first + rest).prefix(max(0, limit)))
    }
}

actor Analyzer {
    // Some simulator backends return identical non-nil observations on unrelated images.
    // Probe once per process before using these observations for anyone's library.
    static let visionAvailable: Bool = {
        guard let url = Bundle.main.url(forResource: "Welcome", withExtension: "jpg"),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let sample = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let crop = sample.cropping(
                to: CGRect(x: 0, y: 0, width: sample.width / 3, height: sample.height / 4))
        else { return false }
        let (quality, a) = vision(sample)
        let (second, b) = vision(crop)
        guard let a, let b, let q = quality?.overallScore, let other = second?.overallScore,
            q.isFinite, other.isFinite, abs(q - other) > 0.00001
        else { return false }
        var distance: Float = 0
        do { try a.computeDistance(&distance, to: b) } catch { return false }
        return distance.isFinite && distance > 0.01
    }()
    private var viewerOpen = false
    func prioritizeViewer(_ open: Bool) { viewerOpen = open }
    private var cache: [String: Assessment] = [:]
    private var originalHashes: [String: Data] = [:]
    private var index = AnalysisIndex()
    private var restored = false
    private let revision = "4-\(ProcessInfo.processInfo.operatingSystemVersionString)"
    private func cacheKey(_ asset: PHAsset) -> String {
        "\(revision)|\(asset.localIdentifier)|\(asset.creationDate?.timeIntervalSince1970 ?? 0)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)|\(asset.isFavorite)"
    }
    func clear() {
        cache.removeAll()
        originalHashes.removeAll()
        index?.clear()
        restored = false
    }

    struct Pending {
        let photo: PHAsset
        let key: String
    }
    func prepare(_ assets: [PHAsset]) -> (known: [Assessment], pending: [Pending]) {
        let entries = assets.reversed().map { Pending(photo: $0, key: cacheKey($0)) }
        let keys = Set(entries.map(\.key))
        cache = cache.filter { keys.contains($0.key) }
        originalHashes = originalHashes.filter { keys.contains($0.key) }
        index?.restore(keeping: keys, reading: !restored) { key, item, digest in
            cache[key] = item
            if let digest, digest.count == 32 { originalHashes[key] = digest }
        }
        restored = true
        var known: [Assessment] = []
        var pending: [Pending] = []
        for entry in entries {
            if let item = cache[entry.key], item.id == entry.photo.localIdentifier {
                known.append(item)
            } else {
                pending.append(entry)
            }
        }
        return (known, pending)
    }

    // Bound PhotoKit requests and Vision work together. Never queue one job per asset.
    private func process<T: Sendable>(_ entries: [Pending], work: @escaping @Sendable (PHAsset) async -> T?)
        async -> [T?]
    {
        let info = ProcessInfo.processInfo
        let workers =
            viewerOpen || info.isLowPowerModeEnabled
                || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? 1 : 3
        var results = [T?](repeating: nil, count: entries.count)
        await withTaskGroup(of: (Int, T?).self) { tasks in
            var next = 0
            func enqueue(_ i: Int) {
                let photo = entries[i].photo
                tasks.addTask(priority: .utility) { (i, await work(photo)) }
            }
            while next < min(workers, entries.count) {
                enqueue(next)
                next += 1
            }
            for await (i, value) in tasks {
                results[i] = value
                if next < entries.count && !Task.isCancelled {
                    enqueue(next)
                    next += 1
                }
            }
        }
        return results
    }
    func assess(_ entries: [Pending]) async -> [Assessment] {
        let results = await process(entries) { await Self.evaluate($0) }
        guard !Task.isCancelled else { return [] }
        for (i, item) in results.enumerated() {
            if let item { cache[entries[i].key] = item }
        }
        index?.batch {
            for (i, item) in results.enumerated() {
                if let item { index?.store(item, key: entries[i].key) }
            }
        }
        return results.compactMap { $0 }
    }

    private static func evaluate(_ asset: PHAsset) async -> Assessment? {
        guard !Task.isCancelled, let image = await Images.load(asset, size: 410, qos: .utility),
            let cg = image.cgImage, !Task.isCancelled
        else { return nil }
        return autoreleasepool {
            let (scores, feature) = Self.visionAvailable ? Self.vision(cg) : (nil, nil)
            let details = Self.detail(cg)
            return Assessment(
                id: asset.localIdentifier, time: asset.creationDate ?? .distantPast,
                favorite: asset.isFavorite, sharpness: details.sharpness,
                aesthetics: scores.map { Double($0.overallScore) }, utility: scores?.isUtility == true,
                print: feature, pixels: details.thumbnail)
        }
    }

    static func vision(_ cg: CGImage) -> (VNImageAestheticsScoresObservation?, VNFeaturePrintObservation?) {
        let feature = VNGenerateImageFeaturePrintRequest()
        feature.revision = VNGenerateImageFeaturePrintRequestRevision2
        let quality = VNCalculateImageAestheticsScoresRequest()
        #if targetEnvironment(simulator)
            for device in MLComputeDevice.allComputeDevices {
                if case .cpu = device {
                    quality.setComputeDevice(device, for: .main)
                    feature.setComputeDevice(device, for: .main)
                }
            }
        #endif
        let handler = VNImageRequestHandler(cgImage: cg)
        try? handler.perform([feature, quality])
        return (quality.results?.first, feature.results?.first)
    }

    // Only read original bytes for visually identical local candidates.
    // Edited photos, RAW pairs and Live Photos aren't interchangeable stills.
    private final class Digest {
        private var hash = SHA256()
        private var received = false
        func add(_ data: Data) {
            guard !data.isEmpty else { return }
            hash.update(data: data)
            received = true
        }
        func finish() -> Data? { received ? Data(hash.finalize()) : nil }
    }
    private static func digest(_ asset: PHAsset) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        guard resources.count == 1, let original = resources.first, original.type == .photo else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        // PhotoKit delivers a resource's chunks in order on a serial queue.
        // Never hold several complete originals in memory.
        return await withCheckedContinuation { result in
            let digest = Digest()
            PHAssetResourceManager.default().requestData(
                for: original, options: options,
                dataReceivedHandler: { digest.add($0) },
                completionHandler: { error in result.resume(returning: error == nil ? digest.finish() : nil) })
        }
    }

    #if os(macOS)
    func updatingFavorites(_ values: [Assessment], _ favorites: [String: Bool]) -> ([Assessment], Ranking) {
        let updated = values.map { value in
            guard let flag = favorites[value.id], flag != value.favorite else { return value }
            return Assessment(id: value.id, time: value.time, favorite: flag, sharpness: value.sharpness,
                              aesthetics: value.aesthetics, utility: value.utility, print: value.print, pixels: value.pixels)
        }
        return (updated, Ranking(updated))
    }
    #endif

    func rank(_ values: [Assessment]) -> Ranking { Ranking(values) }

    func duplicates(
        _ values: [Assessment], assets: [String: PHAsset],
        progress: @escaping @Sendable (Int, Int) async -> Void
    ) async -> [[String]] {
        guard !Task.isCancelled else { return [] }
        let candidates = Dictionary(grouping: values.filter { !$0.pixels.isEmpty }, by: \.pixels)
        var pending: [Pending] = []
        var hashes = [Data: [String]]()
        for group in candidates.values where group.count > 1 {
            for item in group.sorted(by: { $0.score > $1.score }) {
                guard let asset = assets[item.id], !asset.mediaSubtypes.contains(.photoLive) else { continue }
                let key = cacheKey(asset)
                if let hash = originalHashes[key] {
                    hashes[hash, default: []].append(item.id)
                } else {
                    pending.append(Pending(photo: asset, key: key))
                }
            }
        }
        if !pending.isEmpty { await progress(0, pending.count) }
        for start in stride(from: 0, to: pending.count, by: 60) {
            guard !Task.isCancelled else { return [] }
            let batch = Array(pending[start..<min(start + 60, pending.count)])
            let digests = await process(batch) { await Self.digest($0) }
            guard !Task.isCancelled else { return [] }
            index?.batch {
                for (i, digest) in digests.enumerated() {
                    guard let digest else { continue }
                    let entry = batch[i]
                    hashes[digest, default: []].append(entry.photo.localIdentifier)
                    originalHashes[entry.key] = digest
                    index?.storeHash(digest, key: entry.key)
                }
            }
            await progress(start + batch.count, pending.count)
        }
        let scores = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0.score) })
        return hashes.values.filter { $0.count > 1 }.map { group in
            group.sorted {
                let left = scores[$0, default: 0], right = scores[$1, default: 0]
                return left == right ? $0 < $1 : left > right
            }
        }.sorted { $0[0] < $1[0] }
    }

    // Fixed-size grayscale Laplacian. This is a review hint, never a deletion rule.
    static func detail(_ image: CGImage) -> (sharpness: Double, thumbnail: [UInt8]) {
        let n = 160
        var pixels = [UInt8](repeating: 0, count: n * n)
        let success = pixels.withUnsafeMutableBytes { data -> Bool in
            guard
                let context = CGContext(
                    data: data.baseAddress, width: n, height: n, bitsPerComponent: 8,
                    bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard success else { return (5, []) }
        let count = vDSP_Length(pixels.count)
        var input = [Float](repeating: 0, count: pixels.count)
        var response = input
        vDSP_vfltu8(pixels, 1, &input, 1, count)
        vDSP_imgfir(input, vDSP_Length(n), vDSP_Length(n), [0, -1, 0, -1, 4, -1, 0, -1, 0], &response, 3, 3)
        var sum: Float = 0
        vDSP_svesq(response, 1, &sum, count)
        var samples = [UInt8]()
        samples.reserveCapacity(256)
        for y in stride(from: 5, to: n, by: 10) {
            for x in stride(from: 5, to: n, by: 10) { samples.append(pixels[y * n + x]) }
        }
        return (sqrt(Double(sum) / Double((n - 2) * (n - 2))), samples)
    }
}
