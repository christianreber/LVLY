import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import Photos
import UniformTypeIdentifiers

// A change of file identity or contents invalidates both selection and cached ratings.
// The folder's absolute path and filenames never need to be written to the index.
struct DiskPhoto: Identifiable {
    let url: URL
    let id: String
    var detected: CaptureDate
    var date: Date { detected.value }
    let bytes: Int64
    let movie: Bool
    let screenshot: Bool
    let writable: Bool

    static func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ url: URL) -> DiskPhoto? {
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image) || type.conforms(to: .movie) else { return nil }
        var state = stat()
        guard lstat(url.path, &state) == 0, (state.st_mode & S_IFMT) == S_IFREG,
              (state.st_flags & UInt32(SF_DATALESS)) == 0, state.st_size > 0 else { return nil }
        let mod = state.st_mtimespec
        let date = state.st_birthtimespec.tv_sec > 0 ? state.st_birthtimespec : mod
        let key = "\(url.path)|\(state.st_dev):\(state.st_ino)|\(state.st_size)|\(mod.tv_sec):\(mod.tv_nsec)"
        let file = url.lastPathComponent.lowercased()
        let movie = type.conforms(to: .movie)
        let shot = !movie && ["screenshot", "screen shot", "bildschirmfoto", "bildschirmaufnahme",
                              "capture d’écran", "capture d'écran", "captura de pantalla"].contains { file.hasPrefix($0) }
        return DiskPhoto(url: url, id: Self.key(key),
            detected: CaptureDate(value: Date(timeIntervalSince1970: Double(min(mod.tv_sec, date.tv_sec))),
                                  precision: .day, source: .filesystem), bytes: state.st_size,
            movie: movie, screenshot: shot,
            writable: FileManager.default.isDeletableFile(atPath: url.path) && (state.st_flags & UInt32(UF_IMMUTABLE)) == 0)
    }

    func unchanged() -> Bool { Self.read(url)?.id == id }

    func comparisonSize() async -> ComparisonSize? {
        guard !movie, !Task.isCancelled, unchanged(),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              unchanged() else { return nil }
        let turned = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
        return ComparisonSize(width: turned ? height : width, height: turned ? width : height, bytes: bytes)
    }

    func image(edge: Int) -> NSImage? {
        guard !Task.isCancelled, unchanged(),
            let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        // Omitting the limit gives ImageIO the native dimensions for full-resolution edits.
        if edge > 0 { options[kCGImageSourceThumbnailMaxPixelSize] = edge }
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: frame)
    }

    func digest() throws -> Data {
        guard unchanged() else { throw DesktopError.changed }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        var size = 0
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
            size += chunk.count
        }
        guard size == bytes, unchanged() else { throw DesktopError.changed }
        return Data(hash.finalize())
    }

    func assessment(liked: Bool) -> Assessment? {
        guard let image = image(edge: 410)?.cgImage, !Task.isCancelled else { return nil }
        let (scores, feature) = Analyzer.visionAvailable ? Analyzer.vision(image) : (nil, nil)
        let details = Analyzer.detail(image)
        return Assessment(id: id, time: date, favorite: liked, sharpness: details.sharpness,
                          aesthetics: scores.map { Double($0.overallScore) }, utility: scores?.isUtility == true,
                          print: feature, pixels: details.thumbnail)
    }
}

enum DesktopError: LocalizedError {
    case changed, folder, export
    var errorDescription: String? {
        switch self {
        case .changed: L10n.changed
        case .folder: mac("folderError")
        case .export: mac("exportError")
        }
    }
}

final class FolderAccess {
    let url: URL
    let key: String
    private let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
        key = DiskPhoto.key(url.standardizedFileURL.path)
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }

    func store(_ name: String) -> KeepStore {
        KeepStore(folder: URL.applicationSupportDirectory.appending(path: "LVLY/Folders/\(key)/\(name)"))
    }
}

struct FolderContents {
    var items = [DiskPhoto]()
    var skipped = 0

