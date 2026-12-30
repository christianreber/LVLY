import AVKit
import Photos
import SwiftUI

enum PhotoZoomPosition {
    static func offset(viewport: CGSize, image: CGSize, from: CGFloat, to: CGFloat,
                       pan: CGSize, focus: CGPoint, drag: CGSize) -> CGSize {
        guard to > 1 else { return .zero }
        func axis(_ size: CGFloat, _ length: CGFloat, _ position: CGFloat, _ center: CGFloat, _ move: CGFloat) -> CGFloat {
            let limit = max(0, (length * to - size) / 2)
            let next = center + (position - center) * to / from + move
            return min(limit, max(-limit, next))
        }
        return CGSize(width: axis(viewport.width, image.width, pan.width, focus.x, drag.width),
                      height: axis(viewport.height, image.height, pan.height, focus.y, drag.height))
    }
}

struct Viewer: View {
    let model: Catalog
    let item: MacMedia

    var body: some View {
        Group {
            if model.inGroup && !model.editing {
                SeriesComparison(model: model, current: item)
            } else {
                // Keep an arrow-key target alive while the focused photo or player is replaced.
                ZStack {
                    PhotoPage(model: model, item: item).id(item.versionKey)
                }.focusable().focusEffectDisabled()
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
                  model.removal == nil else { return .ignored }
            if model.editing && (press.key == .upArrow || press.key == .downArrow) { return .ignored }
            model.move(press.key == .leftArrow || press.key == .upArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward, "\u{7F}"], phases: .down) { press in
            guard !model.editing, !model.inGroup, model.section != .kept, model.section != .dates,
                  press.modifiers.intersection([.control, .option, .shift]).isEmpty,
                  model.inspecting == item.id else { return .ignored }
            model.requestRemoval([item])
            return .handled
        }
    }
}

struct ViewerTitle: View {
    let model: Catalog
    let item: MacMedia

    var body: some View {
        let items = model.visible
        let position = (model.position(item.id, in: items) ?? 0) + 1
        let category = model.inGroup ? L10n.series : model.section.title
        let date = item.capture?.label(upTo: .day)
        let title = [date, item.file?.url.lastPathComponent].compactMap { $0 }.joined(separator: "  ·  ")
        HStack(spacing: 12) {
            RoundButton(symbol: "chevron.left", label: L10n.back, action: model.back)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(category) · \(position.formatted()) / \(items.count.formatted())")
                    .photoCaption().foregroundStyle(.white.opacity(0.78))
                ViewThatFits(in: .horizontal) {
                    if !title.isEmpty { Text(title).fixedSize() }
                    Text(date ?? item.title)
                }.font(.system(size: 17, weight: .medium)).tracking(-0.2).help(item.title)
            }.lineLimit(1).truncationMode(.middle).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
        }
    }
}

private struct PhotoPage: View {
    @Bindable var model: Catalog
    let item: MacMedia
    @State private var original: NSImage?
    @State private var rendered: NSImage?
    @State private var player: AVPlayer?
    @State private var unavailable = false
    @State private var preview: NSImage?
    @State private var attempt = 0
    @State private var suggestion: PhotoSuggestion?
    @State private var previous: Recipe?
    @State private var histogram = [Double]()
    @State private var before = false
    @State private var fitted = false
    @State private var hidden = false
    @State private var active: Int? = 0
    @State private var order = Film.allCases
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var translation = CGSize.zero
    @FocusState private var focused: Bool
    private var recipe: Recipe {
        get { model.recipes[item.id] ?? Recipe() }
        nonmutating set {
            model.recipes[item.id] = newValue == Recipe() ? nil : newValue
            before = false
        }
    }
    private var editing: Bool { model.editing && !item.movie }
    private var scale: CGFloat { max(1, min(8, zoom * (pinch?.magnification ?? 1))) }
    private var selected: Bool { model.selected.contains(item.id) }

