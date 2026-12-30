import AppKit
import Photos
import SwiftUI

struct GlassButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.white)
            .padding(.horizontal, 16).frame(minHeight: 40)
            .contentShape(Capsule())
            .background { Capsule().fill(.clear).floatingControls(in: Capsule()) }
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.65 : 1)
    }
}

struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).contentShape(Circle()).floatingControls(in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

private struct Heading: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(detail).photoCaption().foregroundStyle(.white.opacity(0.75))
            Text(title).font(.system(size: 29, weight: .semibold)).tracking(-0.75)
        }.lineLimit(1).truncationMode(.middle).foregroundStyle(.white)
    }
}

private struct ScanStatus: View {
    let model: Catalog
    var body: some View {
        if model.running {
            let comparison = model.library?.duplicateProgress
            let done = comparison?.done ?? model.progress
            let total = comparison?.total ?? model.total
            HStack(spacing: 8) {
                if total > 0 {
                    ProgressView(value: Double(min(done, total)), total: Double(total))
                        .progressViewStyle(.circular).controlSize(.small)
                } else { ProgressView().controlSize(.small) }
                Text(model.resolvingDates ? mac("readingDates") : comparison == nil ? L10n.checking : L10n.comparing)
                if total > 0 { Text("\(done.formatted()) / \(total.formatted())").monospacedDigit() }
            }.font(.callout).lineLimit(1).foregroundStyle(.secondary)
        }
    }
}

struct Browser: View {
    @Bindable var model: Catalog
    @State private var scrolling = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        let items = model.visible
        let access = model.library?.authorization
        let blocked = access == .restricted || access == .denied
        ZStack {
            if blocked {
                ContentUnavailableView {
                    Label(L10n.access, systemImage: "lock")
                } description: { Text(mac("denied")) } actions: {
                    Button(L10n.settings) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button(mac("folder")) { model.chooseFolder() }
                }
            } else if items.isEmpty {
                if model.running || access == .notDetermined { ProgressView() }
                else {
                    ContentUnavailableView(model.rows.isEmpty ? L10n.empty : model.section.title,
                        systemImage: model.section.icon, description: Text(model.rows.isEmpty ? mac("empty") : mac("noItems")))
                }
            } else {
                MediaGrid(model: model, items: items, selected: model.selected, preferred: model.gridSize,
                    section: model.section, scrollTo: model.scrollTo, captions: model.section == .review ? model.ranking.reasons : [:]) { moving in
                    scrolling = moving && !voiceOver
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            header(items)
                .background(alignment: .top) { shade(top: true) }
                .opacity(scrolling ? 0 : 1).allowsHitTesting(!scrolling)
                .animation(reduced ? nil : .easeOut(duration: 0.18), value: scrolling)
        }
        .overlay(alignment: .bottom) {
            if !blocked && !items.isEmpty {
                dock(items)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if model.section == .library && !model.selectingItems {
                            TimelineControl(model: model).padding(.leading, 22)
                        }
                    }
                    .padding(.bottom, 20).padding(.top, 12)
                    .background(alignment: .bottom) { shade(top: false) }
            }
        }
        .onChange(of: model.section == .library ? [] : items.map(\.id)) { _, ids in
            if model.section != .library { model.selected.formIntersection(ids) }
            if items.isEmpty { model.finishSelecting() }
        }
        .onChange(of: model.section) { scrolling = false }
    }

