import SwiftUI
import UIKit

/// Settings, in groups as the iPhone's: appearance, and privacy and data.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The lock was turned on, but the iPhone has no passcode.
    @State private var noPasscode = false

    /// "Sentei 1.0.0 (42)": the build number is the workflow's run.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Sentei \(short) (\(build))"
    }()

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.settingsPath) {
            Form {
                Section("Appearance") {
                    NavigationLink(value: Page.appColor) {
                        LabeledContent {
                            Circle()
                                .fill(store.accent)
                                .frame(width: 22, height: 22)
                        } label: {
                            SettingsLabel("App color", symbol: "paintbrush")
                        }
                    }
                }
                Section {
                    Toggle(
                        isOn: Binding(
                            get: { store.locked },
                            set: { on in
                                if on && !LockCover.available {
                                    noPasscode = true
                                } else {
                                    store.setLocked(on)
                                }
                            })
                    ) {
                        SettingsLabel(LockCover.title, symbol: "lock")
                    }
                    .tint(store.accent)
                    LabeledContent {
                        Text(Int(store.review.deleted), format: .number)
                    } label: {
                        SettingsLabel("Photos deleted", symbol: "trash")
                    }
                } header: {
                    Text("Privacy and data")
                } footer: {
                    Text(verbatim: Self.version)
                }
            }
            .alert("Set a passcode first", isPresented: $noPasscode) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Sentei uses your iPhone's Face ID, Touch ID or passcode. Turn on a passcode in the iPhone's Settings.")
            }
            .navigationTitle("Settings")
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Support Sentei", systemImage: "heart.fill") { nav.sheet = .tips }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.circle)
                            .tint(Look.pink)
                    }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .appColor: AccentPage()
                }
            }
        }
    }
}

/// A row's name after its icon: the outline symbol in the app's color.
private struct SettingsLabel: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    let symbol: String

    init(_ title: LocalizedStringKey, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(store.accent)
        }
    }
}

/// The app's color: one of the list, or the user's own from the system's
/// color picker (grid, spectrum, sliders, hex).
struct AccentPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        Form {
            Section {
                AccentGrid()
            }
            Section {
                ColorPicker(
                    "Your own color",
                    selection: Binding(get: { store.accent }, set: { store.setAccent($0) }),
                    supportsOpacity: false)
            }
        }
        .navigationTitle("App color")
        .navigationBarBackButtonHidden(nav.rail)
    }
}

/// The system's blue, then the app's colors.
struct AccentGrid: View {
    static let size: CGFloat = 52
    @Environment(Store.self) private var store

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.size), spacing: 14)], spacing: 14) {
            swatch(Color(uiColor: .systemBlue), accent: 0)
            ForEach(Look.colors.indices, id: \.self) { i in
                swatch(Color(hex: Look.colors[i]), accent: UInt8(i + 1))
            }
        }
        .padding(.vertical, 8)
    }

    private func swatch(_ color: Color, accent: UInt8) -> some View {
        Button {
            store.setAccent(accent)
        } label: {
            Circle()
                .fill(color)
                .frame(width: Self.size, height: Self.size)
                .overlay {
                    if store.accentIndex == accent {
                        Glyph(name: "checkmark", size: Self.size)
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}
