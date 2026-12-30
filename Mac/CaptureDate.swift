import AVFoundation
import Foundation
import ImageIO

/// The date used for ordering can be more precise than the information we
/// actually have. Never present the middle of a month/year as a known day.
struct CaptureDate: Equatable, Codable {
    enum Precision: Int, Codable, Comparable {
        case year, month, day, time
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }
    enum Source: String, Codable { case camera, filename, folder, filesystem, manual, photos }

    let value: Date
    let precision: Precision
    let source: Source
    var conflict: Int?
    var needsReview: Bool { source == .filesystem || conflict != nil }
    var hasClock: Bool { precision == .time && source != .filesystem }
    var year: Int { Self.calendar.component(.year, from: value) }
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        return calendar
    }()

    func label(upTo level: Precision = .time) -> String {
        let detail = min(level, precision)
        let text: String
        switch detail {
        case .year: text = String(year)
        case .month: text = value.formatted(.dateTime.month(.wide).year())
        case .day: text = value.formatted(date: .abbreviated, time: .omitted)
        case .time: text = value.formatted(date: .abbreviated, time: .shortened)
        }
        return source == .filesystem ? "≈ " + text : text
    }

    static func make(year: Int, month: Int? = nil, day: Int? = nil, clock: DateComponents? = nil,
                     source: Source = .manual) -> Self? {
        let calendar = Self.calendar
        let date = DateComponents(year: year, month: month ?? 7, day: day ?? (month == nil ? 1 : 15),
                                  hour: clock?.hour ?? 12, minute: clock?.minute ?? 0, second: clock?.second ?? 0)
        guard (1...9999).contains(year), let value = calendar.date(from: date),
              calendar.date(value, matchesComponents: date) else { return nil }
        return Self(value: value, precision: month == nil ? .year : day == nil ? .month : clock == nil ? .day : .time,
                    source: source)
    }

    // Distinguish a dated scan ("1995 Holiday 3") from IMG_1995 and serial numbers.
    private static let leadingYear = try! NSRegularExpression(
        pattern: #"^\s*((?:18|19|20)\d{2})(?=$|[ ._-]+[^\d ._-])"#)
    private static let datePattern = try! NSRegularExpression(
        pattern: #"(?<!\d)((?:18|19|20)\d{2})[-._: ]?(\d{2})[-._: ]?(\d{2})(?:[T _-]?(\d{2})[.:_-]?(\d{2})[.:_-]?(\d{2}))?(?!\d)"#)
    private static let yearPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\d])(?:18|19|20)\d{2}(?![\p{L}\d])"#)
    private static let monthPattern = try! NSRegularExpression(
        pattern: #"^((?:18|19|20)\d{2})[-._ ](\d{2})(?!\d)"#)

    private static func parts(_ text: String, pattern: NSRegularExpression) -> [Int]? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, range: range) else { return nil }
        return (1..<match.numberOfRanges).compactMap {
            guard let span = Range(match.range(at: $0), in: text) else { return nil }
            return Int(text[span])
        }
    }

    static func parse(_ text: String, source: Source) -> Self? {
        guard let p = parts(text, pattern: datePattern), p.count >= 3 else {
            guard source == .filename, let year = parts(text, pattern: leadingYear)?.first else { return nil }
            return make(year: year, source: source)
        }
        let time = p.count == 6 ? DateComponents(hour: p[3], minute: p[4], second: p[5]) : nil
        return make(year: p[0], month: p[1], day: p[2], clock: time, source: source)
    }

    static func folderDate(_ names: [String]) -> Self? {
        for name in names.reversed() {
            let range = NSRange(name.startIndex..., in: name)
            let years = yearPattern.matches(in: name, range: range)
            if years.count > 1 { return nil }
            if let date = parse(name, source: .folder) { return date }
            if let p = parts(name, pattern: monthPattern) {
                return make(year: p[0], month: p[1], source: .folder)
            }
            if let match = years.first, let span = Range(match.range, in: name),
               let year = Int(name[span]) {
                return make(year: year, source: .folder)
            }
        }
        return nil
    }

    static func needsYearCheck(_ name: String, cached: Self) -> Bool {
        guard cached.source != .filename, let year = parts(name, pattern: leadingYear)?.first else { return false }
        return cached.source == .filesystem || (cached.year != year && cached.conflict == nil)
    }

    static func resolve(camera: Self?, filename: Self?, folder: Self?, fallback: Self) -> Self {
        // A year-prefixed archival scan may have the scanner's much newer EXIF date.
        // Keep the conflict reviewable and never invent a capture time for these scans.
        let scan = filename?.precision == .year && filename?.year != camera?.year &&
            (folder == nil || folder?.year == filename?.year)
        var chosen = (scan ? filename : nil) ?? camera ?? filename ?? folder ?? fallback
        for other in [folder, filename, camera].compactMap({ $0 }) {
            let detail = min(chosen.precision, other.precision)
            let unit: Calendar.Component = detail == .year ? .year : detail == .month ? .month : .day
            if !calendar.isDate(chosen.value, equalTo: other.value, toGranularity: unit) {
                chosen.conflict = other.year
                break
            }
        }
        return chosen
    }

    static func metadata(_ file: DiskPhoto) async -> Self? {
        guard !Task.isCancelled, file.unchanged() else { return nil }
        if file.movie {
            let asset = AVURLAsset(url: file.url)
            guard let metadata = try? await asset.load(.creationDate) else { return nil }
            if let text = try? await metadata.load(.stringValue), let parsed = parse(text, source: .camera) {
                return parsed
            }
            guard let value = try? await metadata.load(.dateValue) else { return nil }
            return Self(value: value, precision: .time, source: .camera)
        }
        return autoreleasepool {
            guard let image = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
                  let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
            return parse(original, source: .camera)
        }
    }
}