    private func shade(top: Bool) -> some View {
        LinearGradient(colors: [.black.opacity(0.74), .black.opacity(0.42), .clear],
                       startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
            .frame(height: 126).allowsHitTesting(false)
    }

    private func header(_ items: [MacMedia]) -> some View {
        let source = model.folder?.url.lastPathComponent ?? mac("photos")
        let count = model.videos.isEmpty ? L10n.photos(items.count) : L10n.items(items.count)
        return HStack(spacing: 12) {
            if model.section != .library {
                RoundButton(symbol: "chevron.left", label: L10n.back) { model.finishSelecting(); model.goBack() }
            }
            Heading(title: model.section.title, detail: count + "  ·  " + source)
            Spacer(minLength: 10)
            ScanStatus(model: model)
            if !items.isEmpty {
                if model.selectingItems || model.canKeep {
                    let all = model.selected.count == items.count
                    Button(all ? L10n.deselectAll : L10n.selectAll) {
                        model.selected = all ? [] : Set(items.map(\.id))
                    }.buttonStyle(GlassButton())
                }
                if !model.canKeep {
                    Button(model.selectingItems ? L10n.done : L10n.select) {
                        if model.selectingItems { model.finishSelecting() } else { model.selecting = true }
                    }.buttonStyle(GlassButton()).help(mac("selectHint"))
                }
            }
            options
        }
        .padding(.leading, 92).padding(.trailing, 24).frame(height: 80)
    }

    private var options: some View {
        Menu {
            ForEach([SectionID.library, .favorites, .best, .videos]) { section in
                Button { model.show(section) } label: {
                    Label(section.title + "  ·  " + model.count(section).formatted(), systemImage: section.icon)
                }
            }
            Divider()
            Menu(mac("size")) {
                Button { model.zoomGrid(inward: true) } label: {
                    Label(L10n.zoomIn, systemImage: "plus.magnifyingglass")
                }.disabled(model.gridSize >= Catalog.maximumEdge)
                Button { model.zoomGrid(inward: false) } label: {
                    Label(mac("smaller"), systemImage: "minus.magnifyingglass")
                }.disabled(model.gridSize <= Catalog.minimumEdge)
                Button(L10n.reset) { model.gridSize = 172 }
            }
            Button { model.refresh() } label: { Label(mac("refresh"), systemImage: "arrow.clockwise") }
            if let folder = model.folder {
                Button { NSWorkspace.shared.open(folder.url) } label: { Label(mac("finder"), systemImage: "folder") }
            }
            Divider()
            Button { model.photos() } label: { Label(mac("photos"), systemImage: "photo.on.rectangle") }
            Button { model.chooseFolder() } label: { Label(mac("folder"), systemImage: "folder") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.white)
            .frame(width: 40, height: 40).contentShape(Circle()).floatingControls(in: Circle())
            .accessibilityLabel(L10n.more).help(L10n.more)
    }

    @ViewBuilder private func dock(_ items: [MacMedia]) -> some View {
        if model.selectingItems || model.canKeep {
            HStack(spacing: 9) {
                if model.section == .dates && model.selected.isEmpty {
                    Label(mac("selectDates"), systemImage: "calendar").foregroundStyle(.secondary)
                }
                if !model.selected.isEmpty {
                    Text(L10n.selected(model.selected.count)).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                    if model.selected.count == 1, let first = model.actionItems.first {
                        RoundButton(symbol: "arrow.up.left.and.arrow.down.right", label: L10n.enlarge) { model.open(first) }
                        if !first.movie {
                            ForEach(PhotoTurn.allCases, id: \.self) { turn in
                                RoundButton(symbol: turn.symbol, label: turn.title) { model.rotate(first, turn) }
                            }
                        }
                    }
                    if model.section == .dates {
                        Button { model.editDates(model.actionItems) } label: {
                            Label(mac("adjustDate"), systemImage: "calendar")
                        }.buttonStyle(GlassButton())
                    } else {
                        RoundButton(symbol: "calendar", label: mac("adjustDate")) { model.editDates(model.actionItems) }
                            .disabled(model.resolvingDates)
                    }
                    if model.library != nil {
                        RoundButton(symbol: "rectangle.stack.badge.plus", label: L10n.newAlbum) {
                            model.album = ""; model.creatingAlbum = true
                        }
                    } else {
                        RoundButton(symbol: "folder.badge.plus", label: mac("copy")) { model.copySelection() }
                    }
                } else if model.section == .copies { Text(L10n.copyHint).foregroundStyle(.secondary) }
                if model.canKeep {
                    Button { model.keep(model.actionItems) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark")
                            Text(model.section == .kept ? L10n.reviewAgain : L10n.keep)
                        }.foregroundStyle(Color.white).frame(minWidth: 110)
                    }.buttonStyle(GlassButton()).disabled(model.selected.isEmpty)
                }
                if model.section != .kept && model.section != .dates {
                    Button(role: .destructive) { model.requestRemoval(model.actionItems) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "trash")
                            Text(model.selected.isEmpty ? L10n.delete : L10n.deleteCount(model.selected.count))
                        }.foregroundStyle(Color.red).frame(minWidth: 110)
                    }.buttonStyle(GlassButton()).tint(.red).disabled(model.selected.isEmpty)
                }
            }.lineLimit(1)
        } else {
            HStack(spacing: 10) {
                Button { model.cleanup = true } label: {
                    HStack(spacing: 9) {
                        Label(L10n.cleanup, systemImage: "square.stack")
                        if model.suggestions.count > 0 {
                            Text(model.suggestions.count.formatted()).font(.system(size: 13, weight: .semibold))
                                .monospacedDigit().foregroundStyle(.black).padding(.horizontal, 6)
                                .frame(minWidth: 22, minHeight: 22).background(.white, in: Capsule())
                        }
                    }.padding(.horizontal, 6).frame(height: 48)
                }.buttonStyle(GlassButton()).accessibilityIdentifier("cleanup")
                if model.showLatest && model.section == .library {
                    RoundButton(symbol: "arrow.down", label: L10n.latest) { model.scrollTo = items.last?.id }
                }
            }
        }
    }
}

