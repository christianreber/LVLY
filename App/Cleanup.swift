import Foundation

// Rebuild the visible suggestions from the unmodified analysis. Restoring a kept
// item must work even when no new PhotoKit event or scan is forthcoming.
struct CleanupSuggestions {
    var screenshots: [String] = []
    var review: [String] = []
    var groups: [[String]] = []
    var copies: [String] = []
    var originalForCopy: [String: String] = [:]
    var count = 0

    init() {}

    init(ranking: Ranking, screenshots: [String], kept: Set<String>, canDelete: (String) -> Bool) {
        func eligible(_ id: String) -> Bool { !kept.contains(id) && canDelete(id) }
        self.screenshots = screenshots.filter(eligible)
        review = ranking.review.filter(eligible)
        groups = ranking.groups.compactMap { group in
            let pending = group.filter { !kept.contains($0) }
            return pending.count > 1 ? pending : nil
        }
        for group in ranking.duplicates {
            // Reserve the same original even when one of the copies is kept.
            // A read-only original already guarantees that one copy remains.
            guard let original = group.first(where: { !canDelete($0) }) ?? group.first else { continue }
            for id in group where id != original && eligible(id) {
                copies.append(id)
                originalForCopy[id] = original
            }
        }
        var pending = Set(self.screenshots)
        pending.formUnion(review)
        pending.formUnion(copies)
        for group in groups { pending.formUnion(group.dropFirst().filter(canDelete)) }
        count = pending.count
    }
}

// Keep the decision stable while the user browses or analysis progresses.
// Navigation never changes this set. Only an explicit menu action may delete all.
struct SeriesSelection {
    var marked = Set<String>()

    // Only the first photo in score order starts checked, even across different poses.
    init(bestShot: String? = nil) {
        if let bestShot { marked.insert(bestShot) }
    }

    mutating func toggle(_ id: String) {
        if !marked.insert(id).inserted { marked.remove(id) }
    }

    func keeps(_ id: String, removable: Bool) -> Bool { !removable || marked.contains(id) }
}

// One file of local PhotoKit identifiers, separate from the disposable analysis
// cache. A failed write never replaces the last known decision in the UI.
struct KeepStore {
    private let folder: URL
    private var file: URL { folder.appendingPathComponent("kept.plist") }

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("LVLY", isDirectory: true)) {
        self.folder = folder
    }

    func read() throws -> Set<String> {
        do {
            return try PropertyListDecoder().decode(Set<String>.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func write(_ ids: Set<String>) throws {
        if ids.isEmpty {
            do { try FileManager.default.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile {}
            return
        }
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        let data = try PropertyListEncoder().encode(ids)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }
}

// Validate both sides of a cleanup decision immediately before handing only
// the removal set to PhotoKit. Never silently narrow a destructive request.
enum DeletionCheck {
    static func permits(
        targets: [String], survivors: Set<String>, unchanged: (String) -> Bool, canDelete: (String) -> Bool
    ) -> Bool {
        guard !targets.isEmpty, Set(targets).count == targets.count,
            survivors.isDisjoint(with: targets), survivors.allSatisfy(unchanged)
        else { return false }
        return targets.allSatisfy { unchanged($0) && canDelete($0) }
    }
}
