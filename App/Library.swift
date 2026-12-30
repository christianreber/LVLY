import Photos
#if os(iOS)
import PhotosUI
#endif
import SwiftUI

enum Images {
    static let manager = PHCachingImageManager()
    static func load(_ asset: PHAsset, size: Int, qos: DispatchQoS.QoSClass = .userInitiated) async -> PlatformPhoto?
    {
        // A synchronous PhotoKit request on a worker queue gives exactly one completion.
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { result in
            DispatchQueue.global(qos: qos).async {
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = false
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .fast
                options.isSynchronous = true
                var image: PlatformPhoto?
                let target = size == 0 ? PHImageManagerMaximumSize : CGSize(width: size, height: size)
                manager.requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options)
                {
                    value, _ in image = value
                }
                result.resume(returning: image)
            }
        }
    }
}

#if os(iOS)
struct Photo: View {
    let asset: PHAsset
    var size = 380
    var fit = false
    @State private var bitmap: UIImage?
    @State private var missing = false
    var body: some View {
        GeometryReader { geo in
            ZStack {
                fit ? PhotoStyle.canvas : Color(white: 0.095)
                if let bitmap {
                    Image(uiImage: bitmap).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
                } else if missing {
                    Image(systemName: "icloud.slash").foregroundStyle(.secondary)
                        .accessibilityLabel(L10n.unavailable)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped().contentShape(Rectangle())
        }
        .task(id: asset.localIdentifier + String(size)) {
            missing = false
            bitmap = nil
            let image = await Images.load(asset, size: size)
            if !Task.isCancelled {
                bitmap = image
                missing = image == nil
            }
        }
    }
}

#endif

extension PHAsset {
    var canDelete: Bool { canPerform(.delete) }
}

struct Review: Identifiable {
    let id = UUID()
    let title: String
    var assets: [PHAsset]
    var revision = UUID()
    enum Kind {
        case selection, screenshots, duplicates, quality, kept

        var startsAtNewest: Bool { self == .selection || self == .screenshots }
        var canKeep: Bool { self == .screenshots || self == .duplicates || self == .quality }
        var canRemove: Bool { self != .kept }
    }
    let kind: Kind
    var reasons: [String: String] = [:]
    var originals: [String: PHAsset] = [:]
}

final class Changes: NSObject, PHPhotoLibraryChangeObserver {
    var onChange: (PHChange) -> Void = { _ in }
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { self.onChange(changeInstance) }
    }
}

@MainActor @Observable final class Library {
    var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var assets: [PHAsset] = []
    private(set) var version = UUID()
    private(set) var imageIndices: [Int] = []
    private(set) var videoCount = 0
    private(set) var analysisCount = 0
    private var byID: [String: PHAsset] = [:]
    private(set) var ranking = Ranking()
    private(set) var suggestions = CleanupSuggestions()
    var cleanupCount: Int { suggestions.count }
    private var screenshotIDs: [String] = []
    private(set) var keptAssets: [PHAsset] = []
    private var kept: Set<String> = []
    private let store: KeepStore? = {
        #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-DemoCaptures") || args.contains("-EphemeralReview") { return nil }
        #endif
        return KeepStore()
    }()
    private var decisionsLoaded = false

    // Only recalculate on snapshot changes, never during scrolling or thumbnail loads.
    private func updateSuggestions() {
        suggestions = CleanupSuggestions(
            ranking: ranking, screenshots: screenshotIDs, kept: kept,
            canDelete: { byID[$0]?.canDelete == true })
    }

    private func loadKept() {
        do {
            kept = try store?.read() ?? []
            decisionsLoaded = true
        } catch {
            decisionsLoaded = false
            message = L10n.keepError
        }
    }

    @discardableResult
    private func saveKept(_ ids: Set<String>) -> Bool {
        guard decisionsLoaded else { message = L10n.keepError; return false }
        do {
            try store?.write(ids)
            kept = ids
            return true
        } catch {
            message = L10n.keepError
            return false
        }
    }