struct CleanupList: View {
    let model: Catalog
    @FocusState private var focused: Bool
    @State private var cursor: Row?

    private enum Row: Hashable {
        case category(SectionID)
        case series([String])
    }

    private func move(_ step: Int) {
        let categories: [SectionID] = [.screenshots, .copies, .review, .dates, .kept]
        let rows = categories.filter { model.count($0) > 0 }.map(Row.category) + model.groups.map(Row.series)
        guard let cursor, let index = rows.firstIndex(of: cursor) else {
            cursor = step > 0 ? rows.first : rows.last
            return
        }
        if rows.indices.contains(index + step) { self.cursor = rows[index + step] }
    }

    private func openCursor() {
        switch cursor {
        case .category(let section):
            if model.count(section) > 0 { model.show(section) }
        case .series(let ids): model.openSeries(ids)
        case nil: break
        }
    }

    private func highlight(_ row: Row) -> some View {
        RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(focused && cursor == row ? 0.13 : 0))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Heading(title: L10n.cleanup, detail: L10n.items(model.rows.count))
                Spacer()
                Button(L10n.done) { model.goBack() }.buttonStyle(GlassButton())
            }.padding(.top, 20)
            ScrollViewReader { reader in
                rows.onChange(of: cursor) { _, row in
                    if let row { reader.scrollTo(row) }
                }.onAppear {
                    if let ids = model.lastComparison, model.groups.contains(ids) {
                        cursor = .series(ids)
                    }
                }
            }
        }
        .padding(.horizontal, 24).frame(maxWidth: 690).frame(maxWidth: .infinity)
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.return, phases: .down) { _ in openCursor(); return .handled }
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ScanStatus(model: model)
                if model.suggestions.count > 0 {
                    Text(L10n.suggestions(model.suggestions.count)).foregroundStyle(.secondary).padding(.vertical, 12)
                } else if !model.running && model.groups.isEmpty && model.dateIssues.isEmpty {
                    Label(L10n.caughtUp, systemImage: "checkmark.circle").padding(.vertical, 12)
                }
                category(.screenshots, ids: model.suggestions.screenshots)
                category(.copies, ids: model.suggestions.copies)
                category(.review, ids: model.suggestions.review)
                category(.dates, ids: model.dateIssues)
                category(.kept, ids: model.keptIDs)
                if !model.groups.isEmpty {
                    HStack {
                        Text(L10n.similar).photoCaption()
                        Spacer()
                        Text(L10n.seriesCount(model.groups.count)).font(.callout)
                    }.foregroundStyle(PhotoStyle.subtle).padding(.top, 24).padding(.bottom, 8)
                    ForEach(model.groups, id: \.self) { ids in
                        if let first = ids.first, let item = model.byID[first] {
                            Button { model.openSeries(ids) } label: {
                                HStack(spacing: 16) {
                                    samples(ids, spacing: 3)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(L10n.photos(ids.count)).font(.system(size: 16, weight: .medium))
                                        if let date = item.date {
                                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(mac("compare"))
                                .background(highlight(.series(ids))).id(Row.series(ids))
                        }
                    }
                }
                if model.skipped > 0 {
                    Text(String(format: mac("skipped"), model.skipped.formatted())).font(.callout)
                        .foregroundStyle(.secondary).padding(.top, 14)
                }
            }
        }.scrollIndicators(.hidden)
    }

    @ViewBuilder private func category(_ section: SectionID, ids: [String]) -> some View {
        if !ids.isEmpty {
            Button { model.show(section) } label: {
                HStack(spacing: 14) {
                    samples(ids, spacing: -18).frame(width: 96, alignment: .leading)
                    Text(section.title).font(.system(size: 17, weight: .medium))
                    Spacer()
                    Text(ids.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.padding(.vertical, 11).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .background(highlight(.category(section))).id(Row.category(section))
            Divider()
        }
    }

    private func samples(_ ids: [String], spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(ids.prefix(2).compactMap { model.byID[$0] }) { photo in
                Thumbnail(item: photo, edge: 154).frame(width: 57, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(PhotoStyle.canvas, lineWidth: 2))
            }
        }
    }
}

private struct TimelineControl: View {
    let model: Catalog
    var body: some View {
        Menu {
            ForEach(model.years.reversed()) { entry in
                Button(String(entry.id)) { model.scrollTo = entry.first }
            }
        } label: {
            Text(model.visibleYear ?? mac("year"))
                .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 42, minHeight: 40).padding(.horizontal, 12)
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.white)
        .floatingControls(in: Capsule()).disabled(model.years.isEmpty)
        .help(mac("jumpYear")).accessibilityLabel(mac("jumpYear"))
        .accessibilityValue(model.visibleYear ?? mac("unknown"))
    }
}
