import AppKit
import AVFoundation
import Photos
import SwiftUI

func mac(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: nil, table: "Desktop")
}

enum SectionID: CaseIterable, Identifiable {
    case library, favorites, videos, best, copies, screenshots, review, dates, kept
    var id: Self { self }

    var title: String {
        switch self {
        case .library: L10n.library
        case .favorites: mac("favorites")
        case .videos: mac("videos")
        case .best: mac("best")
        case .copies: L10n.copies
        case .screenshots: L10n.screenshots
        case .review: L10n.review
        case .dates: mac("reviewDates")
        case .kept: L10n.kept
        }
    }

    var icon: String {
        switch self {
        case .library: "square.grid.2x2"
        case .favorites: "heart"
        case .videos: "video"
        case .best: "sparkles"
        case .copies: "square.on.square"
        case .screenshots: "viewfinder"
        case .review: "wand.and.stars"
        case .dates: "calendar.badge.exclamationmark"
        case .kept: "checkmark.circle"
        }
    }
}

struct MacMedia: Identifiable {
    let asset: PHAsset?
    let file: DiskPhoto?
    let id: String
    let movie: Bool
    let detected: CaptureDate?
    var correction: CaptureDate?

    static func asset(_ item: PHAsset) -> Self {
        Self(asset: item, file: nil, id: item.localIdentifier, movie: item.mediaType == .video,
             detected: item.creationDate.map { CaptureDate(value: $0, precision: .time, source: .photos) })
    }

    static func disk(_ item: DiskPhoto) -> Self {
        Self(asset: nil, file: item, id: item.id, movie: item.movie, detected: item.detected)
    }

    var capture: CaptureDate? { correction ?? detected }
    var date: Date? { capture?.value }
    var title: String { file?.url.lastPathComponent ?? capture?.label() ?? (movie ? L10n.video : L10n.photo) }
    var removable: Bool { asset?.canDelete ?? file?.writable ?? false }

    var versionKey: String {
        "\(id):\(asset?.modificationDate?.timeIntervalSince1970 ?? 0)"
    }

    func displayImage() async -> NSImage? {
        if let asset { return await PhotoRequests.image(asset, for: .display) }
        return await image(edge: 3000)
    }

    func image(edge: Int) async -> NSImage? {
        if let asset { return await PhotoRequests.image(asset, for: edge == 0 ? .export : .thumbnail(edge)) }
        guard let file else { return nil }
        guard file.movie else { return autoreleasepool { file.image(edge: edge) } }
        guard !Task.isCancelled, file.unchanged() else { return nil }
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
        reader.appliesPreferredTrackTransform = true
        reader.maximumSize = CGSize(width: edge, height: edge)
        guard let frame = try? await reader.image(at: .zero) else { return nil }
        return NSImage(cgImage: frame.image)
    }

    func player() async -> AVPlayer? {
        if let asset { return await PhotoRequests.player(asset) }
        guard let file, file.unchanged() else { return nil }
        return AVPlayer(url: file.url)
    }
}

struct Removal: Identifiable {
    let id = UUID()
    let items: [MacMedia]
    let originals: [String: MacMedia]
    let keepers: [MacMedia]
    let source: UUID
}

@MainActor @Observable final class Catalog {
    private let dateStore: DateStore
    @ObservationIgnored private var dates = [String: CaptureDate]()
    @ObservationIgnored private var dateReadFailed = false
    @ObservationIgnored private weak var dateUndo: UndoManager?
    @ObservationIgnored weak var editUndo: UndoManager?
    private var reading: Task<Void, Never>?
    private(set) var resolvingDates = false
    private(set) var dateIssues = [String]()
    private(set) var years = [YearEntry]()
    var dateSelection: DateSelection?
    var visibleYear: String?

    init(dateStore: DateStore = DateStore(url: URL.applicationSupportDirectory.appending(path: "LVLY/dates.plist"))) {
        self.dateStore = dateStore
        do { dates = try dateStore.read() }
        catch { dateReadFailed = true; notice = error.localizedDescription }
    }