    @discardableResult
    func keep(_ items: [PHAsset], restore: Bool = false) -> Bool {
        guard !saving, !items.isEmpty else { return false }
        let ids = Set(items.map(\.localIdentifier))
        guard ids.allSatisfy({ byID[$0] != nil }) else { message = L10n.changed; return false }
        guard saveKept(restore ? kept.subtracting(ids) : kept.union(ids)) else { return false }
        keptAssets = assets.filter { kept.contains($0.localIdentifier) }
        updateSuggestions()
        finishReviewItems(ids, in: review?.id)
        return true
    }

    // PhotoKit may deliver its change notification before or after the completion.
    // Trim only the still-open session, using its latest order and remaining items.
    private func finishReviewItems(_ ids: Set<String>, in session: UUID?) {
        guard var grid = review, grid.id == session else { return }
        let count = grid.assets.count
        grid.assets.removeAll { ids.contains($0.localIdentifier) }
        guard grid.assets.count != count else { return }
        for id in ids {
            grid.reasons.removeValue(forKey: id)
            grid.originals.removeValue(forKey: id)
        }
        grid.revision = UUID()
        review = grid.assets.isEmpty ? nil : grid
    }

    // Preserve the open grid's scope. New photos must never silently become part
    // of a selection. Only read-only items are locked, irrespective of favorites.
    private func refreshReview() {
        guard var grid = review else { return }
        grid.assets = grid.assets.compactMap { old in
            guard let item = byID[old.localIdentifier] else { return nil }
            if (grid.kind == .quality || grid.kind == .duplicates) && item.modificationDate != old.modificationDate { return nil }
            if grid.kind.canKeep && (!item.canDelete || kept.contains(old.localIdentifier)) { return nil }
            if grid.kind == .duplicates {
                guard let original = grid.originals[old.localIdentifier],
                    let current = byID[original.localIdentifier],
                    current.modificationDate == original.modificationDate
                else { return nil }
            }
            return item
        }
        grid.revision = UUID()
        review = grid.assets.isEmpty ? nil : grid
    }

