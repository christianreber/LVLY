import CoreImage
import Photos
import SwiftUI

struct Editor: View {
    let assets: [PHAsset]
    let series: Bool
    let wide: Bool
    let showCorrection: Bool
    let close: (Int) -> Void
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index: Int
    let photoIndices: [Int]
    @State private var drafts: [Int: Recipe] = [:]
    @State private var recipe = Recipe()
    @State private var suggestion: PhotoSuggestion?
    @State private var prior: Recipe?
    @State private var order = Film.allCases
    @State private var original: UIImage?
    @State private var picture: UIImage?
    @State private var bars: [Double] = []
    @State private var active: Int? = 0
    @State private var comparing = false
    @State private var detailImage: UIImage?
    @State private var wantsDetail = false
    @State private var fitted = false
    @State private var saving = false
    @State private var missing = false
    @State private var confirmDiscard = false

    init(
        assets: [PHAsset], initial: Int, series: Bool, wide: Bool, showCorrection: Bool = false,
        imageIndices: [Int]? = nil, turn: PhotoTurn? = nil, close: @escaping (Int) -> Void
    ) {
        self.assets = assets
        self.photoIndices = imageIndices ?? assets.indices.filter { assets[$0].mediaType == .image }
        self.series = series
        self.wide = wide
        self.showCorrection = showCorrection
        self.close = close
        _index = State(initialValue: initial)
        if let turn {
            var edit = Recipe()
            edit.rotate(turn)
            _recipe = State(initialValue: edit)
            _fitted = State(initialValue: true)
        }
    }

    private var asset: PHAsset { assets[index] }
    private var count: Int { assets.count }
    private var intensityText: String { recipe.intensity.formatted(.percent.precision(.fractionLength(0))) }
    private var readout: String { active.map { recipe.value($0) } ?? intensityText }
    private var tool: String { active.map { Recipe.names[$0] } ?? recipe.film.rawValue }
    private var details: String {
        recipe.swapsAxes ? "\(asset.pixelHeight) × \(asset.pixelWidth)" : "\(asset.pixelWidth) × \(asset.pixelHeight)"
    }