    var body: some View {
        GeometryReader { geo in
            if editing {
                HStack(spacing: 26) {
                    imageWithControls
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .padding(.leading, 14).padding(.vertical, 12)
                    editor(height: geo.size.height)
                        .frame(width: min(460, max(340, geo.size.width * 0.37)))
                        .padding(.trailing, 28)
                }
            } else {
                imageWithControls
            }
        }
        .task(id: attempt) {
            preview = cachedPreview(item)
            focused = true
            unavailable = false
            if item.movie {
                let value = await item.player()
                guard !Task.isCancelled else { return }
                player = value
                unavailable = value == nil
            } else {
                if preview == nil, item.asset != nil {
                    let small = await item.image(edge: 480)
                    guard !Task.isCancelled else { return }
                    preview = small
                }
                let photo = await item.displayImage()
                guard !Task.isCancelled else { return }
                original = photo
                unavailable = photo == nil
            }
        }
        .task(id: original != nil && model.editing) {
            guard let original, model.editing, suggestion == nil else { return }
            let result = await PhotoAdvisor.shared.suggest(original)
            guard !Task.isCancelled else { return }
            suggestion = result
            if recipe == Recipe(), let result { order = result.films }
        }
        .task(id: RenderKey(recipe: recipe, loaded: original != nil, editing: editing)) {
            guard let original else { return }
            if recipe == Recipe() {
                rendered = nil
            } else {
                try? await Task.sleep(for: .milliseconds(35))
                guard !Task.isCancelled else { return }
                let preview = await Develop.shared.render(original, recipe, edge: Develop.interactiveEdge)
                guard !Task.isCancelled else { return }
                rendered = preview
                try? await Task.sleep(for: Develop.settleDelay)
                guard !Task.isCancelled else { return }
                let settled = await Develop.shared.render(original, recipe, edge: 3000)
                guard !Task.isCancelled else { return }
                rendered = settled
            }
            guard editing else { return }
            let bars = await Develop.shared.histogram(rendered ?? original)
            if !Task.isCancelled { histogram = bars }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard editing, model.removal == nil, !model.saving, !press.modifiers.contains(.command) else { return .ignored }
            let step = press.key == .upArrow ? 1.0 : -1.0
            if let active { recipe.values[active] = min(25, max(-25, recipe.values[active] + step)) }
            else { recipe.intensity = min(1, max(0, recipe.intensity + step * 0.01)) }
            previous = nil
            return .handled
        }
        .onDisappear { player?.pause() }
        .onChange(of: recipe.turns, initial: true) {
            if recipe.turns != 0 { fitted = true }
            changeZoom(1)
            previous = nil
        }
        .onChange(of: model.editing) {
            before = false
            changeZoom(1)
            focused = true
        }
    }

    private struct RenderKey: Equatable { let recipe: Recipe; let loaded: Bool; let editing: Bool }

