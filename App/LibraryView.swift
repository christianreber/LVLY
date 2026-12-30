import Photos
import SwiftUI

extension View {
    @ViewBuilder func glassControl() -> some View {
        if #available(iOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.capsule).background(.thinMaterial, in: Capsule())
        }
    }
}

struct RoundIcon: View {
    let name: String
    let label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 17, weight: .semibold)).frame(width: 23, height: 29)
        }.buttonBorderShape(.circle).glassControl().tint(.white).accessibilityLabel(label)
    }
}

struct Pill: ButtonStyle {
    var light = true
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(light ? .black : .white)
            .padding(.horizontal, 18).frame(minHeight: 47)
            .opacity(configuration.isPressed ? 0.65 : 1)
        if #available(iOS 26, *) {
            label.glassEffect(.regular.tint(light ? .white : nil).interactive(), in: Capsule())
        } else {
            label.background(light ? Color.white : Color(white: 0.16), in: Capsule())
        }
    }
}

struct LibraryView: View {
    @State private var model = Library()
    @State private var cleanup = false
    @State private var media = MediaActions()
    @State private var detail: Detail?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var scrolling = false
    @State private var showLatest = false
    @State private var jumpToLatest = 0
    @State private var density = 1
    @State private var headerHeight: CGFloat = 100
    @State private var dockHeight: CGFloat = 76
    @State private var restoreHeader: Task<Void, Never>?

