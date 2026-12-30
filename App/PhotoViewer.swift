import Photos
import SwiftUI

struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let assets: [PHAsset]
    @Binding var index: Int
    let current: PHAsset
    let liked: Bool
    let allowDeletion: Bool
    let reviewSelection: Binding<Set<String>>?
    let perform: (MediaCommand) -> Void
    @State private var hidden = false
    @State private var information = false
    @State private var playback = ViewerPlayback()

    private var video: Bool { current.mediaType == .video }
    private var animation: Animation? { reduceMotion ? nil : .smooth(duration: 0.22) }

    var body: some View {
        ZStack {
            pages.ignoresSafeArea().zIndex(0)
            if !hidden {
                VStack(spacing: 0) {
                    header.controlSize(.large)
                    Spacer(minLength: 0)
                    VStack(spacing: 9) {
                        if video {
                            PlaybackBar(playback: playback)
                                .frame(maxWidth: 520).padding(.horizontal, 16)
                        }
                        if assets.count > 1 {
                            PhotoStrip(assets: assets, selected: index, size: CGSize(width: 30, height: 44)) {
                                index = $0
                            }.frame(height: 44)
                        }
                        toolbar
                    }
                    .padding(.bottom, 5)
                    .background(shade(top: false))
                }
                .zIndex(1).transition(.opacity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(hidden)
        .persistentSystemOverlays(hidden ? .hidden : .automatic)
        .onChange(of: index, initial: true) {
            if video { hidden = false }
            playback.show(video ? current : nil)
        }
        .onDisappear { playback.show(nil) }
        .onChange(of: phase) { if phase == .background { playback.pause() } }
        .onChange(of: information) { if information { playback.pause() } }
        .sheet(isPresented: $information) {
            ViewerInfo(asset: current).presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func shade(top: Bool) -> some View {
        LinearGradient(
            colors: [.black.opacity(0.66), .clear],
            startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top
        )
        .padding(top ? .bottom : .top, -28).ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 8) {
            RoundIcon(name: "chevron.left", label: L10n.back) { dismiss() }
            Spacer(minLength: 0)
            if let date = current.creationDate {
                VStack(spacing: 1) {
                    Text(date.formatted(.dateTime.day().month(.wide).year()))
                        .font(.subheadline.weight(.semibold))
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                }
                .lineLimit(1).minimumScaleFactor(0.72)
                .padding(.horizontal, 17).frame(minHeight: 44)
                .floatingControls(in: Capsule())
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            Menu {
                options
            } label: {
                Image(systemName: "ellipsis").font(.body.bold()).frame(width: 23, height: 29)
            }
            .buttonBorderShape(.circle).glassControl().tint(.white).accessibilityLabel(L10n.more)
            .accessibilityIdentifier("viewerMore")
        }.padding(.horizontal, 16).padding(.vertical, 6).background(shade(top: true))
    }

    @ViewBuilder private var options: some View {
        let actions = MediaCommand.options(for: current).filter { allowDeletion || $0 != .delete }
        ForEach(actions, id: \.self) { command in
            Button(role: command == .delete ? .destructive : nil) {
                perform(command)
            } label: {
                Label(command.title(for: current), systemImage: command.symbol(for: current))
            }.disabled(command.attributes(for: current).contains(.disabled))
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            if let reviewSelection {
                ReviewMark(id: current.localIdentifier, selection: reviewSelection)
                    .floatingControls(in: Circle())
                    .accessibilityIdentifier("viewerSelect")
            } else {
                action(.share).floatingControls(in: Circle())
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                action(.favorite)
                Button {
                    information = true
                } label: {
                    Image(systemName: "info.circle").frame(width: 46, height: 46).contentShape(Rectangle())
                }.accessibilityLabel(L10n.details)
                action(video ? .album : .filters)
            }.padding(.horizontal, 6).floatingControls(in: Capsule())
            Spacer(minLength: 0)
            if allowDeletion {
                action(.delete).floatingControls(in: Circle())
            } else {
                Color.clear.frame(width: 46, height: 46).allowsHitTesting(false)
            }
        }
        .font(.system(size: 21, weight: .regular)).buttonStyle(.plain)
        .padding(.horizontal, 14).frame(maxWidth: 560)
    }

    private func action(_ command: MediaCommand) -> some View {
        let filled = command == .favorite && liked
        return Button {
            perform(command)
        } label: {
            Image(systemName: command == .favorite ? (filled ? "heart.fill" : "heart") : command.symbol(for: current))
                .foregroundStyle(filled ? Color.red : Color.white)
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }.disabled(command.attributes(for: current).contains(.disabled))
            .accessibilityLabel(command == .favorite ? (filled ? L10n.unfavorite : L10n.favorite) : command.title(for: current))
            .accessibilityAddTraits(filled ? .isSelected : [])
    }

    private var pages: some View {
        ViewerPager(
            assets: assets, index: $index,
            player: playback.id == current.localIdentifier ? playback.player : nil,
            tap: { withAnimation(animation) { hidden.toggle() } },
            vertical: { down in
                if down { dismiss() } else { information = true }
            }
        )
        .contextMenu { options }
    }
}

private struct ViewerInfo: View {
    @Environment(\.dismiss) private var dismiss
    let asset: PHAsset
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Photo(asset: asset, size: 640, fit: true).frame(maxHeight: 165)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                if let name = PHAssetResource.assetResources(for: asset).first?.originalFilename {
                    Text(name).font(.headline).textSelection(.enabled)
                }
                if let date = asset.creationDate { Text(date.formatted(date: .long, time: .shortened)) }
                Text(
                    "\(asset.pixelWidth, format: .number.grouping(.never)) × \(asset.pixelHeight, format: .number.grouping(.never))"
                )
                .foregroundStyle(.secondary)
                if asset.mediaType == .video { Label(asset.durationLabel, systemImage: "video") }
            }.font(.subheadline).padding()
                .navigationTitle(L10n.details).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(L10n.done) { dismiss() } }
        }
    }
}