    private func changeZoom(_ value: CGFloat, at point: CGPoint? = nil, in size: CGSize = .zero) {
        if !item.movie { model.inspectionZoom.set(value); return }
        let target = min(8, max(1, value))
        let next = point.map { offset(in: size, factor: target, anchor: $0) } ?? .zero
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
            zoom = target
            pan = next
        }
    }

    private func offset(in size: CGSize, factor: CGFloat, anchor: CGPoint? = nil, drag: CGSize = .zero) -> CGSize {
        let image = before ? original : rendered ?? original ?? preview
        let ratio = (image?.size.width ?? size.width) / max(1, image?.size.height ?? size.height)
        let aspect = size.width / max(1, size.height)
        let fill = editing && !fitted && max(aspect / ratio, ratio / aspect) < 1.48
        let width = fill ? max(size.width, size.height * ratio) : min(size.width, size.height * ratio)
        let height = width / max(0.001, ratio)
        let focus = anchor.map { CGPoint(x: $0.x - size.width / 2, y: $0.y - size.height / 2) } ?? .zero
        return PhotoZoomPosition.offset(viewport: size, image: CGSize(width: width, height: height),
                                        from: zoom, to: factor, pan: pan, focus: focus, drag: drag)
    }

    private var imageWithControls: some View {
        ZStack {
            stage
            if !hidden || editing {
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    if editing && !before && !fitted, let suggestion {
                        advice(suggestion).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).padding(.bottom, 12)
                    } else if model.section == .review && !editing, let reason = model.ranking.reasons[item.id] {
                        Text(reason).font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                            .floatingControls(in: Capsule()).padding(.bottom, 12)
                    }
                    if !before && model.visible.count > 1 {
                        Filmstrip(model: model, current: item.id)
                    }
                    if !editing {
                        controls.padding(.top, 12)
                    }
                }.padding(.bottom, 17)
            }
        }
        .background(.black)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ViewerTitle(model: model, item: item)
            Spacer(minLength: 4)
            if editing {
                if recipe != Recipe() {
                    Button(before ? L10n.preview : L10n.before) { before.toggle() }.buttonStyle(GlassButton())
                        .accessibilityAddTraits(before ? .isSelected : [])
                }
                RoundButton(symbol: fitted ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                            label: fitted ? L10n.zoomIn : L10n.fit) { changeZoom(1); fitted.toggle() }
            } else {
                RoundButton(symbol: "calendar", label: mac("adjustDate")) { model.editDates([item]) }
                    .disabled(model.resolvingDates)
                let enlarged = item.movie ? scale > 1 : model.inspectionZoom.enlarged
                RoundButton(symbol: enlarged ? "minus.magnifyingglass" : "plus.magnifyingglass",
                            label: enlarged ? L10n.fit : L10n.zoomIn) { changeZoom(enlarged ? 1 : 2.5) }
                if let file = item.file {
                    RoundButton(symbol: "folder", label: mac("finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }
                    ShareLink(item: file.url) { shareIcon }.buttonStyle(.plain)
                } else {
                    RoundButton(symbol: "rectangle.stack.badge.plus", label: L10n.newAlbum) {
                        model.album = ""; model.creatingAlbum = true
                    }
                    if let original, let asset = item.asset {
                        ShareLink(item: PhotoTransfer(asset: asset),
                                  preview: SharePreview(item.title, image: Image(nsImage: original))) { shareIcon }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.leading, 92).padding(.trailing, 18).frame(height: 76)
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 120).allowsHitTesting(false)
        }
    }

    private var shareIcon: some View {
        Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .medium))
            .frame(width: 40, height: 40).contentShape(Circle()).floatingControls(in: Circle())
            .accessibilityLabel(L10n.share).help(L10n.share)
    }

    private var stage: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let player {
                    VideoPlayer(player: player).padding(.top, 72).padding(.bottom, 158)
                        .scaleEffect(scale)
                        .offset(offset(in: geo.size, factor: scale, anchor: pinch?.startLocation, drag: translation))
                        .contentShape(Rectangle())
                        .simultaneousGesture(MagnifyGesture()
                            .updating($pinch) { value, state, _ in state = value }
                            .onEnded { value in
                                let next = min(8, max(1, zoom * value.magnification))
                                pan = offset(in: geo.size, factor: next, anchor: value.startLocation)
                                zoom = next
                            })
                        .simultaneousGesture(DragGesture(minimumDistance: 7)
                            .updating($translation) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                if zoom > 1 { pan = offset(in: geo.size, factor: zoom, drag: value.translation) }
                            })
                        .onTapGesture(count: 2) { point in changeZoom(zoom > 1 ? 1 : 2.5, at: point, in: geo.size) }
                } else if let original = original ?? preview {
                    InspectPhoto(item: item, preview: before ? original : rendered ?? original,
                                 zoom: model.inspectionZoom, fill: editing && !fitted,
                                 recipe: before ? Recipe() : recipe, swipe: model.move) {
                        if editing { changeZoom(1); fitted.toggle() } else { hidden.toggle() }
                    }
                }
                if player == nil && original == nil {
                    LoadingStatus(item: item, failed: unavailable, hasPreview: preview != nil) { attempt += 1 }
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .clipped().focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.space) {
            if let player { player.rate == 0 ? player.play() : player.pause() }
            else { model.back() }
            return .handled
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            RoundButton(symbol: "chevron.left", label: mac("previous")) { model.move(-1) }
                .disabled(item.id == model.visible.first?.id)
            HStack(spacing: 7) {
                Button { model.toggleSelection(item.id) } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? PhotoStyle.accent : .white)
                }.help(selected ? L10n.deselect : L10n.select).accessibilityLabel(selected ? L10n.deselect : L10n.select)
                Button { model.favorite(item) } label: {
                    Image(systemName: model.liked(item) ? "heart.fill" : "heart")
                        .foregroundStyle(model.liked(item) ? .red : .white)
                }.help(model.liked(item) ? L10n.unfavorite : L10n.favorite).accessibilityLabel(L10n.favorite)
                if !item.movie {
                    rotationButtons
                    Button { model.editing = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }.help(L10n.filter).accessibilityLabel(L10n.filter)
                }
                if model.canKeep {
                    Button(model.section == .kept ? L10n.reviewAgain : L10n.keep) { model.keep([item]) }
                        .font(.system(size: 14, weight: .medium))
                }
                if model.section != .kept {
                    Button { model.requestRemoval([item]) } label: { Image(systemName: "trash") }
                        .disabled(!item.removable).help(L10n.delete).accessibilityLabel(L10n.delete)
                }
            }.buttonStyle(IconButton()).font(.system(size: 19, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 46).floatingControls(in: Capsule())
            RoundButton(symbol: "chevron.right", label: mac("next")) { model.move(1) }
                .disabled(item.id == model.visible.last?.id)
        }
    }

    private func advice(_ suggestion: PhotoSuggestion) -> some View {
        Button {
            if let previous { recipe = previous; self.previous = nil }
            else { previous = recipe; recipe = recipe.applying(suggestion.recipe) }
            active = recipe.film == .original ? 0 : nil
        } label: {
            HStack(spacing: 9) {
                if previous != nil {
                    Image(systemName: "arrow.uturn.backward")
                    Text(L10n.undo)
                } else {
                    Image(nsImage: suggestion.preview).resizable().scaledToFill()
                        .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Label(suggestion.recipe.film.rawValue, systemImage: "sparkles")
                        Text(suggestion.reason).font(.callout).foregroundStyle(.white.opacity(0.8))
                    }
                }
            }.font(.system(size: 14, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                .padding(.leading, previous == nil ? 5 : 14).padding(.trailing, 14)
                .frame(height: previous == nil ? 50 : 42)
                .floatingControls(in: RoundedRectangle(cornerRadius: previous == nil ? 15 : 21))
        }.buttonStyle(.plain)
            .accessibilityLabel(previous == nil ? L10n.applySuggestion(suggestion.reason) : L10n.undoSuggestion)
    }

    private var dimensions: CGSize? {
        guard let size = item.asset.map({ CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }) ?? original?.size
        else { return nil }
        return recipe.swapsAxes ? CGSize(width: size.height, height: size.width) : size
    }

    private var rotationButtons: some View {
        ForEach(PhotoTurn.allCases, id: \.self) { turn in
            Button {
                before = false
                model.rotate(item, turn)
            } label: {
                Image(systemName: turn.symbol)
            }.accessibilityLabel(turn.title).help(turn.title)
        }
    }

    private func editor(height: CGFloat) -> some View {
        let spacing = max(3, min(26, (height - 605) / 6))
        return VStack(spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.adjust).photoCaption().foregroundStyle(PhotoStyle.subtle)
                            Text(L10n.lightColor).font(.system(size: 24, weight: .semibold)).tracking(-0.65)
                        }
                        Spacer(minLength: 4)
                        if let size = dimensions {
                            Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                                .font(.system(size: 12)).foregroundStyle(PhotoStyle.subtle).padding(.bottom, 3)
                        }
                    }
                    LuminanceGraph(samples: histogram).frame(height: height < 620 ? 35 : 62).padding(.vertical, 4)
                    ForEach(Recipe.names.indices, id: \.self) { i in
                        TonalSlider(name: Recipe.names[i], controlID: Recipe.icons[i], readout: recipe.value(i),
                            value: Binding(get: { recipe.values[i] }, set: { recipe.values[i] = $0; previous = nil }),
                            range: -25...25, step: 1, active: active == i, activate: { active = i },
                            reset: { recipe.values[i] = 0; active = i; previous = nil })
                    }
                    if recipe.film != .original {
                        TonalSlider(name: recipe.film.rawValue, controlID: "filterStrength",
                            readout: recipe.intensity.formatted(.percent.precision(.fractionLength(0))),
                            value: Binding(get: { recipe.intensity }, set: { recipe.intensity = $0; previous = nil }),
                            range: 0...1, step: 0.01, active: active == nil, activate: { active = nil },
                            reset: { recipe.intensity = 1; active = nil; previous = nil })
                    }
                }
            }.scrollIndicators(.hidden)
            looks
            HStack(spacing: 12) {
                HStack(spacing: 4) { rotationButtons }
                    .buttonStyle(IconButton()).font(.system(size: 17, weight: .medium))
                    .padding(.horizontal, 6).frame(height: 42).floatingControls(in: Capsule())
                Button(L10n.cancel) { model.cancelEditing() }.buttonStyle(PhotoPill())
                Button { model.finishEditing() } label: {
                    Text(L10n.done).frame(maxWidth: .infinity)
                }.buttonStyle(PhotoPill(filled: true, compact: true))
            }
        }.padding(.vertical, height < 620 ? 12 : 24)
    }

    private var looks: some View {
        HStack(spacing: 7) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(order, id: \.self) { film in
                            Button { select(film) } label: { Text(film.rawValue).frame(maxWidth: .infinity) }
                                .buttonStyle(PhotoPill(selected: recipe.film == film, compact: true))
                                .containerRelativeFrame(.horizontal, count: 4, spacing: 7).id(film)
                        }
                    }.scrollTargetLayout()
                }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                    .onChange(of: recipe.film, initial: true) { _, film in
                        reader.scrollTo(film, anchor: .center)
                    }
            }
            Menu {
                Button(L10n.reset) { recipe = Recipe(); active = 0; previous = nil }
                Button(L10n.saveCopy) { model.saveCopy(item, recipe) }
                    .disabled(original == nil)
                Divider()
                ForEach(order, id: \.self) { film in
                    Button(film.rawValue) { select(film) }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2).frame(width: 32, height: 40)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.white).accessibilityLabel(L10n.more)
        }.frame(height: 44)
    }

    private func select(_ film: Film) {
        if recipe.film != film { recipe.intensity = 1 }
        recipe.film = film
        active = film == .original ? 0 : nil
        previous = nil
    }
}

