import AVFoundation
import Photos
import SwiftUI

// Playback controls live outside the zoom surface. The video itself has no
// competing gesture recognizers, even while the player is buffering.
@MainActor @Observable final class ViewerPlayback {
    private(set) var id: String?
    private(set) var player: AVPlayer?
    private(set) var missing = false
    private(set) var playing = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    var muted = false { didSet { player?.isMuted = muted } }
    @ObservationIgnored private var request: PHImageRequestID?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var clock: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var transport: NSKeyValueObservation?

    func show(_ asset: PHAsset?) {
        guard id != asset?.localIdentifier else { return }
        generation = UUID()
        let ticket = generation
        if let request { Images.manager.cancelImageRequest(request) }
        request = nil
        if let clock { player?.removeTimeObserver(clock) }
        clock = nil
        transport = nil
        status = nil
        player?.pause()
        player = nil
        id = asset?.localIdentifier
        missing = false
        playing = false
        elapsed = 0
        duration = asset?.duration ?? 0
        guard let asset else { return }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        request = Images.manager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.request = nil
                guard let item else { self.missing = true; return }
                self.install(item, ticket: ticket)
            }
        }
    }

    private func install(_ item: AVPlayerItem, ticket: UUID) {
        let player = AVPlayer(playerItem: item)
        player.isMuted = muted
        self.player = player
        status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.missing = item.status == .failed
                if item.duration.seconds.isFinite, item.duration.seconds > 0 {
                    self.duration = item.duration.seconds
                }
            }
        }
        transport = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.playing = player.timeControlStatus != .paused
            }
        }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.generation == ticket, time.seconds.isFinite else { return }
                self.elapsed = max(0, time.seconds)
            }
        }
    }

    func pause() { player?.pause() }

    func toggle() {
        guard let player else { return }
        if player.timeControlStatus != .paused { pause(); return }
        if duration > 0, player.currentTime().seconds >= duration - 0.05 { player.seek(to: .zero) }
        player.play()
    }

    func seek(_ seconds: Double) {
        elapsed = min(max(seconds, 0), duration)
        player?.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600))
    }
}

struct PlaybackBar: View {
    let playback: ViewerPlayback
    @State private var seeking: Double?

    var body: some View {
        HStack(spacing: 6) {
            if playback.missing {
                Label(L10n.missingVideo, systemImage: "icloud.slash").font(.footnote)
                    .padding(.horizontal, 12).frame(minHeight: 44)
            } else if playback.player != nil {
                Button(action: playback.toggle) {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(playback.playing ? L10n.pause : L10n.play)
                .accessibilityIdentifier("videoPlay")
                Text(Duration.seconds(seeking ?? playback.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.caption.monospacedDigit())
                Slider(
                    value: Binding(
                        get: { seeking ?? min(playback.elapsed, playback.duration) },
                        set: { seeking = $0 }),
                    in: 0...max(0.01, playback.duration)
                ) { editing in
                    if !editing, let value = seeking {
                        playback.seek(value)
                        seeking = nil
                    }
                }
                .tint(.white).accessibilityLabel(L10n.position).accessibilityIdentifier("videoSeek")
                Text(Duration.seconds(max(0, playback.duration)).formatted(.time(pattern: .minuteSecond)))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { playback.muted.toggle() } label: {
                    Image(systemName: playback.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(playback.muted ? L10n.unmute : L10n.mute)
                .accessibilityIdentifier("videoMute")
            } else {
                ProgressView().frame(width: 44, height: 44)
            }
        }
        .onChange(of: playback.id) { seeking = nil }
        .buttonStyle(.plain).padding(.horizontal, 4)
        .floatingControls(in: Capsule())
    }
}
