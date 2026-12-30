import AppKit
import Photos
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var catalog: Catalog?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let catalog, catalog.hasDraft || catalog.busy else { return .terminateNow }
        if !catalog.busy { catalog.finishEditing() }
        Task {
            while catalog.busy { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: !catalog.hasDraft && catalog.notice == nil)
        }
        return .terminateLater
    }
}

@main
struct LVLYDesktop: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var updates = Updates()
    @State private var model = Catalog()

    var body: some Scene {
        Window("LVLY", id: "main") {
            Desktop(model: model)
                .onAppear { delegate.catalog = model }
                .onDisappear {
                    if model.hasDraft && !model.saving { model.finishEditing() }
                }
                .frame(minWidth: 880, minHeight: 580)
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                if updates.enabled {
                    Button(mac("checkUpdates"), action: updates.check).disabled(!updates.canCheck)
                    Toggle(mac("autoUpdates"), isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                }
            }
            CommandGroup(replacing: .newItem) {
                Button(mac("folder")) { model.chooseFolder() }.keyboardShortcut("o").disabled(model.saving)
                Button(mac("photos")) { model.photos() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button(mac("refresh")) { model.refresh() }.keyboardShortcut("r")
                    .disabled(!model.active || model.saving)
            }
            CommandGroup(after: .toolbar) {
                Button(L10n.cleanup) { model.cleanup = true }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!model.canZoomGrid || model.saving || model.selectingItems || model.removal != nil)
                Button(L10n.zoomIn) {
                    if model.viewingPhoto { model.inspectionZoom.set(model.inspectionZoom.scale * 1.5) }
                    else { model.zoomGrid(inward: true) }
                }.keyboardShortcut("+").disabled(!model.viewingPhoto && (!model.canZoomGrid || model.gridSize >= Catalog.maximumEdge))
                Button(mac("smaller")) {
                    if model.viewingPhoto { model.inspectionZoom.set(model.inspectionZoom.scale / 1.5) }
                    else { model.zoomGrid(inward: false) }
                }.keyboardShortcut("-").disabled(!model.viewingPhoto && (!model.canZoomGrid || model.gridSize <= Catalog.minimumEdge))
                Divider()
                let item = model.commandItem
                Button(item.map(model.liked) == true ? L10n.unfavorite : L10n.favorite) {
                    if let item = model.commandItem { model.favorite(item) }
                }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(item == nil)
                Button(mac("editPhoto")) {
                    if let item = model.commandItem { model.open(item, edit: true) }
                }.keyboardShortcut("e").disabled(item?.movie != false)
                Button(L10n.keep) {
                    if let item = model.commandItem { model.keep([item]) }
                }.keyboardShortcut("k").disabled(!model.canKeep || model.inGroup || model.section == .kept || item == nil)
            }
        }
    }
}

struct Desktop: View {
    @Bindable var model: Catalog
    @Environment(\.undoManager) private var undo
    @Environment(\.scenePhase) private var phase
    @State private var showProgress = false
    private enum Source { case photos, folder }
    @FocusState private var welcomeFocused: Bool
    @State private var source: Source?
    @State private var repeatGuard: Any?

