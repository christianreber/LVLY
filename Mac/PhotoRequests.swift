import AppKit
import AVFoundation
import Photos

// Grid and analysis requests stay local. Only a deliberate open, comparison or export
// may let Apple Photos retrieve the selected asset from iCloud.
enum PhotoRequests {
    // Bound decoded previews by bytes as well as item count. Exports never use this cache.
    private static let previews: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 4
        return cache
    }()

    static func clearPreviews() { previews.removeAllObjects() }

    enum Purpose: Equatable {
        case thumbnail(Int)
        case display
        case export

        var allowsNetwork: Bool {
            if case .thumbnail = self { return false }
            return true
        }

        var target: CGSize {
            let edge: Int
            switch self {
            case .thumbnail(let size): edge = size
            case .display: edge = 3000
            case .export: return PHImageManagerMaximumSize
            }
            return CGSize(width: edge, height: edge)
        }

        func options() -> PHImageRequestOptions {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = allowsNetwork
            options.deliveryMode = .highQualityFormat
            options.resizeMode = self == .export ? .none : .fast
            return options
        }
    }

    // Cancellation can race with a synchronous PhotoKit callback. Finishing an
    // AsyncStream twice is safe, and cancellation never waits for a cloud download.
    static func request<Value>(_ start: (@escaping (Value?) -> Void) -> PHImageRequestID) async -> Value? {
        guard !Task.isCancelled else { return nil }
        let (stream, continuation) = AsyncStream<Value>.makeStream()
        let id = start { value in
            if let value { continuation.yield(value) }
            continuation.finish()
        }
        continuation.onTermination = { reason in
            if case .cancelled = reason, id != PHInvalidImageRequestID { Images.manager.cancelImageRequest(id) }
        }
        for await value in stream { return Task.isCancelled ? nil : value }
        return nil
    }

    static func image(_ asset: PHAsset, for purpose: Purpose) async -> NSImage? {
        let key = MacMedia.asset(asset).versionKey as NSString
        if purpose == .display, let cached = previews.object(forKey: key) { return cached }
        let options = purpose.options()
        let image: NSImage? = await request { complete in
            Images.manager.requestImage(for: asset, targetSize: purpose.target, contentMode: .aspectFit, options: options) {
                image, info in
                let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
                complete(degraded && purpose.allowsNetwork ? nil : image)
            }
        }
        if let image {
            if purpose == .display, !Task.isCancelled, let rep = image.representations.first {
                let cost = rep.pixelsWide * rep.pixelsHigh * 4
                if cost > 0 { previews.setObject(image, forKey: key, cost: cost) }
            }
            return image
        }
        guard !Task.isCancelled else { return nil }
        if !purpose.allowsNetwork {
            // A smaller cached rendition can exist even on an optimized library.
            options.deliveryMode = .fastFormat
            return await request { complete in
                Images.manager.requestImage(for: asset, targetSize: purpose.target, contentMode: .aspectFit,
                                            options: options) { image, _ in complete(image) }
            }
        }
        // Some formats have no rendered PhotoKit derivative. Decode the current
        // representation locally, respecting orientation and avoiding another download.
        options.isNetworkAccessAllowed = false
        let data: Data? = await request { complete in
            Images.manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in complete(data) }
        }
        guard let data, !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: purpose == .export ? max(asset.pixelWidth, asset.pixelHeight) : 3000
        ]
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary) else { return nil }
        return NSImage(cgImage: frame)
    }

    static func currentData(_ asset: PHAsset) async -> (Data, Int32)? {
        let options = Purpose.export.options()
        options.version = .current
        return await request { complete in
            Images.manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                complete(data.map { ($0, Int32(orientation.rawValue)) })
            }
        }
    }

    static func player(_ asset: PHAsset) async -> AVPlayer? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        let item: AVPlayerItem? = await request { complete in
            Images.manager.requestPlayerItem(forVideo: asset, options: options) { item, _ in complete(item) }
        }
        return item.map(AVPlayer.init(playerItem:))
    }
}
