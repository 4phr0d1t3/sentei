import AVFoundation
import SwiftUI
import TipKit

/// The one `Store`. Opened once, on first use.
enum Shared {
    static let opened = Result { try Store() }
}

@main
struct SenteiApp: App {
    @State private var opened = Shared.opened
    @Environment(\.scenePhase) private var phase

    init() {
        // Tips are shown once; iOS keeps which on the iPhone.
        try? Tips.configure()
        // Videos sound with the iPhone silenced too, as in Photos.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let store):
                // The lock reads the store: inside its environment.
                RootView()
                    .modifier(AppLock())
                    .environment(store)
                    .task { await finishPendingTips() }
                    // Access may have changed in the iPhone's Settings.
                    .onChange(of: phase) { _, now in
                        if now == .active { store.checkAccess() }
                    }
            case .failure(let error):
                ContentUnavailableView(
                    "Can't open your data",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription))
            }
        }
    }
}
