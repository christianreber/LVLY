import Photos
import SwiftUI

struct Detail: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
    let start: PHAsset
    var compare = false
    var queue: [[String]] = []
    var startEditing = false
    var initialTurn: PhotoTurn?
    var showCorrection = false
    var imageIndices: [Int]?
    var sourceReview: Review?
    var reviewSelection: Binding<Set<String>>?
}

// A session keeps its order even when Photos sends changes and Vision ranks new images.
struct DetailSession: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var model
    let data: Detail
    @State private var next = 0
    @State private var active: Detail?
    @State private var reviewed: Set<String> = []

    var body: some View {
        let detail = active ?? data
        DetailView(data: detail, advance: advance)
            .id(detail.id)
            .disabled(model.saving)
            .overlay {
                if model.showsSavingProgress {
                    ProgressView().padding(20).background(.thinMaterial, in: Circle())
                }
            }
    }

    private func advance() {
        reviewed.formUnion((active ?? data).assets.map(\.localIdentifier))
        while next < data.queue.count {
            let ids = data.queue[next]
            next += 1
            guard reviewed.isDisjoint(with: ids), model.suggestions.groups.contains(ids) else { continue }
            let items = model.get(ids)
            if items.count > 1, let first = items.first {
                active = Detail(assets: items, start: first, compare: true)
                return
            }
        }
        // The analysis may have found more groups while the review was open.
        for ids in model.suggestions.groups where reviewed.isDisjoint(with: ids) {
            let items = model.get(ids)
            if items.count > 1, let first = items.first {
                active = Detail(assets: items, start: first, compare: true)
                return
            }
        }
        dismiss()
    }
}