    static func scan(_ folder: URL) throws -> Self {
        // Never traverse managed Photos libraries, bundles, or symbolic links.
        let fm = FileManager.default
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard !root.pathComponents.contains(where: { $0.lowercased().hasSuffix(".photoslibrary") }),
              fm.isReadableFile(atPath: root.path),
              try root.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]).isDirectory == true,
              try root.resourceValues(forKeys: [.isPackageKey]).isPackage != true
        else { throw DesktopError.folder }
        var contents = Self()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        guard let paths = fm.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in
                contents.skipped += 1
                return true
            }) else { throw DesktopError.folder }
        for case let file as URL in paths {
            try Task.checkCancellation()
            guard let values = try? file.resourceValues(forKeys: keys) else { contents.skipped += 1; continue }
            if values.isSymbolicLink == true || values.isPackage == true || file.pathExtension.lowercased() == "photoslibrary" {
                paths.skipDescendants()
                continue
            }
            guard values.isRegularFile == true, let type = UTType(filenameExtension: file.pathExtension),
                  type.conforms(to: .image) || type.conforms(to: .movie) else { continue }
            if let item = DiskPhoto.read(file) { contents.items.append(item) } else { contents.skipped += 1 }
        }
        contents.items.sort { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date < $1.date }
        return contents
    }

    // Re-check the whole batch and the retained originals before moving a single file.
    static func validate(_ items: [DiskPhoto], keeping: [String: DiskPhoto], root: URL) throws {
        let ids = Set(items.map(\.id))
        let base = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard !ids.isEmpty, ids.count == items.count,
              Set(keeping.keys).isSubset(of: ids), keeping.values.allSatisfy({ !ids.contains($0.id) })
        else { throw DesktopError.changed }
        for file in items {
            guard file.url.resolvingSymlinksInPath().pathComponents.starts(with: base),
                  let current = DiskPhoto.read(file.url), current.id == file.id, current.writable
            else { throw DesktopError.changed }
            if let saved = keeping[file.id] {
                guard try saved.digest() == file.digest() else { throw DesktopError.changed }
            }
        }
    }

    static func trash(_ items: [DiskPhoto], keeping: [String: DiskPhoto], root: URL,
                      survivors: [DiskPhoto] = []) throws {
        try validate(items, keeping: keeping, root: root)
        guard Set(items.map(\.id)).isDisjoint(with: survivors.map(\.id)),
              survivors.allSatisfy({ $0.unchanged() }) else { throw DesktopError.changed }
        for file in items {
            guard file.unchanged(), keeping[file.id]?.unchanged() != false else { throw DesktopError.changed }
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
        }
    }
}

actor FolderAnalyzer {
    let index: AnalysisIndex?
    init(key: String) {
        index = AnalysisIndex(folder: URL.cachesDirectory.appending(path: "LVLY/Folders/\(key)"))
    }

    func analyze(_ items: [DiskPhoto], favorites: Set<String>, corrections: [String: CaptureDate] = [:],
                 update: @escaping @MainActor (Int, Ranking?) -> Void) async -> Ranking {
        let photos = items.filter { !$0.movie && !$0.screenshot }
        // A cached visual score is reusable after correcting a camera clock.
        // Unknown times must never manufacture bursts of similar shots.
        var clocks = [String: Date]()
        for file in photos {
            let date = corrections[file.id] ?? file.detected
            if date.hasClock { clocks[file.id] = date.value }
        }
        let revision = "1-\(ProcessInfo.processInfo.operatingSystemVersionString)"
        func key(_ photo: DiskPhoto) -> String { "\(revision)|\(photo.id)|\(favorites.contains(photo.id))" }
        var known = [String: Assessment]()
        index?.restore(keeping: Set(photos.map(key)), reading: true) { _, value, _ in known[value.id] = value }
        var values = Array(known.values)
        let pending = photos.reversed().filter { known[$0.id] == nil }
        var next = 60
        for start in stride(from: 0, to: pending.count, by: 3) {
            guard !Task.isCancelled else { return Ranking() }
            let batch = pending[start..<min(start + 3, pending.count)]
            let results = await withTaskGroup(of: (DiskPhoto, Assessment?).self) { group in
                for file in batch {
                    let liked = favorites.contains(file.id)
                    group.addTask { (file, autoreleasepool { file.assessment(liked: liked) }) }
                }
                var results: [(DiskPhoto, Assessment)] = []
                for await (file, result) in group { if let result { results.append((file, result)) } }
                return results
            }
            index?.batch { for (file, value) in results { index?.store(value, key: key(file)) } }
            values.append(contentsOf: results.map(\.1))
            let done = known.count + start + batch.count
            if done >= next {
                await update(done, Ranking(values, captureTimes: clocks))
                next *= 4
            } else if start.isMultiple(of: 30) { await update(done, nil) }
        }
        var output = Ranking(values, captureTimes: clocks)
        output.skipped = photos.count - values.count
        await update(photos.count, output)
        // Hash only equally sized files with the same thumbnail. A visual
        // resemblance alone must never qualify an item for exact-copy cleanup.
        let byID = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        for group in Dictionary(grouping: values, by: \.pixels).values where group.count > 1 {
            let peers = Dictionary(grouping: group.compactMap { byID[$0.id] }, by: \.bytes)
            for candidates in peers.values where candidates.count > 1 {
                var copies = [Data: [DiskPhoto]]()
                for file in candidates {
                    if Task.isCancelled { return Ranking() }
                    if let hash = try? file.digest() { copies[hash, default: []].append(file) }
                }
                for matches in copies.values where matches.count > 1 {
                    output.duplicates.append(matches.sorted {
                        let lhs = favorites.contains($0.id), rhs = favorites.contains($1.id)
                        return lhs != rhs ? lhs : $0.url.path < $1.url.path
                    }.map(\.id))
                }
            }
        }
        output.duplicates.sort { $0[0] < $1[0] }
        return output
    }
}