    private var content: some View {
        Group {
            if model.active {
                Group {
                    if let id = model.inspecting, let item = model.byID[id] {
                        Viewer(model: model, item: item)
                    } else if model.cleanup {
                        CleanupList(model: model)
                    } else {
                        Browser(model: model)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .toolbar(removing: .title)
                .background(PhotoStyle.canvas.ignoresSafeArea())
                .onExitCommand { model.goBack() }
            } else {
                welcome
            }
        }
        .background(Color(white: 0.045))
        .onAppear { model.editUndo = undo }
        .onChange(of: undo) { model.editUndo = undo }
        .disabled(model.busy)
        .task(id: model.busy) {
            showProgress = false
            guard model.busy else { return }
            try? await Task.sleep(for: .milliseconds(280))
            if !Task.isCancelled { showProgress = true }
        }
        .overlay {
            if model.busy && showProgress { ProgressView().padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) }
        }
        .onChange(of: model.library?.version) { if model.library != nil { model.updatePhotos() } }
        .onChange(of: model.library?.authorization) {
            if model.library?.authorized == false { model.updatePhotos() }
        }
        .onChange(of: model.inspecting != nil) { model.library?.prioritizeViewer(model.inspecting != nil) }
        .onChange(of: phase) {
            if phase == .active, let library = model.library,
               PHPhotoLibrary.authorizationStatus(for: .readWrite) != library.authorization { library.reload() }
        }
        .onOpenURL { url in
            if url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { model.scan(url) }
        }
    }

    var body: some View {
        content
        .sheet(item: $model.dateSelection) { selection in
            DateEditor(selection: selection) { changes in
                model.dateSelection = nil
                model.applyDates(changes, undo: undo)
            }
        }
        .alert("LVLY", isPresented: Binding(get: { model.notice != nil || model.library?.message != nil }, set: {
            if !$0 { model.notice = nil; model.library?.message = nil }
        })) {
            Button(L10n.ok) { model.notice = nil; model.library?.message = nil }
        } message: { Text(model.notice ?? model.library?.message ?? "") }
        .onChange(of: model.removal?.id) { guardReturn(model.removal != nil) }
        .onDisappear { guardReturn(false) }
        .alert(model.folder == nil ? mac("deletePhotos") : mac("trash"),
            isPresented: Binding(get: { model.removal != nil }, set: { if !$0 { model.removal = nil } }),
            presenting: model.removal) { batch in
                Button(L10n.deleteCount(batch.items.count), role: .destructive) { model.remove(batch) }
                    .keyboardShortcut(.defaultAction)
                Button(L10n.cancel, role: .cancel) {}.keyboardShortcut(.cancelAction)
            } message: { batch in
                let names = batch.items.prefix(3).map(\.title).joined(separator: "\n")
                Text((model.folder == nil ? mac("photosWarning") : mac("trashWarning")) + "\n\n" + names
                    + (batch.items.count > 3 ? "\n…" : ""))
            }
        .alert(L10n.newAlbum, isPresented: $model.creatingAlbum) {
            TextField(L10n.albumName, text: $model.album)
            Button(L10n.cancel, role: .cancel) {}
            Button(L10n.create) {
                let targets = model.actionItems.compactMap(\.asset)
                let name = model.album.trimmingCharacters(in: .whitespacesAndNewlines)
                if let library = model.library { Task { await library.createAlbum(targets, title: name) } }
            }.disabled(model.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func guardReturn(_ enabled: Bool) {
        if let repeatGuard { NSEvent.removeMonitor(repeatGuard); self.repeatGuard = nil }
        guard enabled else { return }
        repeatGuard = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { (event: NSEvent) -> NSEvent? in
            if event.isARepeat, event.window?.sheetParent != nil, [36, 76].contains(Int(event.keyCode)) { return nil }
            return event
        }
    }

    private func sourceOutline(_ option: Source) -> some View {
        Capsule().strokeBorder(.orange, lineWidth: 2)
            .opacity(welcomeFocused && source == option ? 1 : 0).allowsHitTesting(false)
    }

    private static let cover = Bundle.main.url(forResource: "Welcome", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))

    private var welcome: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                if let cover = Self.cover {
                    Image(nsImage: cover).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
                LinearGradient(colors: [.black.opacity(0.06), .black.opacity(0.14), .black.opacity(0.94)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 15) {
                    Text("LVLY").font(.system(size: 66, weight: .semibold)).tracking(-2)
                    Text(mac("welcome")).font(.system(size: 21, weight: .medium))
                    HStack(spacing: 12) {
                        Button { model.photos() } label: { Label(mac("photos"), systemImage: "photo.on.rectangle") }
                            .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            .overlay(sourceOutline(.photos))
                        Button { model.chooseFolder() } label: { Label(mac("folder"), systemImage: "folder") }
                            .overlay(sourceOutline(.folder))
                    }
                    .controlSize(.extraLarge).padding(.top, 12)
                    .focusable().focused($welcomeFocused).focusEffectDisabled()
                    .onAppear { welcomeFocused = true }
                    .onKeyPress(.leftArrow) { source = .photos; return .handled }
                    .onKeyPress(.rightArrow) { source = .folder; return .handled }
                    .onKeyPress(.return, phases: .down) { _ in
                        guard let source else { return .ignored }
                        if source == .photos { model.photos() } else { model.chooseFolder() }
                        return .handled
                    }
                    Text(mac("local")).foregroundStyle(.white.opacity(0.72)).font(.callout)
                }.padding(52)
            }
        }
        .ignoresSafeArea()
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
    }
}

extension Catalog {
    var actionItems: [MacMedia] {
        if let inspecting, let item = byID[inspecting] { return [item] }
        return selected.compactMap { byID[$0] }
    }

    func copySelection() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = mac("copy")
        let items = actionItems.compactMap(\.file)
        guard !items.isEmpty, panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached {
                    let output = url.appendingPathComponent("LVLY – \(UUID().uuidString.prefix(6))", isDirectory: true)
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                    for item in items {
                        guard item.unchanged() else { throw DesktopError.changed }
                        var target = output.appendingPathComponent(item.url.lastPathComponent)
                        var n = 1
                        while FileManager.default.fileExists(atPath: target.path) {
                            n += 1
                            target = output.appendingPathComponent(item.url.deletingPathExtension().lastPathComponent
                                + " \(n)." + item.url.pathExtension)
                        }
                        try FileManager.default.copyItem(at: item.url, to: target)
                    }
                }.value
                notice = mac("copied")
            } catch { notice = error.localizedDescription }
        }
    }
}
