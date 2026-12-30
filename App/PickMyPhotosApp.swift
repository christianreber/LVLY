import SwiftUI

@main struct PickMyPhotosApp: App {
    var body: some Scene { WindowGroup { LibraryView().preferredColorScheme(.dark).tint(.orange) } }
}