struct DetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) var model
    let data: Detail
    @State private var index: Int
    @State private var other = 1
    @State private var series: SeriesSelection
    @State private var editing = false
    @State private var turn: PhotoTurn?
    let advance: () -> Void
    @State private var media = MediaActions()
    @State private var fill = false
    var current: PHAsset {
        let item = data.assets[index]
        return model.get([item.localIdentifier]).first ?? item
    }

    private var selection: Binding<Set<String>>? {
        guard let selection = data.reviewSelection, let source = data.sourceReview,
            let grid = model.review, grid.id == source.id, current.canDelete,
            grid.revision == source.revision || grid.assets.contains(where: { $0.localIdentifier == current.localIdentifier })
        else { return nil }
        return selection
    }

    init(data: Detail, advance: @escaping () -> Void) {
        self.data = data
        self.advance = advance
        _series = State(initialValue: SeriesSelection(bestShot: data.compare ? data.assets.first?.localIdentifier : nil))
        _editing = State(initialValue: data.startEditing)
        _turn = State(initialValue: data.initialTurn)
        _index = State(initialValue: data.assets.firstIndex(of: data.start) ?? 0)
    }
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 655
            if editing {
                Editor(
                    assets: data.assets, initial: index, series: data.compare, wide: wide,
                    showCorrection: data.showCorrection, imageIndices: data.imageIndices, turn: turn
                ) { selected in
                    if data.showCorrection {
                        dismiss()
                        return
                    }
                    choose(selected)
                    turn = nil
                    editing = false
                }
            } else if data.compare {
                comparison(wide: wide)
            } else {
                PhotoViewer(
                    assets: data.assets, index: $index, current: current, liked: model.isFavorite(current),
                    allowDeletion: data.sourceReview?.kind != .kept, reviewSelection: selection
                ) { command in
                    // A favorite edit may have refreshed the grid while this
                    // preview was open. Rebind only if the item is still in it.
                    var source = data.sourceReview
                    if command == .delete, let original = source, let grid = model.review,
                        original.id == grid.id, grid.revision != original.revision,
                        grid.assets.contains(where: { $0.localIdentifier == current.localIdentifier })
                    {
                        source = grid
                    }
                    media.perform(
                        command, current, in: model, sourceReview: source,
                        edit: { turn = $0; editing = true }, deleted: { dismiss() })
                }
            }
        }.background(PhotoStyle.canvas.ignoresSafeArea())
            .sheet(item: $media.sheet, onDismiss: media.cleanUp) {
                MediaSheetView(sheet: $0).environment(model)
            }
            .alert(
                "LVLY",
                isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })
            ) {
                Button(L10n.ok) { model.message = nil }
            } message: {
                Text(model.message ?? "")
            }
    }
    private func comparison(wide: Bool) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                RoundIcon(name: "chevron.left", label: L10n.back) { dismiss() }
                PhotoTitle(asset: current, isSeries: true, position: index + 1, count: data.assets.count)
                Spacer(minLength: 0)
                Button { editing = true } label: {
                    Label(L10n.filter, systemImage: "slider.horizontal.3")
                }.buttonStyle(PhotoPill(selected: true))
            }.padding(.horizontal, 19)
            if wide {
                HStack(spacing: 8) {
                    side(0)
                    side(other)
                }.padding(.horizontal, 10)
                HStack(spacing: 16) {
                    strip
                    choices.frame(maxWidth: 350)
                }.padding(.horizontal)
            } else {
                ZoomPhoto(
                    asset: current, fit: !fill, tap: { fill.toggle() },
                    page: { step in
                        if data.assets.indices.contains(index + step) { choose(index + step) }
                    }
                ).id(current.localIdentifier)
                .overlay(alignment: .topTrailing) { mark(index) }
                HStack(spacing: 6) {
                    ComparisonCaption(index: index, asset: current).id(current.localIdentifier)
                    Spacer()
                    if let date = current.creationDate {
                        Text(date.formatted(date: .omitted, time: .shortened))
                            .font(.footnote.monospacedDigit()).foregroundStyle(PhotoStyle.subtle)
                    }
                }.padding(.horizontal, 20)
                strip.padding(.horizontal, 20)
                choices.padding(.horizontal)
            }
        }.padding(.top, 6)
    }

    private func removable(_ asset: PHAsset) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ReadOnlySeries") { return false }
        #endif
        return asset.canDelete
    }

    private func mark(_ i: Int) -> some View {
        let asset = data.assets[i]
        let allowed = removable(asset)
        return SeriesMark(index: i, kept: series.keeps(asset.localIdentifier, removable: allowed), locked: !allowed) {
            series.toggle(asset.localIdentifier)
        }
    }

    private var choices: some View {
        let items = model.get(data.assets.map(\.localIdentifier))
        let removable = items.filter(removable)
        let changed = items.count != data.assets.count || !zip(items, data.assets).allSatisfy {
            $0.modificationDate == $1.modificationDate && $0.isFavorite == $1.isFavorite && $0.canDelete == $1.canDelete
        }
        let others = removable.filter { !series.marked.contains($0.localIdentifier) }
        let explanation = SeriesProtection.message(
            total: items.count, removable: removable.count, alternatives: others.count)
        return Group {
            if changed {
                Text(L10n.changed).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding()
            } else {
                decisions(items: items, others: others, removable: removable, explanation: explanation)
            }
        }
    }

    private func decisions(
        items: [PHAsset], others: [PHAsset], removable: [PHAsset], explanation: String?
    ) -> some View {
        VStack(spacing: 5) {
            if let explanation {
                Label(explanation, systemImage: "lock")
                    .font(.footnote).foregroundStyle(PhotoStyle.subtle)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("protectionReason")
            }
            if removable.contains(where: \.isFavorite) {
                Label(L10n.seriesFavorites, systemImage: "heart.fill")
                    .font(.footnote).foregroundStyle(PhotoStyle.subtle).multilineTextAlignment(.center)
            }
            SeriesActions(total: items.count, deleting: others.count, removable: removable.count,
                          keepAll: { if model.keep(items) { advance() } },
                          apply: { remove(others, from: items) },
                          deleteAll: { remove(removable, from: items) })
        }
    }

    private func remove(_ targets: [PHAsset], from items: [PHAsset]) {
        let ids = Set(targets.map(\.localIdentifier))
        let survivors = items.filter { !ids.contains($0.localIdentifier) }
        Task {
            if await model.delete(targets, preserving: survivors) { advance() }
        }
    }

    func choose(_ i: Int) {
        fill = false
        index = i
        if i > 0 { other = i }
    }
    func side(_ i: Int) -> some View {
        ZoomPhoto(asset: data.assets[i], identifier: "compare-\(i)", tap: { choose(i) })
            .id(data.assets[i].localIdentifier)
            .clipShape(RoundedRectangle(cornerRadius: 20)).contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                ComparisonCaption(index: i, asset: data.assets[i]).id(data.assets[i].localIdentifier)
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule()).padding(14)
            }.overlay(
                RoundedRectangle(cornerRadius: 20).strokeBorder(.white, lineWidth: index == i ? 2 : 0)
                    .allowsHitTesting(false)
            )
            .overlay(alignment: .topTrailing) { mark(i) }
            .accessibilityAddTraits(i == index ? .isSelected : [])
    }
    private var strip: some View {
        PhotoStrip(
            assets: data.assets, selected: index,
            size: CGSize(width: 70, height: 64),
            kept: series.marked,
            locked: Set(data.assets.filter { !removable($0) }.map(\.localIdentifier)),
            toggleKeep: { id in series.toggle(id) }, choose: choose
        )
        .frame(height: 64)
    }
}

enum SeriesProtection {
    static func message(total: Int, removable: Int, alternatives: Int) -> String? {
        if total == 0 { return L10n.gone }
        if removable == total { return nil }
        if removable == 0 { return L10n.allReadOnly }
        if alternatives == 0 { return L10n.onlySelected }
        return L10n.keepProtected
    }
}