    var library: Library?
    private(set) var folder: FolderAccess?
    private var job: Task<Void, Never>?
    private var session = UUID()
    private var files = [DiskPhoto]()
    private var diskRank = Ranking()
    private var diskSuggestions = CleanupSuggestions()
    private var diskKept = Set<String>()
    private var diskFavorites = Set<String>()
    private var fileBusy = false
    private var fileProgress = 0
    private var fileTotal = 0
    private var omitted = 0
    private(set) var rows = [MacMedia]()
    private(set) var rowVersion = 0
    private(set) var positions = [String: Int]()
    var byID = [String: MacMedia]()
    var favoriteIDs = Set<String>()
    var videos = [String]()
    var section: SectionID = .library {
        didSet { if oldValue != section { resetSelection() } }
    }
    var cleanup = false {
        didSet { if !cleanup { lastComparison = nil } }
    }
    private(set) var lastComparison: [String]?
    var focusedID: String?
    var selecting = false
    var commandItem: MacMedia? {
        guard !saving, removal == nil, !editing, dateSelection == nil, !creatingAlbum, notice == nil, library?.message == nil,
              (!cleanup || inGroup), !selectingItems || inspecting != nil,
              let id = inspecting ?? focusedID, let item = byID[id],
              section == .library || visible.contains(where: { $0.id == id }) else { return nil }
        return item
    }
    var viewingPhoto: Bool { inspecting.flatMap { byID[$0] }?.movie == false }
    var showLatest = false
    var alternate: String?
    var selected = Set<String>()
    var selectingItems: Bool { selecting || !selected.isEmpty }

    func show(_ destination: SectionID) {
        cleanup = false
        section = destination
    }

    func finishSelecting() {
        selecting = false
        selected = []
    }

    func goBack() {
        guard !saving else { return }
        if editing { cancelEditing() }
        else if inspecting != nil { back() }
        else if selectingItems { finishSelecting() }
        else if cleanup { cleanup = false }
        else if section != .library {
            cleanup = canKeep || section == .dates
            section = .library
        }
    }

    func toggleSelection(_ id: String) {
        guard !inGroup, byID[id] != nil else { return }
        selecting = true
        selected.formSymmetricDifference([id])
    }

    var inspectionZoom = InspectionZoom()
    var inspecting: String? {
        didSet {
            if oldValue != inspecting && group == nil { inspectionZoom = InspectionZoom() }
        }
    }
    var group: [String]?
    @ObservationIgnored private var remainingSeries = ArraySlice<[String]>()
    var series = SeriesSelection()

    func keeps(_ item: MacMedia) -> Bool {
        series.keeps(item.id, removable: item.removable)
    }

    func toggleKeep(_ item: MacMedia) {
        guard !saving, removal == nil, item.removable, group?.contains(item.id) == true else { return }
        series.toggle(item.id)
    }

    func applySeries(deleteAll: Bool = false) {
        guard let group, !saving, removal == nil else { return }
        let shots = visible
        guard shots.map(\.id) == group else { notice = L10n.changed; return }
        let retained = shots.filter { deleteAll ? !$0.removable : keeps($0) }
        guard deleteAll || !retained.isEmpty else { return }
        if retained.count == shots.count {
            if !deleteAll { keep(shots) }
            return
        }
        let ids = Set(retained.map(\.id))
        requestRemoval(shots.filter { !ids.contains($0.id) }, preserving: retained)
    }

    var recipes = [String: Recipe]()
    var editing = false {
        didSet { if editing != oldValue { inspectionZoom = InspectionZoom() } }
    }
    var busy = false
    var notice: String?
    var removal: Removal?
    var creatingAlbum = false
    var album = ""
    var gridSize = 172.0
    static let minimumEdge = 22.0
    static let maximumEdge = 360.0
    var canZoomGrid: Bool { inspecting == nil && !cleanup && !rows.isEmpty && dateSelection == nil }
    func zoomGrid(inward: Bool) {
        gridSize = min(Self.maximumEdge, max(Self.minimumEdge, gridSize * (inward ? 1.35 : 1 / 1.35)))
    }
    var scrollTo: String?

