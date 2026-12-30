import AVFoundation
import Photos
import SwiftUI

enum MediaCommand: CaseIterable {
    case share, favorite, album, filters, rotateLeft, rotateRight, delete

    static func options(for asset: PHAsset) -> [Self] {
        allCases.filter { asset.mediaType == .image || ![.filters, .rotateLeft, .rotateRight].contains($0) }
    }

    func title(for asset: PHAsset) -> String {
        switch self {
        case .share: L10n.share
        case .favorite: asset.isFavorite ? L10n.unfavorite : L10n.favorite
        case .album: L10n.addToAlbum
        case .filters: L10n.filter
        case .rotateLeft: L10n.rotateLeft
        case .rotateRight: L10n.rotateRight
        case .delete: asset.mediaType == .video ? L10n.deleteVideo : L10n.deletePhoto
        }
    }

    func symbol(for asset: PHAsset) -> String {
        switch self {
        case .share: "square.and.arrow.up"
        case .favorite: asset.isFavorite ? "heart.slash" : "heart"
        case .album: "rectangle.stack.badge.plus"
        case .filters: "slider.horizontal.3"
        case .rotateLeft: PhotoTurn.left.symbol
        case .rotateRight: PhotoTurn.right.symbol
        case .delete: "trash"
        }
    }

    func attributes(for asset: PHAsset) -> UIMenuElement.Attributes {
        switch self {
        case .delete: asset.canDelete ? .destructive : [.disabled, .destructive]
        case .favorite: asset.canPerform(.properties) ? [] : .disabled
        default: []
        }
    }
}

struct MediaPreview: View {
    let asset: PHAsset
    static func size(for asset: PHAsset) -> CGSize {
        let w = CGFloat(max(1, asset.pixelWidth))
        let h = CGFloat(max(1, asset.pixelHeight))
        let scale = min(420 / w, 470 / h)
        return CGSize(width: w * scale, height: h * scale)
    }

    var body: some View {
        Photo(asset: asset, size: 1152, fit: true)
            .overlay(alignment: .bottomTrailing) {
                if asset.mediaType == .video {
                    Label(asset.durationLabel, systemImage: "play.fill")
                        .font(.caption.bold()).padding(8).background(.thinMaterial, in: Capsule()).padding()
                }
            }.ignoresSafeArea()
    }
}

struct MediaSheet: Identifiable {
    let id = UUID()
    enum Content {
        case albums(PHAsset)
        case photo(UIImage)
        case video(URL)
    }
    let content: Content
}

@MainActor @Observable final class MediaActions {
    var sheet: MediaSheet?
    private var temporaryVideo: URL?
    func cleanUp() {
        if let temporaryVideo { try? FileManager.default.removeItem(at: temporaryVideo) }
        temporaryVideo = nil
    }

    func perform(
        _ command: MediaCommand, _ asset: PHAsset, in model: Library, sourceReview: Review? = nil,
        edit: (PhotoTurn?) -> Void, deleted: @escaping () -> Void = {}
    ) {
        guard !model.saving else { return }
        switch command {
        case .filters: edit(nil)
        case .rotateLeft: edit(.left)
        case .rotateRight: edit(.right)
        case .delete: Task { if await model.delete([asset], in: sourceReview) { deleted() } }
        case .favorite:
            Task { await model.toggleFavorite(asset) }
        case .album: sheet = MediaSheet(content: .albums(asset))
        case .share: Task { await share(asset, model: model) }
        }
    }

    // Share only the current rendition, including any edits made in Photos.
    private func share(_ asset: PHAsset, model: Library) async {
        guard !model.saving else { return }
        model.saving = true
        defer { model.saving = false }
        if asset.mediaType == .image {
            if let image = await Images.load(asset, size: 0) {
                sheet = MediaSheet(content: .photo(image))
                return
            }
        } else {
            let session: AVAssetExportSession? = await withCheckedContinuation { result in
                let options = PHVideoRequestOptions()
                options.version = .current
                options.isNetworkAccessAllowed = false
                Images.manager.requestExportSession(
                    forVideo: asset, options: options,
                    exportPreset: AVAssetExportPresetHighestQuality
                ) { session, _ in
                    result.resume(returning: session)
                }
            }
            if let session {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                    UUID().uuidString + ".mov")
                do {
                    try await session.export(to: url, as: .mov)
                    temporaryVideo = url
                    sheet = MediaSheet(content: .video(url))
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    model.message = L10n.videoError(error.localizedDescription)
                }
                return
            }
        }
        model.message = L10n.missing
    }
}

struct MediaSheetView: View {
    let sheet: MediaSheet
    @Environment(Library.self) var model
    @Environment(\.dismiss) var dismiss
    @State private var albums: [PHAssetCollection] = []
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        switch sheet.content {
        case .photo(let photo): ShareSheet(item: photo)
        case .video(let file): ShareSheet(item: file)
        case .albums(let asset):
            NavigationStack {
                List {
                    Button {
                        creating = true
                    } label: {
                        Label(L10n.newAlbum, systemImage: "plus")
                    }
                    ForEach(albums, id: \.localIdentifier) { album in
                        Button {
                            dismiss()
                            Task {
                                await model.change {
                                    PHAssetCollectionChangeRequest(for: album)?.addAssets([asset] as NSArray)
                                }
                            }
                        } label: {
                            Label(album.localizedTitle ?? L10n.album, systemImage: "rectangle.stack")
                        }
                    }
                }.navigationTitle(L10n.addToAlbum).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(L10n.cancel) { dismiss() } }
                    .task {
                        let result = PHAssetCollection.fetchAssetCollections(
                            with: .album, subtype: .any, options: nil)
                        albums = result.objects(at: IndexSet(integersIn: 0..<result.count))
                            .filter { $0.canPerform(.addContent) }
                    }
                    .alert(L10n.newAlbum, isPresented: $creating) {
                        TextField(L10n.albumName, text: $name)
                        Button(L10n.create) {
                            dismiss()
                            Task { await model.createAlbum([asset], title: name) }
                        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button(L10n.cancel, role: .cancel) {}
                    }
            }.presentationDetents([.medium, .large])
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let item: Any
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