    var progress = 0
    var duplicateProgress: (done: Int, total: Int)?
    var running = false
    var message: String?
    var review: Review?
    var saving = false
    // The heart itself provides feedback. Keep the write lock without
    // flashing either the viewer or the grid's blocking overlay.
    var showsSavingProgress: Bool { saving && pendingFavorite == nil }
    var authorized: Bool { authorization == .authorized || authorization == .limited }
    private var fetch: PHFetchResult<PHAsset>?
    private let analyzer = Analyzer()
    private let observer = Changes()
    private var scan: Task<Void, Never>?
    private var generation = UUID()
    init() {
        observer.onChange = { [weak self] change in
            guard let self else { return }
            if self.authorization == PHPhotoLibrary.authorizationStatus(for: .readWrite), let fetch = self.fetch {
                guard let delta = change.changeDetails(for: fetch) else { return }
                #if os(macOS)
                if self.applyFavoriteChanges(change, delta) { return }
                #endif
            }
            self.reload()
        }
        PHPhotoLibrary.shared().register(observer)
    }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(observer) }
    func authorize() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        reload()
    }
    #if os(macOS)
    @ObservationIgnored var onFavoriteChanges: (([PHAsset]) -> Void)?
    @ObservationIgnored private var recentScores: [Assessment] = []
    @ObservationIgnored private var favoriteOverrides = [String: Bool]()
    @ObservationIgnored private var rerank: Task<Void, Never>?

    // Only skip a snapshot for verified, position-preserving favorite changes.
    // Inserts, removals, permission and content changes still use the full validation path.
    private func applyFavoriteChanges(_ change: PHChange, _ delta: PHFetchResultChangeDetails<PHAsset>) -> Bool {
        guard version == generation, delta.hasIncrementalChanges, !delta.hasMoves,
              delta.insertedIndexes?.isEmpty != false, delta.removedIndexes?.isEmpty != false,
              let indexes = delta.changedIndexes, !indexes.isEmpty, indexes.count <= 64,
              delta.fetchResultAfterChanges.count == assets.count else { return false }
        var changes = [(Int, PHAsset)]()
        for index in indexes {
            guard assets.indices.contains(index) else { return false }
            let old = assets[index], new = delta.fetchResultAfterChanges.object(at: index)
            guard old.localIdentifier == new.localIdentifier, old.isFavorite != new.isFavorite,
                  old.creationDate == new.creationDate, old.mediaSubtypes == new.mediaSubtypes,
                  change.changeDetails(for: old)?.assetContentChanged == false else { return false }
            changes.append((index, new))
        }
        fetch = delta.fetchResultAfterChanges
        for (index, asset) in changes {
            let id = asset.localIdentifier
            assets[index] = asset
            byID[id] = asset
            if let i = keptAssets.firstIndex(where: { $0.localIdentifier == id }) { keptAssets[i] = asset }
            favoriteOverrides[id] = asset.isFavorite
        }
        refreshReview()
        onFavoriteChanges?(changes.map { $0.1 })
        if !running { refreshScores() }
        return true
    }

    private func refreshScores() {
        guard !favoriteOverrides.isEmpty, !recentScores.isEmpty else { return }
        rerank?.cancel()
        let overrides = favoriteOverrides, scores = recentScores
        rerank = Task {
            let result = await analyzer.updatingFavorites(scores, overrides)
            guard !Task.isCancelled else { return }
            recentScores = result.0
            favoriteOverrides.removeAll()
            var next = result.1
            next.duplicates = ranking.duplicates
            next.skipped = ranking.skipped
            ranking = next
            updateSuggestions()
        }
    }

    func stopScanning() {
        rerank?.cancel()
        scan?.cancel()
        PHPhotoLibrary.shared().unregisterChangeObserver(observer)
    }
    #endif
    func prioritizeViewer(_ open: Bool) {
        Task { await analyzer.prioritizeViewer(open) }
    }
    #if os(iOS)
    func chooseMore() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
            let controller = scene.keyWindow?.rootViewController
        else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }
    #endif
    func get(_ ids: [String]) -> [PHAsset] {
        ids.compactMap { byID[$0] }
    }
    func reload() {
        #if os(macOS)
        rerank?.cancel()
        recentScores = []
        favoriteOverrides.removeAll()
        #endif
        scan?.cancel()
        duplicateProgress = nil
        generation = UUID()
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorized else {
            fetch = nil
            assets = []
            byID = [:]
            screenshotIDs = []
            imageIndices = []
            videoCount = 0
            analysisCount = 0
            suggestions = CleanupSuggestions()
            keptAssets = []
            kept.removeAll()
            decisionsLoaded = false
            if authorization == .denied || authorization == .restricted {
                try? store?.write([])
            }
            ranking = Ranking()
            running = false
            review = nil
            Task { await analyzer.clear() }
            return
        }
        let token = generation
        running = true
        progress = 0
        scan = Task(priority: .utility) {
            // Fetch metadata only. The grid requests pixels for its own viewport.
            let snapshot = await Task.detached(priority: .userInitiated) {
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
                options.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
                let result = PHAsset.fetchAssets(with: options)
                var all = result.objects(at: IndexSet(integersIn: 0..<result.count))
                #if DEBUG && targetEnvironment(simulator)
                    // Marketing captures must never include unrelated photos, even on a reused simulator.
                    if ProcessInfo.processInfo.arguments.contains("-DemoCaptures") {
                        all = all.compactMap { asset -> (String, PHAsset)? in
                            guard let name = PHAssetResource.assetResources(for: asset).first?.originalFilename,
                                name.hasPrefix("LVLYdemo-") else { return nil }
                            return (name, asset)
                        }.sorted { $0.0 < $1.0 }.map { $0.1 }
                    }
                #endif
                let ids = Dictionary(uniqueKeysWithValues: all.map { ($0.localIdentifier, $0) })
                let photos = all.filter {
                    $0.mediaType == .image && !$0.mediaSubtypes.contains(.photoScreenshot)
                }
                let shots = all.filter { $0.mediaSubtypes.contains(.photoScreenshot) }
                let images = all.indices.filter { all[$0].mediaType == .image }
                return (all, ids, photos, images, shots, result)
            }.value
            guard !Task.isCancelled, token == generation else { return }
            fetch = snapshot.5
            assets = snapshot.0
            let previous = byID
            byID = snapshot.1
            let photos = snapshot.2
            imageIndices = snapshot.3
            videoCount = snapshot.0.count - imageIndices.count
            screenshotIDs = snapshot.4.map(\.localIdentifier)
            if !decisionsLoaded { loadKept() }
            // Limited access does not imply that inaccessible photos were deleted.
            if authorization == .authorized && decisionsLoaded && !kept.isSubset(of: byID.keys) {
                saveKept(kept.intersection(byID.keys))
            }
            keptAssets = assets.filter { kept.contains($0.localIdentifier) }
            refreshReview()
            version = token
            analysisCount = photos.count
            // Keep existing results accessible during a rescan after a Photos change.
            func unchanged(_ id: String) -> Bool {
                guard let old = previous[id], let current = snapshot.1[id] else { return false }
                return old.modificationDate == current.modificationDate
            }
            ranking.groups.removeAll { !$0.allSatisfy(unchanged) }
            ranking.duplicates.removeAll { !$0.allSatisfy(unchanged) }
            ranking.soft = ranking.soft.filter { byID[$0]?.isFavorite == false }
            if photos.isEmpty { ranking = Ranking() }
            ranking.review = ranking.review.filter { unchanged($0) && byID[$0]?.isFavorite == false }
            updateSuggestions()
            let work = await analyzer.prepare(photos)
            guard !Task.isCancelled, token == generation else { return }
            var values = work.known
            progress = values.count
            var processed = 0
            var nextReport = 60
            repeat {
                guard !Task.isCancelled else { return }
                if processed < work.pending.count {
                    let end = min(processed + 30, work.pending.count)
                    let batch = await analyzer.assess(Array(work.pending[processed..<end]))
                    guard !Task.isCancelled, token == generation else { return }
                    values.append(contentsOf: batch)
                    processed = end
                    progress = work.known.count + processed
                }
                if processed >= nextReport || processed == work.pending.count {
                    var output = await analyzer.rank(values)
                    guard !Task.isCancelled, token == generation else { return }
                    output.skipped = progress - values.count
                    ranking = output
                    updateSuggestions()
                    nextReport *= 4
                }
            } while processed < work.pending.count
            // Publish all review and similarity suggestions before reading any original.
            let matches = await analyzer.duplicates(values, assets: snapshot.1) { done, total in
                await self.reportCopies(token: token, done: done, total: total)
            }
            guard !Task.isCancelled, token == generation else { return }
            ranking.duplicates = matches
            #if os(macOS)
            recentScores = values
            refreshScores()
            #endif
            updateSuggestions()
            duplicateProgress = nil
            running = false
        }
    }

    private func reportCopies(token: UUID, done: Int, total: Int) {
        guard token == generation else { return }
        duplicateProgress = (done, total)
    }

    // PHAsset uses identifier equality even when isFavorite changes. Publish
    // a separate value to SwiftUI while PhotoKit commits or cancels the edit.
    private var pendingFavorite: (id: String, value: Bool)?

    func isFavorite(_ asset: PHAsset) -> Bool {
        let id = asset.localIdentifier
        if let pendingFavorite, pendingFavorite.id == id { return pendingFavorite.value }
        return (byID[id] ?? asset).isFavorite
    }

    func toggleFavorite(_ asset: PHAsset) async {
        let id = asset.localIdentifier
        guard !saving, let current = byID[id], current.canPerform(.properties) else { return }
        let value = !current.isFavorite
        pendingFavorite = (id, value)
        defer { pendingFavorite = nil }
        guard await change({ PHAssetChangeRequest(for: current).isFavorite = value }) else { return }
        // The change observer may lag behind the completion handler. Do not
        // wait for a scan of the entire library to make the next tap correct.
        if byID[id]?.isFavorite != value, authorized {
            let item = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
            if let item { byID[id] = item }
            if item?.isFavorite != value { message = L10n.changed }
        }
    }

    @discardableResult
    func change(_ update: @escaping () -> Void) async -> Bool {
        guard !saving else { return false }
        saving = true
        defer { saving = false }
        do {
            try await PHPhotoLibrary.shared().performChanges(update)
            return true
        } catch {
            // PhotoKit already presented a confirmation. Cancel leaves the selection intact.
            let nsError = error as NSError
            if nsError.code != NSUserCancelledError && !(error is CancellationError) {
                message = error.localizedDescription
            }
            return false
        }
    }

    func createAlbum(_ items: [PHAsset], title: String) async {
        guard !items.isEmpty else { return }
        let created = await change {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            request.addAssets(items as NSArray)
        }
        if created {
            message = L10n.albumSaved(title)
        }
    }

    @discardableResult
    func delete(
        _ items: [PHAsset], preserving keepers: [PHAsset] = [], in source: Review? = nil
    ) async -> Bool {
        guard !saving, !items.isEmpty else { return false }
        let ids = Set(items.map(\.localIdentifier))
        // A copy is only disposable while the original shown at review time
        // still exists unchanged. Also validate every chosen survivor in a series.
        var required: [String: PHAsset] = [:]
        for keeper in keepers { required[keeper.localIdentifier] = keeper }
        if let source, !source.kind.canRemove || source.id != review?.id || source.revision != review?.revision {
            message = L10n.changed
            return false
        }
        if let grid = source, grid.kind == .duplicates {
            for id in ids {
                guard let original = grid.originals[id] else { message = L10n.changed; return false }
                required[original.localIdentifier] = original
            }
        }
        let allIDs = ids.union(required.keys)
        let result = PHAsset.fetchAssets(withLocalIdentifiers: Array(allIDs), options: nil)
        let fetched = result.objects(at: IndexSet(integersIn: 0..<result.count))
        let fresh = Dictionary(uniqueKeysWithValues: fetched.map { ($0.localIdentifier, $0) })
        let requested = Dictionary(items.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        guard DeletionCheck.permits(
            targets: items.map(\.localIdentifier), survivors: Set(required.keys),
            unchanged: { id in
                guard let original = required[id] ?? requested[id], let current = fresh[id] else { return false }
                return current.modificationDate == original.modificationDate && current.isFavorite == original.isFavorite
            }, canDelete: { fresh[$0]?.canDelete == true })
        else {
            message = L10n.changed
            return false
        }
        let targets = fetched.filter { ids.contains($0.localIdentifier) }
        guard await change({ PHAssetChangeRequest.deleteAssets(targets as NSArray) }) else { return false }
        finishReviewItems(ids, in: source?.id)
        screenshotIDs.removeAll { ids.contains($0) }
        ranking.groups.removeAll { !ids.isDisjoint(with: $0) }
        ranking.duplicates.removeAll { !ids.isDisjoint(with: $0) }
        ranking.soft.removeAll { ids.contains($0) }
        ranking.review.removeAll { ids.contains($0) }
        for id in ids { ranking.reasons.removeValue(forKey: id) }
        if !keepers.isEmpty {
            // Record the choice only after iOS confirms deletion of the alternatives.
            if !keep(keepers) { updateSuggestions() }
        } else {
            updateSuggestions()
        }
        // The PhotoKit observer refreshes the timeline once the library has changed.
        return true
    }
}