    var body: some View {
        GeometryReader { geo in
            if wide {
                expanded(size: geo.size)
            } else {
                compact(size: geo.size)
            }
        }
        .background(PhotoStyle.canvas.ignoresSafeArea())
        .disabled(saving)
        .task(id: asset.localIdentifier) {
            let image = await Images.load(asset, size: 1600)
            guard !Task.isCancelled else { return }
            original = image
            missing = image == nil
            // Avoid doing a Vision pass for every photo during rapid browsing.
            if !showCorrection { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            if let image, let result = await PhotoAdvisor.shared.suggest(image), !Task.isCancelled {
                suggestion = result
                if recipe == Recipe() {
                    order = result.films
                    if showCorrection {
                        prior = recipe
                        recipe = result.recipe
                        active = nil
                    }
                }
            }
        }
        .task(id: wantsDetail) {
            guard wantsDetail, max(asset.pixelWidth, asset.pixelHeight) > 1600 else { return }
            let high = await Images.load(asset, size: 3000)
            if !Task.isCancelled { detailImage = high }
        }
        .task(
            id: RenderKey(
                id: asset.localIdentifier, loaded: original != nil, detail: detailImage != nil,
                recipe: recipe, wide: wide)
        ) {
            guard let original else { return }
            let source = detailImage ?? original
            if recipe == Recipe() {
                picture = nil
                if wide {
                    let histogram = await Develop.shared.histogram(original)
                    if !Task.isCancelled { bars = histogram }
                }
                return
            }
            guard !Task.isCancelled,
                let quick = await Develop.shared.render(original, recipe, edge: Develop.interactiveEdge),
                !Task.isCancelled
            else { return }
            picture = quick
            if wide {
                let histogram = await Develop.shared.histogram(quick)
                if !Task.isCancelled { bars = histogram }
            }
            guard max(source.size.width, source.size.height) * source.scale > Develop.interactiveEdge
            else { return }
            do { try await Task.sleep(for: Develop.settleDelay) } catch { return }
            guard !Task.isCancelled,
                let final = await Develop.shared.render(source, recipe, edge: detailImage == nil ? 1400 : 3000),
                !Task.isCancelled
            else { return }
            picture = final
        }
        .confirmationDialog(L10n.discardTitle, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(L10n.discard, role: .destructive) { close(index) }
            Button(L10n.continueEditing, role: .cancel) {}
        }
    }

    private struct RenderKey: Equatable {
        let id: String
        let loaded: Bool
        let detail: Bool
        let recipe: Recipe
        let wide: Bool
    }

    private var untouched: Bool {
        recipe == Recipe() || (showCorrection && prior == Recipe() && recipe == suggestion?.recipe)
    }

    private func select(_ i: Int) {
        guard i != index else { return }
        drafts[index] = untouched ? nil : recipe
        recipe = drafts.removeValue(forKey: i) ?? Recipe()
        if active == nil && recipe.film == .original { active = 0 }
        suggestion = nil
        prior = nil
        order = Film.allCases
        comparing = false
        detailImage = nil
        wantsDetail = false
        picture = nil
        original = nil
        missing = false
        bars = []
        index = i
    }

    private var top: some View {
        HStack(spacing: 12) {
            RoundIcon(name: "chevron.left", label: L10n.back) {
                if drafts.isEmpty && untouched { close(index) } else { confirmDiscard = true }
            }.accessibilityIdentifier("editorBack")
            PhotoTitle(asset: asset, isSeries: series, position: index + 1, count: count)
                .shadow(color: .black.opacity(0.35), radius: 5, y: 1)
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                ForEach(PhotoTurn.allCases, id: \.self) { turn in
                    Button {
                        recipe.rotate(turn)
                        prior = nil
                        fitted = true
                    } label: {
                        Image(systemName: turn.symbol).frame(width: 42, height: 42).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(turn.title).accessibilityIdentifier("editor." + turn.symbol)
                }
            }.floatingControls(in: Capsule())
            Button {
                fitted.toggle()
            } label: {
                Image(
                    systemName: fitted
                        ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
                )
                .font(.subheadline.weight(.medium)).frame(width: 40, height: 40)
                .floatingControls(in: Circle()).frame(width: 44, height: 44)
            }.buttonStyle(.plain)
                .accessibilityLabel(fitted ? L10n.zoomIn : L10n.fit)
        }
    }

    private var preview: some View {
        GeometryReader { geo in
            let sourceRatio = CGFloat(max(1, asset.pixelWidth)) / CGFloat(max(1, asset.pixelHeight))
            let ratio = recipe.swapsAxes && !comparing ? 1 / sourceRatio : sourceRatio
            let aspect = geo.size.width / max(1, geo.size.height)
            // Keep panoramas and very tall pictures legible. Zoom affects only the view.
            let fit = fitted || max(aspect / ratio, ratio / max(0.01, aspect)) > 1.48
            ZStack {
                PhotoStyle.canvas
                if let img = comparing ? (detailImage ?? original) : (picture ?? detailImage ?? original) {
                    ZoomSurface(
                        image: img, fit: fit, identifier: "editorZoom", tap: { fitted.toggle() },
                        compare: { comparing = $0 }, needsDetail: { wantsDetail = true }
                    )
                    .id(asset.localIdentifier)
                    .padding(.top, fitted ? (wide ? 72 : 125) : 0)
                    .padding(.bottom, fitted ? (wide ? 88 : 8) : 0)
                } else if missing {
                    Label(L10n.unavailable, systemImage: "icloud.slash").font(.subheadline)
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height).clipped()
            .contentShape(Rectangle())
            .overlay {
                if comparing {
                    Text(L10n.before).font(.caption.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 9)
                        .floatingControls(in: Capsule()).allowsHitTesting(false)
                }
            }
            .onDisappear { comparing = false }
        }
    }

    @ViewBuilder private var advice: some View {
        if let suggestion, !comparing && !fitted {
            let undo = prior != nil && recipe == recipe.applying(suggestion.recipe)
            Button {
                if undo, let prior {
                    recipe = prior
                    self.prior = nil
                } else {
                    prior = recipe
                    recipe = recipe.applying(suggestion.recipe)
                }
                active = recipe.film == .original ? 0 : nil
            } label: {
                HStack(spacing: 9) {
                    if undo {
                        Image(systemName: "arrow.uturn.backward")
                        if showCorrection && untouched {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.showOriginal).font(.footnote.weight(.medium))
                                Text(suggestion.reason).font(.caption).foregroundStyle(.white.opacity(0.82))
                            }
                        } else {
                            Text(L10n.undo).font(.footnote.weight(.medium))
                        }
                    } else {
                        Image(uiImage: suggestion.preview).resizable().scaledToFill()
                            .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles").font(.caption)
                                Text(suggestion.recipe.film.rawValue).font(.footnote.weight(.semibold))
                            }
                            Text(suggestion.reason).font(.caption).foregroundStyle(.white.opacity(0.82))
                        }.lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .foregroundStyle(.white).padding(.leading, undo ? 14 : 5).padding(.trailing, 14)
                .frame(minHeight: undo ? 44 : 48)
                .floatingControls(in: RoundedRectangle(cornerRadius: undo ? 22 : 15))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(undo ? L10n.undoSuggestion : L10n.applySuggestion(suggestion.reason))
            .accessibilityValue(suggestion.recipe.film.rawValue)
            .accessibilityIdentifier("autoSuggestion")
        }
    }

    private func compact(size: CGSize) -> some View {
        let pad: CGFloat = size.width < 380 ? 14 : 19
        let thumb = max(45, min(66, (size.width - 2 * pad - 40) / 6))
        let controls = thumb + 122
        let height = max(110, size.height - controls)
        return ZStack(alignment: .top) {
            preview
                .overlay(alignment: .top) { if !fitted { topShade } }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, PhotoStyle.canvas.opacity(0.38), PhotoStyle.canvas],
                        startPoint: .top, endPoint: .bottom
                    ).frame(height: min(height * 0.39, 174)).opacity(fitted ? 0 : 1)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomLeading) {
                    advice.padding(.leading, pad).padding(.bottom, height > 400 ? 72 : 54)
                        .padding(.trailing, 90)
                }
                .frame(height: height).ignoresSafeArea(edges: .top)
            top.padding(.horizontal, pad).padding(.top, 5)
            if !comparing && !fitted {
                VStack {
                    Spacer()
                    toolRail
                    Spacer()
                }.frame(height: height).frame(maxWidth: .infinity, alignment: .trailing).padding(
                    .trailing, pad - 3)
            }
            VStack(spacing: 0) {
                Spacer()
                currentValue
                dial.padding(.vertical, 4)
                if photoIndices.count > 1 {
                    filmstrip(side: thumb).padding(.bottom, 12)
                }
                HStack(spacing: 12) {
                    looks
                    save
                }
                .padding(.bottom, 6)
            }.padding(.horizontal, pad)
        }
    }

    private var topShade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.54), location: 0),
                .init(color: .black.opacity(0.36), location: 0.44),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom
        )
        .frame(height: wide ? 119 : 198).allowsHitTesting(false)
    }

    private var currentValue: some View {
        let unit = active == 0 ? "EV" : active == nil ? "%" : ""
        let number = active == nil ? String(Int((recipe.intensity * 100).rounded())) : String(readout.split(separator: " ").first ?? "")
        return HStack(alignment: .bottom) {
            Button {
                if let active { recipe.values[active] = 0 } else { recipe.intensity = 1 }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(tool).photoCaption().foregroundStyle(PhotoStyle.subtle)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(number).font(.system(size: 40, weight: .medium)).tracking(-1.1)
                            .monospacedDigit().contentTransition(.numericText())
                        Text(unit).font(.footnote.weight(.medium)).foregroundStyle(PhotoStyle.subtle)
                    }.lineLimit(1)
                }
            }.buttonStyle(.plain).accessibilityLabel(L10n.resetValue(tool)).accessibilityValue(readout)
            Spacer(minLength: 8)
            Text(details).font(.caption).foregroundStyle(PhotoStyle.subtle).padding(.bottom, 6)
        }.foregroundStyle(PhotoStyle.ink)
    }

    @ViewBuilder private var dial: some View {
        if let active {
            PhotoDial(value: $recipe.values[active], range: -25...25, step: 1, label: tool, readout: readout)
                .id(active)
        } else {
            PhotoDial(
                value: $recipe.intensity, range: 0...1, step: 0.01, label: L10n.intensity, readout: readout)
        }
    }

    private var toolRail: some View {
        VStack(spacing: 0) {
            ForEach(Recipe.names.indices, id: \.self) { i in
                Button {
                    active = i
                } label: {
                    Image(systemName: Recipe.icons[i])
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(active == i ? PhotoStyle.canvas : PhotoStyle.ink)
                        .frame(width: 36, height: 36)
                        .background { if active == i { Circle().fill(PhotoStyle.primary) } }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(Recipe.names[i])
                    .accessibilityAddTraits(active == i ? .isSelected : [])
            }
        }.padding(.vertical, 4).padding(.horizontal, 2).floatingControls(in: Capsule())
    }

    private func expanded(size: CGSize) -> some View {
        let panel = min(366, max(294, size.width * 0.398))
        let narrow = size.height < 545
        let gap: CGFloat = narrow ? 14 : 22
        let side: CGFloat = narrow ? 41 : 49
        return HStack(spacing: gap) {
            preview
                .overlay(alignment: .top) {
                    ZStack(alignment: .top) {
                        if !fitted { topShade }
                        top.padding(.horizontal, 16).padding(.top, 15)
                    }
                }
                .overlay(alignment: .bottom) {
                    if photoIndices.count > 1 && !comparing {
                        filmstrip(side: side)
                            .frame(maxWidth: min(7, CGFloat(photoIndices.count)) * (side + 8) - 8)
                            .padding(8).floatingControls(in: RoundedRectangle(cornerRadius: 20))
                            .padding(.horizontal, 12).padding(.bottom, 15)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    advice.padding(.leading, 16).padding(.bottom, photoIndices.count > 1 ? side + 44 : 16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.vertical, 9)
                .padding(.leading, 8)
            VStack(spacing: narrow ? 6 : 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: narrow ? 4 : (recipe.film == .original ? 13 : 7)) {
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.adjust).photoCaption().foregroundStyle(PhotoStyle.subtle)
                                Text(L10n.lightColor).font(.title2.weight(.semibold)).tracking(-0.65)
                            }
                            Spacer(minLength: 4)
                            Text(details).font(.caption).foregroundStyle(PhotoStyle.subtle).padding(.bottom, 3)
                        }
                        LuminanceGraph(samples: bars)
                            .frame(height: narrow ? 32 : 50).padding(.vertical, narrow ? 0 : 4)
                        ForEach(Recipe.names.indices, id: \.self) { i in
                            TonalSlider(
                                name: Recipe.names[i], controlID: Recipe.icons[i], readout: recipe.value(i),
                                value: $recipe.values[i], range: -25...25, step: 1, active: active == i,
                                activate: { active = i },
                                reset: {
                                    active = i
                                    recipe.values[i] = 0
                                })
                        }
                        if recipe.film != .original {
                            TonalSlider(
                                name: recipe.film.rawValue, controlID: "filterStrength", readout: intensityText,
                                value: $recipe.intensity, range: 0...1, step: 0.01, active: active == nil,
                                activate: { active = nil },
                                reset: {
                                    active = nil
                                    recipe.intensity = 1
                                })
                        }
                    }
                }.scrollIndicators(.hidden)
                looks
                HStack(spacing: 12) {
                    Button(L10n.reset) {
                        recipe = Recipe()
                        active = 0
                    }
                    .buttonStyle(PhotoPill())
                    save.frame(maxWidth: .infinity)
                }
            }.frame(width: panel).padding(.trailing, gap).padding(.vertical, narrow ? 8 : 20)
        }
    }
    private func filmstrip(side: CGFloat) -> some View {
        PhotoStrip(
            assets: assets, indices: photoIndices, selected: index,
            size: CGSize(width: side, height: side), drafts: drafts, choose: select
        )
        .frame(height: side)
    }

    private var looks: some View {
        GeometryReader { geo in
            let capacity = max(2, min(4, Int((geo.size.width + 7) / 80)))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(order, id: \.self) { film in
                            let selected = recipe.film == film
                            Button {
                                if recipe.film != film { recipe.intensity = 1 }
                                recipe.film = film
                                active = film == .original ? 0 : nil
                            } label: {
                                Text(film.rawValue).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(PhotoPill(selected: selected, compact: true))
                            .containerRelativeFrame(.horizontal, count: capacity, spacing: 7)
                            .accessibilityAddTraits(selected ? .isSelected : []).id(film)
                        }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                .onChange(of: recipe.film, initial: true) { _, film in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        let index = order.firstIndex(of: film) ?? 0
                        let first = min(order.count - capacity, max(0, index - 1))
                        reader.scrollTo(order[first], anchor: .leading)
                    }
                }
            }
        }.frame(height: 44)
    }

    private var save: some View {
        Button {
            saving = true
            Task {
                defer { saving = false }
                guard let image = await Images.load(asset, size: 0),
                    let jpeg = await Develop.shared.jpeg(image, recipe)
                else {
                    library.message =
                        L10n.exportError
                    return
                }
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, data: jpeg, options: nil)
                        request.creationDate = asset.creationDate
                    }
                    if drafts.isEmpty {
                        close(index)
                    } else {
                        recipe = Recipe()
                        active = 0
                    }
                    library.message = L10n.saved
                } catch { library.message = error.localizedDescription }
            }
        } label: {
            Group {
                if saving { ProgressView().tint(PhotoStyle.canvas) } else { Text(L10n.save) }
            }.frame(minWidth: 55, maxWidth: wide ? .infinity : nil)
        }.buttonStyle(PhotoPill(filled: true))
            .fixedSize(horizontal: !wide, vertical: true)
            .disabled(original == nil || saving).opacity(original == nil ? 0.55 : 1)
            .accessibilityLabel(L10n.saveCopy)
    }
}