    var saving: Bool { busy || library?.saving == true }
    var running: Bool { library?.running ?? (fileBusy || resolvingDates) }
    var progress: Int { library?.progress ?? fileProgress }
    var total: Int { library?.analysisCount ?? fileTotal }
    var skipped: Int { (library == nil ? omitted : 0) + ranking.skipped }
    var ranking: Ranking { library?.ranking ?? diskRank }
    var suggestions: CleanupSuggestions { library?.suggestions ?? diskSuggestions }
    var active: Bool { folder != nil || library != nil }
    var inGroup: Bool { group != nil }
    var canKeep: Bool { [.review, .screenshots, .copies, .kept].contains(section) || inGroup }

    var groups: [[String]] { suggestions.groups }
    var keptIDs: [String] {
        library?.keptAssets.map(\.localIdentifier) ?? files.compactMap { diskKept.contains($0.id) ? $0.id : nil }
    }
    func count(_ section: SectionID) -> Int {
        switch section {
        case .library: rows.count
        case .favorites: favoriteIDs.count
        case .videos: videos.count
        case .best: ranking.suggestions.count
        case .copies: suggestions.copies.count
        case .screenshots: suggestions.screenshots.count
        case .review: suggestions.review.count
        case .dates: dateIssues.count
        case .kept: library?.keptAssets.count ?? diskKept.count
        }
    }

    var visible: [MacMedia] {
        if let group { return group.compactMap { byID[$0] } }
        let ids: [String]
        switch section {
        case .library: return rows
        case .favorites: return rows.filter { favoriteIDs.contains($0.id) }
        case .videos: ids = videos
        case .best: ids = ranking.suggestions
        case .copies: ids = suggestions.copies
        case .screenshots: ids = suggestions.screenshots
        case .review: ids = suggestions.review
        case .dates: ids = dateIssues
        case .kept: ids = keptIDs
        }
        return ids.compactMap { byID[$0] }
    }

    func resetSelection() {
        focusedID = nil
        group = nil
        remainingSeries = []
        series = SeriesSelection()
        alternate = nil
        inspecting = nil
        editing = false
        showLatest = false
        finishSelecting()
        scrollTo = nil
    }

    func openSeries(_ ids: [String]) {
        let order = groups
        guard ids.count > 1, let index = order.firstIndex(of: ids), ids.allSatisfy({ byID[$0] != nil }) else {
            notice = L10n.changed
            return
        }
        // Keep the order the user saw, wrapping once when starting midway.
        remainingSeries = order.suffix(from: index + 1) + order.prefix(index)
        showSeries(ids)
    }

    private func showSeries(_ ids: [String]) {
        finishSelecting()
        inspectionZoom = InspectionZoom()
        group = ids
        lastComparison = ids
        series = SeriesSelection(bestShot: ids.first)
        alternate = ids[1]
        inspecting = ids[0]
        editing = false
    }

    private func advanceSeries(after completed: [String], remaining: ArraySlice<[String]>) {
        let live = groups
        let reviewed = Set(completed)
        func available(_ ids: [String]) -> Bool {
            ids.count > 1 && reviewed.isDisjoint(with: ids) && ids.allSatisfy { byID[$0] != nil }
        }
        remainingSeries = remaining
        while let ids = remainingSeries.popFirst() {
            if available(ids), live.contains(ids) {
                showSeries(ids)
                return
            }
        }
        // Analysis may have discovered new series during the comparison.
        if let next = live.first(where: available) { openSeries(next) }
        else if inGroup { back() }
    }

    func open(_ item: MacMedia, edit: Bool = false) {
        inspecting = item.id
        editing = edit && !item.movie
    }

    func rotate(_ item: MacMedia, _ turn: PhotoTurn) {
        guard !item.movie, byID[item.id]?.versionKey == item.versionKey, !saving else { return }
        var recipe = recipes[item.id] ?? Recipe()
        recipe.rotate(turn)
        recipes[item.id] = recipe.hasChanges ? recipe : nil
        if !editing {
            commit(item, recipe) { }
        }
    }

