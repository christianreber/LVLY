import SwiftUI

struct SeriesComparison: View {
    let model: Catalog
    let current: MacMedia
    @FocusState private var focused: Bool

    var body: some View {
        let shots = model.visible
        VStack(spacing: 12) {
            HStack {
                ViewerTitle(model: model, item: current)
                Spacer()
                Button { model.editing = true } label: {
                    Label(L10n.filter, systemImage: "slider.horizontal.3")
                }.buttonStyle(GlassButton())
            }.padding(.leading, 80).padding(.trailing, 12).frame(height: 60)
            if let best = shots.first, let other = shots.first(where: { $0.id == model.alternate }),
               best.id != other.id, shots.count == model.group?.count {
                HStack(spacing: 10) {
                    side(best, index: 0)
                    side(other, index: shots.firstIndex { $0.id == other.id } ?? 1)
                }
                HStack(spacing: 24) {
                    Filmstrip(model: model, current: current.id).frame(maxWidth: .infinity)
                    choices(shots).frame(maxWidth: .infinity)
                }.padding(.vertical, 8)
            } else {
                ContentUnavailableView(L10n.changed, systemImage: "photo")
            }
        }
        .padding(12)
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(keys: [.space, .return, "\u{3}"], phases: .down) { key in
            guard key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
                  model.removal == nil, shots.count == model.group?.count else { return .ignored }
            // Input can arrive faster than SwiftUI refreshes the comparison panes.
            if key.key == .space {
                guard let id = model.inspecting, let shot = model.byID[id] else { return .ignored }
                model.toggleKeep(shot)
            } else {
                model.applySeries()
            }
            return .handled
        }
    }

    private func side(_ media: MacMedia, index: Int) -> some View {
        let selected = media.id == current.id
        return ComparisonPhoto(item: media, zoom: model.inspectionZoom, choose: { model.choose(media) }).id(media.versionKey)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(alignment: .bottomLeading) {
                ComparisonCaption(index: index, item: media).id(media.versionKey)
                    .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 9)
                    .floatingControls(in: Capsule()).padding(16)
            }
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white, lineWidth: selected ? 2 : 0)
                .allowsHitTesting(false))
            .overlay(alignment: .topTrailing) {
                SeriesMark(index: index, kept: model.keeps(media), locked: !media.removable) {
                    model.toggleKeep(media)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choices(_ shots: [MacMedia]) -> some View {
        let removable = shots.filter(\.removable)
        let others = removable.filter { !model.keeps($0) }
        let protected = removable.count != shots.count
        return VStack(spacing: 5) {
            if protected {
                Label(removable.isEmpty ? L10n.allReadOnly : L10n.keepProtected, systemImage: "lock")
                    .foregroundStyle(.secondary)
            }
            if removable.contains(where: model.liked) {
                Label(L10n.seriesFavorites, systemImage: "heart.fill").foregroundStyle(.secondary)
            }
            SeriesActions(total: shots.count, deleting: others.count, removable: removable.count,
                          keepAll: { model.keep(shots) }, apply: { model.applySeries() },
                          deleteAll: { model.applySeries(deleteAll: true) })
        }
    }
}

private struct ComparisonPhoto: View {
    let item: MacMedia
    let zoom: InspectionZoom
    let choose: () -> Void
    @State private var original: NSImage?
    @State private var attempt = 0
    @State private var preview: NSImage?
    @State private var unavailable = false

    var body: some View {
        ZStack {
            PhotoStyle.canvas
            if let image = original ?? preview {
                InspectPhoto(item: item, preview: image, zoom: zoom, tapped: choose)
            }
            if original == nil {
                LoadingStatus(item: item, failed: unavailable, hasPreview: preview != nil) { attempt += 1 }
            }
        }
        .clipped().contentShape(Rectangle()).accessibilityElement(children: .contain)
        .accessibilityLabel(item.title).accessibilityAddTraits(.isButton).accessibilityAction { choose() }
        .task(id: attempt) {
            unavailable = false
            preview = cachedPreview(item)
            let value = await item.displayImage()
            guard !Task.isCancelled else { return }
            original = value
            unavailable = value == nil
        }
    }
}