/// Disposable metadata cache and durable user choices live in different directories.
struct DateStore {
    let url: URL
    func read() throws -> [String: CaptureDate] {
        do { return try PropertyListDecoder().decode([String: CaptureDate].self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return [:] }
    }

    func write(_ dates: [String: CaptureDate]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(dates).write(to: url, options: .atomic)
    }
}

extension FolderContents {
    /// Resolve file headers away from the main thread with bounded concurrency.
    /// The cache key includes the file's path, identity, byte count and mtime.
    static func resolveDates(_ files: [DiskPhoto], root: URL,
                             initial: @MainActor ([DiskPhoto], Int) -> Void,
                             progress: @MainActor (Int) -> Void) async throws -> [DiskPhoto] {
        let store = DateStore(url: URL.cachesDirectory.appending(path: "LVLY/Folders/\(DiskPhoto.key(root.standardizedFileURL.path))/capture-v1.plist"))
        let cached = (try? store.read()) ?? [:]
        var folders = [URL: CaptureDate?]()
        var dates = [String: CaptureDate]()
        var pending = [Int]()
        var result = files
        for (i, file) in files.enumerated() {
            try Task.checkCancellation()
            let name = file.url.deletingPathExtension().lastPathComponent
            if let known = cached[file.id], !CaptureDate.needsYearCheck(name, cached: known) {
                result[i].detected = known
                dates[file.id] = known
            } else {
                let parent = file.url.deletingLastPathComponent()
                if folders[parent] == nil {
                    let names = Array(parent.pathComponents.dropFirst(max(0, root.pathComponents.count - 1)))
                    folders[parent] = .some(CaptureDate.folderDate(names))
                }
                let filename = CaptureDate.parse(name, source: .filename)
                result[i].detected = .resolve(camera: nil, filename: filename, folder: folders[parent] ?? nil, fallback: file.detected)
                pending.append(i)
            }
        }
        if pending.count > 100 {
            // Show the filename/folder timeline while reading missing EXIF and video headers.
            await initial(result.sorted { $0.date < $1.date }, pending.count)
        }
        for start in stride(from: 0, to: pending.count, by: 6) {
            try Task.checkCancellation()
            if start > 0 && start.isMultiple(of: 120) { await progress(start) }
            await withTaskGroup(of: (Int, CaptureDate?).self) { group in
                for i in pending[start..<min(start + 6, pending.count)] {
                    group.addTask { (i, await CaptureDate.metadata(files[i])) }
                }
                for await (i, camera) in group {
                    let file = result[i]
                    if let camera {
                        let folder = folders[file.url.deletingLastPathComponent()] ?? nil
                        let filename = file.detected.source == .filename ? file.detected : nil
                        result[i].detected = .resolve(camera: camera, filename: filename, folder: folder, fallback: file.detected)
                    }
                    dates[file.id] = result[i].detected
                }
            }
        }
        try Task.checkCancellation()
        if !pending.isEmpty || dates.count != cached.count { try? store.write(dates) }
        return result.sorted { $0.date < $1.date }
    }
}