    func cancelEditing() {
        guard !saving else { return }
        if let inspecting { recipes[inspecting] = nil }
        editing = false
    }

    var hasDraft: Bool {
        editing && inspecting.flatMap { recipes[$0] }?.hasChanges == true
    }

    // Only explicit edits reach this path. Opening a photo or an AI suggestion
    // must never modify a file. Leave the draft visible if the write fails.
    func finishEditing(then completion: @escaping () -> Void = {}) {
        guard !saving else { return }
        let finish = { self.editing = false; completion() }
        if hasDraft, let id = inspecting, let item = byID[id], let recipe = recipes[id] {
            commit(item, recipe, then: finish)
        } else {
            cancelEditing()
            completion()
        }
    }

    private func commit(_ item: MacMedia, _ recipe: Recipe, then completion: @escaping () -> Void) {
        guard !saving, byID[item.id]?.versionKey == item.versionKey else { return }
        guard recipe.hasChanges else { completion(); return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if let file = item.file, let folder {
                    guard !dateReadFailed else { throw DesktopError.changed }
                    let edit = try await FolderEdit(file, root: folder.url, recipe: recipe)
                    // A synced folder can wait for a file provider. Keep coordination off the UI thread.
                    let updated = try await Task.detached { try edit.swap(file) }.value
                    try accept(updated, replacing: file, edit: edit)
                } else if let asset = item.asset, let library {
                    guard try await library.edit(asset, recipe: recipe) else {
                        if !editing { recipes[item.id] = nil }
                        return
                    }
                    PhotoRequests.clearPreviews()
                } else { throw DesktopError.changed }
                recipes[item.id] = nil
                completion()
            } catch {
                if !editing {
                    if error is EditFailure {
                        open(item, edit: true)
                    } else { recipes[item.id] = nil }
                }
                notice = error.localizedDescription
            }
        }
    }

    private func accept(_ replacement: DiskPhoto, replacing file: DiskPhoto, edit: FolderEdit) throws {
        guard let folder, let i = files.firstIndex(where: { $0.id == file.id }) else {
            _ = try edit.swap(replacement)
            throw DesktopError.changed
        }
        var updated = replacement
        updated.detected = files[i].detected
        let old = file.id, new = updated.id
        func mapID(_ id: String) -> String { id == old ? new : id }
        func moved(_ ids: Set<String>) -> Set<String> {
            ids.contains(old) ? ids.subtracting([old]).union([new]) : ids
        }
        let favorites = moved(diskFavorites), kept = moved(diskKept)
        var corrections = dates
        corrections[new] = corrections.removeValue(forKey: old)
        do {
            if favorites != diskFavorites { try folder.store("favorites").write(favorites) }
            if kept != diskKept { try folder.store("kept").write(kept) }
            if corrections != dates { try dateStore.write(corrections) }
        } catch {
            // A failed state migration must not turn a retry into a second edit.
            _ = try edit.swap(updated)
            if favorites != diskFavorites { try? folder.store("favorites").write(diskFavorites) }
            if kept != diskKept { try? folder.store("kept").write(diskKept) }
            throw error
        }
        dates = corrections
        diskFavorites = favorites
        diskKept = kept
        files[i] = updated
        selected = moved(selected)
        group = group?.map(mapID)
        series.marked = moved(series.marked)
        alternate = alternate.map(mapID)
        inspecting = inspecting.map(mapID)
        focusedID = focusedID.map(mapID)
        scrollTo = scrollTo.map(mapID)
        diskRank.duplicates.removeAll { $0.contains(old) }
        diskRank.groups.removeAll { $0.contains(old) }
        diskRank.soft.removeAll { $0 == old }
        diskRank.suggestions.removeAll { $0 == old }
        setRows(files.map(MacMedia.disk))
        recalculate()
        reanalyze()
        let current = updated
        editUndo?.registerUndo(withTarget: self) { model in
            guard !model.saving, !model.hasDraft else { return }
            do { try model.accept(edit.swap(current), replacing: current, edit: edit) }
            catch { model.notice = error.localizedDescription }
        }
        editUndo?.setActionName(mac("editPhoto"))
    }

    func back() {
        if editing { finishEditing(); return }
        if !inGroup { scrollTo = inspecting; focusedID = inspecting }
        group = nil
        remainingSeries = []
        series = SeriesSelection()
        alternate = nil
        inspecting = nil
        if !selected.isEmpty { selected.formIntersection(visible.map(\.id)) }
    }

    func position(_ id: String, in items: [MacMedia]) -> Int? {
        if section == .library && !inGroup { return positions[id] }
        return items.firstIndex { $0.id == id }
    }

    func neighbors(_ id: String) -> ArraySlice<MacMedia> {
        let items = visible
        guard let i = position(id, in: items) else { return [] }
        return items[max(0, i - 10)..<min(items.count, i + 11)]
    }

    func move(_ step: Int) {
        let items = visible
        guard let inspecting, let i = position(inspecting, in: items), items.indices.contains(i + step) else { return }
        choose(items[i + step])
    }

    func choose(_ item: MacMedia) {
        guard !saving, item.id != inspecting else { return }
        if hasDraft, let id = inspecting, let source = byID[id], let recipe = recipes[id] {
            commit(source, recipe) { self.navigate(to: item) }
        } else {
            navigate(to: item)
        }
    }

    private func navigate(to item: MacMedia) {
        guard byID[item.id] != nil else { return }
        if item.movie { editing = false }
        if inGroup, item.id != group?.first { alternate = item.id }
        inspecting = item.id
    }

    private func switchSource() {
        PhotoRequests.clearPreviews()
        reading?.cancel()
        resolvingDates = false
        dateUndo?.removeAllActions(withTarget: self)
        editUndo?.removeAllActions(withTarget: self)
        dateSelection = nil
        visibleYear = nil
        job?.cancel()
        library?.stopScanning()
        library = nil
        folder = nil
        session = UUID()
        section = .library
        cleanup = false
        resetSelection()
        recipes = [:]
        removal = nil
        diskRank = Ranking()
        diskSuggestions = CleanupSuggestions()
        diskKept = []
        diskFavorites = []
        fileBusy = false
        files = []
        omitted = 0
        setRows([])
    }

    private func setRows(_ input: [MacMedia]) {
        var items = input
        for i in items.indices { items[i].correction = dates[items[i].id] }
        if !dates.isEmpty || input.contains(where: { $0.correction != nil }) {
            items.sort { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        }
        years = YearEntry.index(items)
        dateIssues = resolvingDates ? [] : items.filter { $0.capture?.needsReview ?? true }.map(\.id)
        rows = items
        rowVersion &+= 1
        positions = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) })
        byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        videos = items.filter(\.movie).map(\.id)
        favoriteIDs = library == nil ? diskFavorites : Set(items.filter { $0.asset?.isFavorite == true }.map(\.id))
        selected.formIntersection(byID.keys)
        if let inspecting, byID[inspecting] == nil || group?.contains(where: { byID[$0] == nil }) == true {
            editing = false
            back()
        }
    }

    func editDates(_ items: [MacMedia]) {
        guard !items.isEmpty, !resolvingDates, !saving else { return }
        if dateReadFailed { notice = mac("dateReadError"); return }
        dateSelection = DateSelection(items: items.sorted { positions[$0.id, default: 0] < positions[$1.id, default: 0] })
    }

    @discardableResult
    func applyDates(_ changes: [String: CaptureDate?], undo: UndoManager?) -> Bool {
        guard !dateReadFailed, !changes.isEmpty, !resolvingDates, !saving,
              changes.keys.allSatisfy({ byID[$0] != nil }) else { notice = L10n.changed; return false }
        var next = dates
        var previous = [String: CaptureDate?]()
        for (id, value) in changes {
            previous.updateValue(dates[id], forKey: id)
            next[id] = value
        }
        do { try dateStore.write(next) }
        catch { notice = error.localizedDescription; return false }
        dateUndo = undo
        undo?.registerUndo(withTarget: self) { [weak undo] model in
            model.applyDates(previous, undo: undo)
        }
        undo?.setActionName(mac("adjustDate"))
        dates = next
        let anchor = rows.first(where: { changes.keys.contains($0.id) })?.id
        setRows(rows)
        if section == .dates {
            selected.formIntersection(dateIssues)
            if let inspecting, !dateIssues.contains(inspecting) { back() }
            if dateIssues.isEmpty { show(.library) }
        }
        if section == .library { scrollTo = anchor }
        if folder != nil { reanalyze() }
        return true
    }

    func photos() {
        guard !saving else { return }
        if hasDraft { finishEditing { Task { self.photos() } }; return }
        switchSource()
        let photos = Library()
        photos.onFavoriteChanges = { [weak self, weak photos] changes in
            guard let self, self.library === photos else { return }
            for asset in changes {
                let id = asset.localIdentifier
                guard let index = self.positions[id], self.rows.indices.contains(index), self.rows[index].id == id
                else { self.updatePhotos(); return }
                var item = MacMedia.asset(asset)
                item.correction = self.dates[id]
                self.rows[index] = item
                self.byID[id] = item
                if asset.isFavorite { self.favoriteIDs.insert(id) }
                else { self.favoriteIDs.remove(id) }
            }
        }
        library = photos
        Task {
            if photos.authorization == .notDetermined { await photos.authorize() }
            else { photos.reload() }
        }
    }

    func updatePhotos() {
        guard let library else { return }
        if library.authorization != .authorized { PhotoRequests.clearPreviews() }
        let source = inspecting.flatMap { byID[$0] }
        setRows(library.assets.map(MacMedia.asset))
        if !busy, let source, recipes[source.id] != nil, byID[source.id]?.versionKey != source.versionKey {
            // A new library revision must never inherit an older revision's draft.
            recipes[source.id] = nil
            notice = L10n.changed
        }
    }

    func chooseFolder() {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.prompt = mac("open")
        if dialog.runModal() == .OK, let url = dialog.url { scan(url) }
    }

    func refresh() {
        if let folder { scan(folder.url) } else { library?.reload() }
    }

    func scan(_ url: URL) {
        guard !saving else { return }
        if hasDraft { finishEditing { Task { self.scan(url) } }; return }
        let root = FolderAccess(url)
        switchSource()
        folder = root
        let token = session
        fileBusy = true
        fileProgress = 0
        fileTotal = 0
        resolvingDates = true
        reading = Task {
            defer { if token == session { resolvingDates = false } }
            do {
                let scan = Task.detached(priority: .userInitiated) { try FolderContents.scan(root.url) }
                let results = try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
                guard token == session, !Task.isCancelled else { return }
                let ids = Set(results.items.map(\.id))
                diskFavorites = try root.store("favorites").read().intersection(ids)
                diskKept = try root.store("kept").read().intersection(ids)
                omitted = results.skipped
                var displayed = false
                let resolved = try await FolderContents.resolveDates(results.items, root: root.url) { initial, total in
                    guard token == self.session, !Task.isCancelled else { return }
                    displayed = true
                    self.fileTotal = total
                    self.files = initial
                    self.setRows(initial.map(MacMedia.disk))
                } progress: { done in
                    if token == self.session { self.fileProgress = done }
                }
                guard token == session, !Task.isCancelled else { return }
                if displayed {
                    // A rotation during EXIF scanning changes the file ID. Ignore stale
                    // results and keep the replacement, even if it is still selected.
                    let resolvedIDs = Set(resolved.map(\.id))
                    let edited = files.filter { !resolvedIDs.contains($0.id) }
                    files = resolved.filter { byID[$0.id] != nil } + edited
                    if !edited.isEmpty { files.sort { $0.date < $1.date } }
                } else { files = resolved }
                fileProgress = 0
                resolvingDates = false
                setRows(files.map(MacMedia.disk))
                recalculate()
                reanalyze()
            } catch {
                if token == session { fileBusy = false; notice = error.localizedDescription }
            }
        }
    }

    private func recalculate() {
        diskSuggestions = CleanupSuggestions(ranking: diskRank,
            screenshots: files.filter(\.screenshot).map(\.id), kept: diskKept,
            canDelete: { byID[$0]?.removable == true })
    }

    private func analyze(_ root: FolderAccess, _ token: UUID) async {
        fileTotal = files.filter { !$0.movie && !$0.screenshot }.count
        let analyzer = FolderAnalyzer(key: root.key)
        let result = await analyzer.analyze(files, favorites: diskFavorites, corrections: dates) { [weak self] done, partial in
            guard let self, self.session == token, !Task.isCancelled else { return }
            self.fileProgress = done
            if let partial { self.diskRank = partial; self.recalculate() }
        }
        if token == session && !Task.isCancelled { diskRank = result; recalculate() }
    }

    private func reanalyze() {
        guard let folder, !resolvingDates else { return }
        job?.cancel()
        let token = session
        fileBusy = true
        job = Task {
            await analyze(folder, token)
            if !Task.isCancelled && token == session { fileBusy = false }
        }
    }

    func favorite(_ item: MacMedia) {
        if let asset = item.asset, let library {
            Task { await library.toggleFavorite(asset) }
        } else if let folder {
            let next = diskFavorites.symmetricDifference([item.id])
            do {
                try folder.store("favorites").write(next)
                diskFavorites = next
                favoriteIDs = next
                reanalyze()
            } catch { notice = L10n.keepError }
        }
    }

    func liked(_ item: MacMedia) -> Bool {
        if let asset = item.asset, let library { return library.isFavorite(asset) }
        return diskFavorites.contains(item.id)
    }

    // Capture neighbors before a Photos notification can remove the current item.
    private func neighbor(excluding removed: Set<String>) -> String? {
        guard !inGroup, let inspecting, removed.contains(inspecting) else { return nil }
        let items = visible
        guard let i = position(inspecting, in: items) else { return nil }
        return items.dropFirst(i + 1).first { !removed.contains($0.id) }?.id
            ?? items.prefix(i).last { !removed.contains($0.id) }?.id
    }

    private func continueViewing(_ nearby: String?) {
        editing = false
        if let nearby, let item = byID[nearby],
           section == .library || visible.contains(where: { $0.id == nearby }) {
            scrollTo = nil
            open(item)
        } else {
            if inspecting != nil { back() }
            scrollTo = nil
            focusedID = nil
        }
    }

    func keep(_ items: [MacMedia]) {
        guard !saving, removal == nil else { return }
        if let group, group != items.map(\.id) { notice = L10n.changed; return }
        let next = neighbor(excluding: Set(items.map(\.id)))
        guard recordKeep(items) else { return }
        if let group {
            advanceSeries(after: group, remaining: remainingSeries)
        } else if inspecting != nil {
            continueViewing(next)
        }
    }

    private func recordKeep(_ items: [MacMedia]) -> Bool {
        let ids = Set(items.map(\.id))
        let restore = section == .kept
        if let library {
            guard library.keep(items.compactMap(\.asset), restore: restore) else { return false }
        } else if let folder {
            let next = restore ? diskKept.subtracting(ids) : diskKept.union(ids)
            do { try folder.store("kept").write(next) } catch { notice = L10n.keepError; return false }
            diskKept = next
            recalculate()
        } else { return false }
        selected.subtract(ids)
        return true
    }

    func requestRemoval(_ items: [MacMedia], preserving keepers: [MacMedia] = []) {
        guard removal == nil, !items.isEmpty, !saving, section != .kept else { return }
        guard items.allSatisfy(\.removable) else { notice = L10n.protectedHint; return }
        var originals: [String: MacMedia] = [:]
        if section == .copies {
            for item in items {
                guard let retained = suggestions.originalForCopy[item.id], let original = byID[retained]
                else { notice = L10n.changed; return }
                originals[item.id] = original
            }
        }
        guard Set(keepers.map(\.id)).isDisjoint(with: items.map(\.id)) else { notice = L10n.changed; return }
        removal = Removal(items: items, originals: originals, keepers: keepers, source: session)
    }

    func remove(_ batch: Removal) {
        guard batch.source == session, !saving else { return }
        // A Photos notification or setRows can close the old comparison before deletion returns.
        let completed = group
        let remaining = remainingSeries
        let items = batch.items
        let ids = Set(items.map(\.id))
        let wasViewing = inspecting.map(ids.contains) == true
        let nearby = neighbor(excluding: ids)
        busy = true
        Task {
            defer { busy = false }
            if let library {
                let assets = items.compactMap(\.asset)
                let source = Review(title: section.title, assets: assets,
                    kind: batch.originals.isEmpty ? .selection : .duplicates, originals: batch.originals.compactMapValues(\.asset))
                library.review = source
                defer { library.review = nil }
                let survivors = batch.keepers.compactMap(\.asset)
                guard assets.count == items.count, survivors.count == batch.keepers.count else {
                    notice = L10n.changed
                    return
                }
                guard await library.delete(assets, preserving: survivors, in: source), batch.source == session else { return }
                setRows(rows.filter { !ids.contains($0.id) })
            } else if let folder {
                let targets = items.compactMap(\.file)
                let originals = batch.originals.compactMapValues(\.file)
                do {
                    try await Task.detached {
                        let survivors = batch.keepers.compactMap(\.file)
                        guard targets.count == items.count, survivors.count == batch.keepers.count else {
                            throw DesktopError.changed
                        }
                        try FolderContents.trash(targets, keeping: originals, root: folder.url, survivors: survivors)
                    }.value
                } catch {
                    notice = error.localizedDescription
                    // A failed Trash operation can leave the entire comparison intact.
                    // Only rescan if the selection is stale or some files already moved.
                    if completed != nil {
                        let intact = await Task.detached {
                            (items + batch.keepers).allSatisfy { $0.file?.unchanged() == true }
                        }.value
                        if intact { return }
                    }
                    busy = false
                    refresh()
                    return
                }
                guard batch.source == session else { return }
                files.removeAll { ids.contains($0.id) }
                diskKept.subtract(ids)
                diskFavorites.subtract(ids)
                diskRank.groups.removeAll { !ids.isDisjoint(with: $0) }
                setRows(files.map(MacMedia.disk))
                reanalyze()
                if batch.keepers.isEmpty { recalculate() }
                else if !recordKeep(batch.keepers) { recalculate(); return }
            } else { return }
            selected.subtract(ids)
            if let completed { advanceSeries(after: completed, remaining: remaining) }
            else if wasViewing { continueViewing(nearby) }
        }
    }

    func saveCopy(_ item: MacMedia, _ recipe: Recipe) {
        guard !saving else { return }
        var destination: URL?
        if let file = item.file {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.jpeg]
            panel.nameFieldStringValue = file.url.deletingPathExtension().lastPathComponent + " – LVLY.jpg"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard !FileManager.default.fileExists(atPath: url.path) else { notice = mac("newName"); return }
            destination = url
        }
        busy = true
        Task {
            defer { busy = false }
            guard let data = try? await PhotoOutput.copy(item, recipe: recipe)
            else { notice = mac("exportError"); return }
            if let library {
                guard await library.change({
                    let change = PHAssetCreationRequest.forAsset()
                    change.addResource(with: .photo, data: data, options: nil)
                    change.location = item.asset?.location
                    if item.capture?.precision == .time { change.creationDate = item.date }
                    else { change.creationDate = item.asset?.creationDate }
                }) else { return }
            } else if let destination {
                do { try data.write(to: destination, options: .withoutOverwriting) }
                catch { notice = error.localizedDescription; return }
            }
            recipes[item.id] = nil
            editing = false
            notice = L10n.saved
        }
    }
}