    var body: some View {
        ZStack {
            PhotoStyle.canvas.ignoresSafeArea()
            if !model.authorized {
                welcome
            } else {
                ZStack {
                    if model.assets.isEmpty {
                        if model.running {
                            ProgressView()
                        } else {
                            ContentUnavailableView(
                                L10n.empty, systemImage: "photo.on.rectangle",
                                description: Text(L10n.grantAccess))
                        }
                    } else {
                        GeometryReader { geo in
                            Timeline(
                                assets: model.assets, version: model.version,
                                columns: GridAlignment.columns(level: density, wide: geo.size.width > 655),
                                density: $density,
                                topInset: headerHeight + geo.safeAreaInsets.top + 6,
                                bottomInset: dockHeight + geo.safeAreaInsets.bottom + 3,
                                active: phase == .active, jump: jumpToLatest,
                                showJump: { showLatest = $0 }, onScroll: scrollChanged,
                                action: { command, asset in
                                    media.perform(
                                        command, asset, in: model,
                                        edit: { turn in
                                            detail = Detail(
                                                assets: model.assets, start: asset, startEditing: true,
                                                initialTurn: turn, imageIndices: model.imageIndices)
                                        })
                                },
                                open: { asset in
                                    detail = Detail(
                                        assets: model.assets, start: asset, imageIndices: model.imageIndices)
                                }
                            ).ignoresSafeArea(edges: .vertical)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    header
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            headerHeight = $0
                        }
                        .background {
                            LinearGradient(
                                colors: [.black.opacity(0.80), .black.opacity(0.6), .clear],
                                startPoint: .top, endPoint: .bottom
                            )
                            .padding(.bottom, -36).ignoresSafeArea(edges: .top).allowsHitTesting(false)
                        }
                        .offset(y: scrolling && !reduceMotion ? -headerHeight : 0)
                        .opacity(scrolling ? 0 : 1)
                        .allowsHitTesting(!scrolling)
                        .accessibilityHidden(scrolling)
                        .animation(.easeInOut(duration: reduceMotion ? 0.1 : 0.23), value: scrolling)
                }
                .overlay(alignment: .bottom) {
                    if !model.assets.isEmpty {
                        dock.onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            dockHeight = $0
                        }
                    }
                }
                .onDisappear {
                    restoreHeader?.cancel()
                    scrolling = false
                }
                .opacity(cleanup || model.review != nil ? 0 : 1)
                .accessibilityHidden(cleanup || model.review != nil)
                .allowsHitTesting(!cleanup && model.review == nil)
                if cleanup {
                    cleanupSheet
                        .opacity(model.review != nil ? 0 : 1)
                        .accessibilityHidden(model.review != nil)
                        .allowsHitTesting(model.review == nil)
                }
                if let review = model.review {
                    ReviewGrid(review: review, detail: $detail).id(review.id)
                        .accessibilityHidden(detail != nil)
                        .background(PhotoStyle.canvas.ignoresSafeArea())
                }
            }
        }
        .environment(model)
        .onAppear {
            if model.assets.isEmpty && !model.running { model.reload() }
        }
        .onChange(of: phase) { _, value in
            if value == .active {
                if PHPhotoLibrary.authorizationStatus(for: .readWrite) != model.authorization {
                    cleanup = false
                    media.sheet = nil
                    detail = nil
                    model.review = nil
                    model.reload()
                }
                scrollChanged(false)
            }
        }
        .sheet(item: $media.sheet, onDismiss: media.cleanUp) { MediaSheetView(sheet: $0).environment(model) }
        .onChange(of: detail != nil) { _, open in model.prioritizeViewer(open) }
        .fullScreenCover(item: $detail) { data in
            DetailSession(data: data).environment(model)
        }
        .alert(
            "LVLY",
            isPresented: Binding(
                get: { model.message != nil && detail == nil }, set: { if !$0 { model.message = nil } })
        ) {
            Button(L10n.ok) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
        .overlay {
            if model.showsSavingProgress {
                ProgressView().padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private var privacyLink: some View {
        Link(destination: HelpPage.privacy.url()) {
            Label(String(localized: "privacyPolicy"), systemImage: "hand.raised")
        }.accessibilityIdentifier("privacyPolicy")
    }

    private static let welcomePhoto = Bundle.main.url(forResource: "Welcome", withExtension: "jpg")
        .flatMap { UIImage(contentsOfFile: $0.path) }

    private var welcome: some View {
        Color.clear
            .background {
                if let photo = Self.welcomePhoto {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.1), .clear, .black.opacity(0.9)],
                    startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .overlay(alignment: .bottomLeading) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("LVLY").font(.largeTitle.bold())
                        Text(
                            L10n.welcome
                        )
                        .foregroundStyle(.white.opacity(0.88))
                        if model.authorization == .notDetermined {
                            Button {
                                Task { await model.authorize() }
                            } label: {
                                Text(L10n.choosePhotos).frame(maxWidth: .infinity)
                            }.buttonStyle(Pill())
                        } else {
                            Button(L10n.settings) {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }.buttonStyle(Pill())
                        }
                        privacyLink.font(.footnote.weight(.medium)).tint(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .frame(maxWidth: 430).padding(.horizontal, 25).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.bottom, for: .alignment)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.64)], startPoint: .top, endPoint: .bottom))
            }
    }

    private func scrollChanged(_ moving: Bool) {
        restoreHeader?.cancel()
        if moving {
            scrolling = !voiceOver
        } else if scrolling {
            restoreHeader = Task {
                try? await Task.sleep(for: .milliseconds(140))
                if !Task.isCancelled { scrolling = false }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.videoCount == 0 ? L10n.photos(model.assets.count) : L10n.items(model.assets.count))
                .photoCaption().foregroundStyle(.white.opacity(0.78)).accessibilityIdentifier("mediaCount")
            Text(title).font(.title.weight(.semibold)).tracking(-0.75)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            heading(L10n.library)
            Spacer(minLength: 0)
            if model.authorization == .limited {
                Button(L10n.access, action: model.chooseMore).glassControl().tint(.white)
            }
            Button(L10n.select) {
                model.review = Review(title: L10n.selection, assets: model.assets, kind: .selection)
            }
            .glassControl().tint(.white)
            .disabled(model.assets.isEmpty)
            Menu {
                privacyLink
                Link(destination: HelpPage.support.url()) {
                    Label(String(localized: "support"), systemImage: "questionmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 20, height: 24)
            }
            .glassControl().buttonBorderShape(.circle).tint(.white)
            .accessibilityLabel(String(localized: "helpPrivacy"))
            .accessibilityIdentifier("libraryHelp")
        }
        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 19).padding(.top, 8).padding(.bottom, 8)
        .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
    }

    private var info: some View {
        VStack(spacing: 5) {
            if model.ranking.skipped > 0 {
                Text(L10n.skipped(model.ranking.skipped))
            }
            if model.ranking.withoutVision > 0 {
                Text(L10n.vision(model.ranking.withoutVision))
            }
        }.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private var dock: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 8) { actions }
            } else {
                actions
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                cleanup = true
            } label: {
                HStack(spacing: 9) {
                    Label(L10n.cleanup, systemImage: "square.stack")
                    if model.cleanupCount > 0 {
                        Text(model.cleanupCount.formatted()).font(.footnote.weight(.semibold))
                            .monospacedDigit().foregroundStyle(.black)
                            .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 22)
                            .background(.white, in: Capsule())
                            .contentTransition(.numericText()).accessibilityHidden(true)
                    }
                }.frame(minHeight: 24)
            }.accessibilityLabel(L10n.cleanup)
            .accessibilityValue(model.cleanupCount > 0 ? L10n.suggestions(model.cleanupCount) : "")
            .accessibilityIdentifier("cleanup")

            if showLatest {
                Button {
                    showLatest = false
                    jumpToLatest += 1
                    scrollChanged(false)
                } label: {
                    Image(systemName: "arrow.down").font(.body.weight(.semibold))
                        .frame(width: 24, height: 24)
                }.buttonBorderShape(.circle).accessibilityLabel(L10n.latest)
                    .accessibilityIdentifier("latest")
            }
        }.animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showLatest)
            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .controlSize(.large).glassControl().tint(.white)
    }

    private var cleanupSheet: some View {
        VStack(spacing: 0) {
            HStack {
                heading(L10n.cleanup)
                Spacer()
                Button(L10n.done) { cleanup = false }
                    .font(.subheadline.weight(.medium)).glassControl().tint(.white)
            }.padding(.top, 8).padding(.bottom, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.running {
                        let copies = model.duplicateProgress
                        ProgressView(
                            copies == nil ? L10n.checking : L10n.comparing,
                            value: Double(copies?.done ?? model.progress),
                            total: Double(max(1, copies?.total ?? model.analysisCount))
                        )
                        .tint(PhotoStyle.accent).font(.caption).foregroundStyle(PhotoStyle.subtle)
                        .padding(.vertical, 10)
                    }
                    if model.cleanupCount > 0 {
                        Text(L10n.suggestions(model.cleanupCount)).font(.subheadline)
                            .foregroundStyle(.secondary).padding(.vertical, 8)
                    } else if !model.running && model.suggestions.groups.isEmpty {
                        Label(L10n.caughtUp, systemImage: "checkmark.circle")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                    category(L10n.screenshots, "rectangle.dashed", model.get(model.suggestions.screenshots), kind: .screenshots)
                    category(L10n.copies, "square.on.square", model.get(model.suggestions.copies), kind: .duplicates)
                    category(
                        L10n.review, "viewfinder",
                        model.get(model.suggestions.review), kind: .quality, reasons: model.ranking.reasons)
                    if !model.keptAssets.isEmpty {
                        category(L10n.kept, "checkmark.circle", model.keptAssets, kind: .kept)
                    }
                    if !model.suggestions.groups.isEmpty {
                        HStack {
                            Text(L10n.similar).photoCaption()
                            Spacer()
                            Text(L10n.seriesCount(model.suggestions.groups.count)).font(.caption).monospacedDigit()
                        }.foregroundStyle(PhotoStyle.subtle).padding(.top, 30).padding(.bottom, 9)
                        ForEach(model.suggestions.groups, id: \.self) { ids in
                            let group = model.get(ids)
                            if group.count > 1, let first = group.first {
                                Button {
                                    let groups = model.suggestions.groups
                                    let index = groups.firstIndex(of: ids) ?? 0
                                    let queue = Array(groups.dropFirst(index + 1)) + groups.prefix(index)
                                    detail = Detail(
                                        assets: group, start: first, compare: true, queue: Array(queue))
                                } label: {
                                    HStack(spacing: 16) {
                                        HStack(spacing: 4) {
                                            ForEach(group.prefix(2), id: \.localIdentifier) { item in
                                                Photo(asset: item, size: 190).frame(width: 53, height: 57)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                            }
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(L10n.items(group.count)).font(.body.weight(.medium))
                                            if let date = first.creationDate {
                                                Text(
                                                    date.formatted(
                                                        .dateTime.day()
                                                            .month(.abbreviated).hour().minute())
                                                )
                                                .font(.caption).foregroundStyle(PhotoStyle.subtle)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        chevron
                                    }.padding(.vertical, 8).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("similarGroup")
                            }
                        }
                    }
                    if model.ranking.skipped > 0 || model.ranking.withoutVision > 0 {
                        info.frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
                }
            }.scrollIndicators(.hidden)
        }.padding(.horizontal, 20).frame(maxWidth: 680).frame(maxWidth: .infinity)
            .background(PhotoStyle.canvas.ignoresSafeArea())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }

    private func category(
        _ title: String, _ symbol: String, _ assets: [PHAsset], kind: Review.Kind,
        reasons: [String: String] = [:]
    )
        -> some View
    {
        Button {
            let originals = kind == .duplicates
                ? model.suggestions.originalForCopy.compactMapValues { model.get([$0]).first } : [:]
            model.review = Review(
                title: title, assets: assets, kind: kind, reasons: reasons, originals: originals)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.body).frame(width: 24)
                Text(title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text("\(assets.count)").monospacedDigit().foregroundStyle(PhotoStyle.subtle)
                chevron
            }.frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(assets.isEmpty).opacity(assets.isEmpty ? 0.53 : 1)
            .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

}

struct ReviewMark: View {
    let id: String
    @Binding var selection: Set<String>

    var body: some View {
        let selected = selection.contains(id)
        Button {
            if selected { selection.remove(id) } else { selection.insert(id) }
        } label: {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, .orange)
                .shadow(radius: 3)
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected ? L10n.deselect : L10n.select)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PhotoGrid: View {
    let assets: [PHAsset]
    var columns: Int
    var alignNewest = false
    @Binding var selection: Set<String>
    let restoring: Bool
    var reasons: [String: String] = [:]
    let quality: Bool
    let inspect: (PHAsset, _ enhance: Bool) -> Void
    let toggle: (PHAsset) -> Void
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 2) {
            if alignNewest {
                ForEach(0..<GridAlignment.leadingSlots(count: assets.count, columns: columns), id: \.self) {
                    _ in
                    Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
                }
            }
            ForEach(assets, id: \.localIdentifier) { asset in
                cell(asset)
            }
        }
    }

    private func cell(_ asset: PHAsset) -> some View {
        let selected = selection.contains(asset.localIdentifier)
        let selectable = restoring || asset.canDelete
        let label = (asset.mediaType == .video ? L10n.video : L10n.photo) + " "
            + (asset.creationDate?.formatted() ?? "")
            + (reasons[asset.localIdentifier].map { ", " + $0 } ?? "")
        return ZStack(alignment: .topTrailing) {
            Button {
                if quality { inspect(asset, false) } else { toggle(asset) }
            } label: {
                thumbnail(asset, selected: selected, selectable: selectable)
            }.buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(quality ? L10n.enlarge : (selectable ? "" : L10n.protectedHint))
            Button {
                inspect(asset, quality)
            } label: {
                Image(systemName: quality ? "wand.and.stars" : "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
                    .frame(width: 30, height: 30).background(.black.opacity(0.5), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(quality ? L10n.improve : L10n.enlarge)
        }
        .overlay(alignment: .bottomTrailing) {
            if quality && selectable {
                ReviewMark(id: asset.localIdentifier, selection: $selection)
                    .accessibilityIdentifier("qualitySelect")
            }
        }
    }

    private func thumbnail(_ asset: PHAsset, selected: Bool, selectable: Bool) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { Photo(asset: asset) }
            .overlay(alignment: .topLeading) {
                if asset.mediaType == .video {
                    Text(asset.durationLabel).font(.caption.bold()).shadow(radius: 3).padding(6)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let reason = reasons[asset.localIdentifier] {
                    Text(reason).font(.caption2.weight(.medium)).lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).padding(.vertical, 4).background(
                            .black.opacity(0.6), in: Capsule()
                        )
                        .padding(.leading, 4).padding(.bottom, 7).padding(.trailing, 32)
                } else if asset.isFavorite {
                    Image(systemName: "heart.fill").font(.caption).shadow(radius: 3).padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !selectable {
                    Image(systemName: "lock.fill").font(.caption)
                        .frame(width: 24, height: 24).background(.black.opacity(0.55), in: Circle())
                        .padding(6)
                } else if !quality {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).symbolRenderingMode(.palette).foregroundStyle(
                            .white, .orange
                        )
                        .shadow(radius: 3).padding(6)
                }
            }.contentShape(Rectangle())
    }
}

struct ReviewGrid: View {
    @Environment(Library.self) var model
    let review: Review
    @Binding var detail: Detail?
    @State private var chosen: Set<String> = []

    private var restoring: Bool { review.kind == .kept }
    private var quality: Bool { review.kind == .quality }
    private var selectedAssets: [PHAsset] {
        review.assets.filter { chosen.contains($0.localIdentifier) }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                RoundIcon(name: "chevron.left", label: L10n.back) { model.review = nil }
                Text(review.title).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if review.kind == .selection {
                    Text("\(chosen.count)").monospacedDigit().frame(minWidth: 45).accessibilityLabel(
                        L10n.selected(chosen.count))
                } else {
                    let all = chosen.count == review.assets.count
                    Button(all ? L10n.deselectAll : L10n.selectAll) {
                        chosen = all ? [] : Set(review.assets.map(\.localIdentifier))
                    }
                    .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .glassControl().tint(.white).accessibilityIdentifier("selectAll")
                }
            }.padding(.horizontal)
            if restoring {
                Text(L10n.keptHint)
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if review.kind == .screenshots {
                Text(L10n.selectionHint)
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if quality {
                Text(L10n.wandHint).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            if review.kind == .duplicates {
                Text(L10n.copyHint).font(
                    .footnote
                ).foregroundStyle(.secondary).padding(.horizontal)
            }
            GeometryReader { geo in
                let columns = quality
                    ? (geo.size.width > 655 ? 4 : 2) : (geo.size.width > 655 ? 6 : 3)
                let count = review.assets.count
                let padding = review.kind == .selection ? GridAlignment.leadingSlots(count: count, columns: columns) : 0
                ScrollView {
                    PhotoGrid(
                        assets: review.assets, columns: columns,
                        alignNewest: review.kind == .selection, selection: $chosen, restoring: restoring,
                        reasons: review.reasons, quality: quality,
                        inspect: { asset, enhance in
                            detail = Detail(
                                assets: review.assets, start: asset, startEditing: enhance,
                                showCorrection: enhance, sourceReview: review,
                                reviewSelection: quality && !enhance ? $chosen : nil)
                        }
                    ) { asset in
                        let id = asset.localIdentifier
                        if chosen.contains(id) {
                            chosen.remove(id)
                        } else if restoring || asset.canDelete {
                            chosen.insert(id)
                        } else {
                            model.message = L10n.protectedHint
                        }
                    }
                    .background {
                        GridSweep(
                            review: review,
                            layout: GridSelection(count: count, columns: columns, padding: padding),
                            chosen: $chosen)
                    }
                }
                .defaultScrollAnchor(review.kind.startsAtNewest ? .bottom : .top, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
            }
            actions.padding(.horizontal, 18)
        }
        .padding(.vertical, 8)
        .disabled(model.saving)
        .onChange(of: review.revision) {
            chosen.formIntersection(review.assets.filter { restoring || $0.canDelete }.map(\.localIdentifier))
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if review.kind == .selection, chosen.count == 1, let id = chosen.first,
               let photo = model.get([id]).first, photo.mediaType == .image {
                ForEach(PhotoTurn.allCases, id: \.self) { turn in
                    RoundIcon(name: turn.symbol, label: turn.title) {
                        detail = Detail(assets: [photo], start: photo, startEditing: true,
                                        initialTurn: turn, sourceReview: review)
                    }.controlSize(.large).accessibilityIdentifier("selection." + turn.symbol)
                }
            }
            if review.kind.canKeep || restoring {
                Button {
                    if model.keep(selectedAssets, restore: restoring) { chosen.removeAll() }
                } label: {
                    Label(restoring ? L10n.reviewAgain : L10n.keep,
                          systemImage: restoring ? "arrow.uturn.backward" : "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Pill(light: false))
                .accessibilityValue(L10n.selected(chosen.count))
                .accessibilityIdentifier(restoring ? "restoreSelection" : "keepSelection")
            }
            if review.kind.canRemove {
                Button(role: .destructive) {
                    let targets = selectedAssets
                    Task { await model.delete(targets, in: review) }
                } label: {
                    Label(deleteTitle, systemImage: "trash")
                        .foregroundStyle(Color.red).frame(maxWidth: .infinity)
                }
                .buttonStyle(Pill(light: false))
                .accessibilityIdentifier("deleteSelection")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .disabled(chosen.isEmpty)
        .opacity(chosen.isEmpty ? 0.5 : 1)
    }

    private var deleteTitle: String {
        if chosen.isEmpty { return L10n.delete }
        return review.kind == .selection ? L10n.deleteSelection(chosen.count) : L10n.deleteCount(chosen.count)
    }
}

enum HelpPage: String {
    case privacy, support

    func url(language: String? = Bundle.main.preferredLocalizations.first) -> URL {
        let locale = language.flatMap { ["de", "en", "es", "fr"].contains($0) ? $0 : nil } ?? "en"
        return URL(string: "https://lvly.christianreber.com/")!.appending(queryItems: [
            URLQueryItem(name: "info", value: rawValue),
            URLQueryItem(name: "lang", value: locale),
            URLQueryItem(name: "device", value: "phone")
        ])
    }
}