private struct IconButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minWidth: 36, minHeight: 40).contentShape(Rectangle())
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.5 : 1)
    }
}

struct Filmstrip: View {
    let model: Catalog
    let current: String

    var body: some View {
        let comparing = model.inGroup && !model.editing
        // All shots must be reachable without moving the comparison to a new photo.
        let items = comparing ? model.visible[...] : model.neighbors(current)
        let side: CGFloat = comparing ? 64 : 51
        let spacing: CGFloat = 7
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: spacing) {
                    ForEach(items) { photo in
                        ZStack(alignment: .topTrailing) {
                            Button { model.choose(photo) } label: {
                                Thumbnail(item: photo, edge: 144)
                                    .frame(width: side, height: side)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(.white.opacity(current == photo.id ? 1 : 0.12), lineWidth: 2))
                                    .overlay(alignment: .bottom) {
                                        if model.recipes[photo.id] != nil {
                                            Circle().fill(.white).frame(width: 5, height: 5).shadow(radius: 2).padding(5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(photo.title)
                            .accessibilityLabel(photo.title)
                            .accessibilityAddTraits(current == photo.id ? .isSelected : [])
                            if comparing { keepButton(photo) }
                        }.id(photo.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: current, initial: true) { reader.scrollTo(current, anchor: .center) }
        }
        .frame(maxWidth: max(1, CGFloat(min(7, items.count)) * (side + spacing) - spacing)).frame(height: side)
        .padding(8).floatingControls(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func keepButton(_ photo: MacMedia) -> some View {
        let locked = !photo.removable
        let kept = model.keeps(photo)
        let label = locked ? L10n.keepProtected : (kept ? L10n.unmarkKeep : L10n.chooseKeep)
        return Button { model.toggleKeep(photo) } label: {
            Image(systemName: locked ? "lock.circle.fill" : kept ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .medium))
                .symbolRenderingMode(.palette).foregroundStyle(.white, locked ? .black.opacity(0.65) : PhotoStyle.accent)
                .background(.black.opacity(0.36), in: Circle()).shadow(radius: 2)
                // The center of the thumbnail remains a preview target.
                .frame(width: 34, height: 34).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(locked).help(label)
        .accessibilityLabel(photo.title + ", " + label)
        .accessibilityAddTraits(kept && !locked ? .isSelected : [])
    }
}

struct LoadingStatus: View {
    let item: MacMedia
    let failed: Bool
    let hasPreview: Bool
    let retry: () -> Void

    var body: some View {
        if failed {
            VStack(spacing: 10) {
                Label(mac(hasPreview ? "previewOnly" : "originalError"), systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(mac(item.asset == nil ? "unavailable" : "cloudHint"))
                    .multilineTextAlignment(.center)
                Button(mac("retry"), action: retry).buttonStyle(GlassButton())
            }
            .padding(20).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
        } else if hasPreview {
            ProgressView().controlSize(.small).padding(10).background(.black.opacity(0.48), in: Circle())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).padding(20)
                .allowsHitTesting(false)
        } else {
            ProgressView()
        }
    }
}
