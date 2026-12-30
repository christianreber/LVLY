import Sparkle
import SwiftUI

@MainActor
final class Updates: ObservableObject {
    private let controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false

    init() {
        // Debug builds and source snapshots have no production update channel.
        #if DEBUG
        controller = nil
        #else
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        do {
            try controller.updater.start()
        } catch {
            self.controller = nil
            return
        }
        self.controller = controller
        // Check before Sparkle schedules its next cycle, only once per process.
        if controller.updater.automaticallyChecksForUpdates {
            controller.updater.checkForUpdatesInBackground()
        }
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(controller.updater.publisher(for: \.automaticallyDownloadsUpdates))
            .map { $0 && $1 }.assign(to: &$automatic)
        #endif
    }

    var enabled: Bool { controller != nil }
    func check() { controller?.checkForUpdates(nil) }

    func setAutomatic(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }
}
