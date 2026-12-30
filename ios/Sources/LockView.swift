import LocalAuthentication
import SwiftUI
import UIKit

/// With the lock on (Settings), the app asks for Face ID, Touch ID or the
/// passcode when it opens and when it comes back, and covers the data while
/// it is not in front (the app switcher shows the cover).
struct AppLock: ViewModifier {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var cover = LockCover()

    func body(content: Content) -> some View {
        content
            .task {
                if store.locked { cover.lock(store, ask: true) }
            }
            .onChange(of: phase) { _, now in
                guard store.locked else { return }
                switch now {
                case .background: cover.lock(store, ask: false)
                case .inactive: cover.show(store)
                case .active: cover.resume()
                @unknown default: break
                }
            }
    }
}

/// The cover, in a window of its own over everything (sheets and alerts
/// too), and asking to unlock.
@MainActor
final class LockCover {
    private var window: UIWindow?
    /// Locked until Face ID, Touch ID or the passcode says otherwise.
    private var locked = false
    /// Coming back from the background: ask once when active again.
    private var askWhenActive = false
    private var asking = false

    func lock(_ store: Store, ask: Bool) {
        locked = true
        show(store)
        if ask { unlock() } else { askWhenActive = true }
    }

    /// Covers the data; it stays until `resume` or an unlock.
    func show(_ store: Store) {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        let screen = LockScreen(ink: store.accent.ink) { [weak self] in self?.unlock() }
            .tint(store.accent)
        w.rootViewController = UIHostingController(rootView: screen)
        w.isHidden = false
        window = w
    }

    /// In front again: asks if it came from the background, else uncovers.
    func resume() {
        if locked {
            if askWhenActive {
                askWhenActive = false
                unlock()
            }
        } else if !asking {
            hide()
        }
    }

    func unlock() {
        guard !asking else { return }
        let context = LAContext()
        // Without a passcode on the iPhone there is nothing to ask for.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            locked = false
            hide()
            return
        }
        asking = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Unlock Sentei")) { ok, _ in
            Task { @MainActor in
                self.asking = false
                if ok {
                    self.locked = false
                    self.hide()
                }
            }
        }
    }

    private func hide() {
        window?.isHidden = true
        window = nil
    }

    /// Whether the iPhone can lock the app: it has a passcode.
    nonisolated static var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// "Lock with Face ID", "with Touch ID", or "with passcode".
    nonisolated static var title: LocalizedStringKey {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Lock with Face ID"
        case .touchID: return "Lock with Touch ID"
        default: return "Lock with passcode"
        }
    }
}

/// What the cover shows: a lock and the button that asks again.
private struct LockScreen: View {
    /// What reads over the app's color.
    let ink: Color
    let unlock: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Sentei is locked")
                .font(.title2.bold())
            Button("Unlock", action: unlock)
                .buttonStyle(.borderedProminent)
                .foregroundStyle(ink)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
