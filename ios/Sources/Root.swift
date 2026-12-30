import SwiftUI
import UIKit

enum Tab: Hashable, CaseIterable {
    case photos, collections, marked, settings

    var title: LocalizedStringKey {
        switch self {
        case .photos: "Photos"
        case .collections: "Collections"
        case .marked: "Marked"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .photos: "photo.on.rectangle"
        case .collections: "square.grid.2x2"
        case .marked: "trash"
        case .settings: "gearshape"
        }
    }
}

/// Pages pushed inside Settings.
enum Page: Hashable {
    case appColor
}

/// What opens as a sheet.
enum Sheet: Identifiable, Hashable {
    /// The tip jar.
    case tips

    var id: Self { self }
}

/// Where the user is: the tab, the pages pushed, the open sheet.
@Observable
final class Nav {
    var tab: Tab = .photos
    /// Bumped when a tab is left: it is built again, so it opens at the top.
    var builds: [Tab: Int] = [:]
    /// The month being reviewed.
    var photosPath: [Month] = []
    /// The collection or album being reviewed.
    var collectionsPath: [PhotoSet] = []
    /// Asking for a new album's name (Collections).
    var newAlbum = false
    /// The marked photo open big (its `localIdentifier`).
    var markedPath: [String] = []
    var settingsPath: [Page] = []
    var sheet: Sheet?
    /// iPhone Duo: the system's bars stand on the right, and ours join them
    /// in that column.
    var rail = false
    /// Middle of that column, in screen coordinates.
    var railCenterX: CGFloat = 0
    /// Where its first button starts: under the system's indicators.
    var railTop: CGFloat = 0
    var screenHeight: CGFloat = 0
    /// Split View on the Duo's left: no column from the system, so one of
    /// our own this wide is kept clear, mirrored on the left (0 otherwise).
    var reserved: CGFloat = 0
    var railOnLeft: Bool { reserved > 0 }
    /// Asked of the open deck from the Duo's column or its menu.
    var deckCommand: DeckCommand?

    /// A deck is open in this tab.
    var deckOpen: Bool {
        switch tab {
        case .photos: !photosPath.isEmpty
        case .collections: !collectionsPath.isEmpty
        default: false
        }
    }

    var canGoBack: Bool {
        switch tab {
        case .photos: !photosPath.isEmpty
        case .collections: !collectionsPath.isEmpty
        case .marked: !markedPath.isEmpty
        case .settings: !settingsPath.isEmpty
        }
    }

    func back() {
        guard canGoBack else { return }
        switch tab {
        case .photos: photosPath.removeLast()
        case .collections: collectionsPath.removeLast()
        case .marked: markedPath.removeLast()
        case .settings: settingsPath.removeLast()
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nav = Nav()
    @State private var railWidth: CGFloat = 0
    /// The column's width the last time the system gave one: what Split
    /// View on the left keeps clear.
    @AppStorage("railWidth") private var learnedRailWidth: Double = 0
    private static let statusShift: CGFloat = 6.5
    /// How far left of the column's middle the system centers its status;
    /// none where there is no status to line up with.
    private var shift: CGFloat { nav.reserved > 0 ? 0 : Self.statusShift }

    var body: some View {
        Group {
            if nav.rail {
                // Every page stays built, and only the current one shows, as
                // in Apple's TabView: switching costs nothing (building a page
                // on release made the rail's animation stutter). A tab left
                // behind is built again, hidden, to open at the top.
                ZStack {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        let shown = tab == nav.tab
                        TabPage(tab: tab)
                            .id(nav.builds[tab, default: 0])
                            .environment(\.tabShown, shown)
                            .opacity(shown ? 1 : 0)
                            // At once: a fade showed both pages half
                            // transparent, which looked like the app dimming.
                            .animation(nil, value: nav.tab)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                .safeAreaPadding(.leading, nav.reserved)
                .overlay {
                    // Placed in screen coordinates, centered under the
                    // system's time and indicators, which sit a little left
                    // of the column's middle (measured on the device; iOS
                    // does not report it).
                    GeometryReader { screen in
                        Rail(top: nav.railTop)
                            .frame(width: railWidth, height: screen.size.height)
                            .position(
                                x: nav.railOnLeft ? railWidth / 2 : screen.size.width - railWidth / 2 - shift,
                                y: screen.size.height / 2)
                    }
                    .ignoresSafeArea()
                }
            } else {
                TabLayout()
            }
        }
        .environment(nav)
        .onChange(of: nav.tab) { left, _ in
            // What was decided in a month shows in the other tabs, before
            // they draw: animated, the marked photos would move in.
            store.refresh(animated: false)
            // Once the switch has drawn, so building it again, hidden,
            // does not stutter the rail; not if the user came back already.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                // Not with a deck open: it stays as it was, to go on.
                let deck = (left == .photos && !nav.photosPath.isEmpty)
                    || (left == .collections && !nav.collectionsPath.isEmpty)
                if nav.tab != left && !deck {
                    nav.builds[left, default: 0] += 1
                    if left == .settings { nav.settingsPath = [] }
                    if left == .photos { nav.photosPath = [] }
                    if left == .collections { nav.collectionsPath = [] }
                    if left == .marked { nav.markedPath = [] }
                }
            }
        }
        // Read here, where a change of color redraws the screen.
        .tint(store.accent)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { measure(g.safeAreaInsets, size: g.size) }
                    .onChange(of: g.safeAreaInsets) { _, new in measure(new, size: g.size) }
                    .onChange(of: g.size) { _, new in measure(g.safeAreaInsets, size: new) }
            }
        }
        .modifier(ErrorAlert())
        .onChange(of: reduceMotion, initial: true) { _, on in Motion.reduced = on }
        .sheet(item: $nav.sheet) { sheet in
            SheetView(sheet: sheet)
                .safeAreaPadding(.leading, nav.reserved)
                .environment(nav)
                .tint(store.accent)
        }
    }

    /// Where the system's time and indicators end in the column, from the
    /// top of the screen: the lower of what iOS reports for its status bar
    /// and the bottom measured on the device (unfolded, the column has no
    /// Dynamic Island above them). Unfolded, iOS reports a bar that ends
    /// above the wifi, so its value alone is not enough.
    private static func statusBottom(screenWidth: CGFloat) -> CGFloat {
        // Unfolded screenshots are at about 2x, folded ones at 3x.
        let measured: CGFloat = screenWidth >= 600 ? 112 : 157
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if let frame = scene?.statusBarManager?.statusBarFrame,
           frame.height > 0, frame.width > 0, frame.width < screenWidth / 3 {
            return max(frame.maxY, measured)
        }
        return measured
    }

    /// The rail goes where the safe area is wider on the right than on the
    /// left: the Dynamic Island standing on the right side.
    ///
    /// In Split View on the left of the Duo the system gives no column (its
    /// status is on the other app's side): the app keeps one as wide as the
    /// last it had, and the same layout as on the right.
    private func measure(_ insets: EdgeInsets, size: CGSize) {
        let window = size.width + insets.leading + insets.trailing
        let systemColumn = insets.trailing > insets.leading + 8
        let leftSplit = !systemColumn && learnedRailWidth > 0 && Self.windowEndsBeforeScreen()
        if systemColumn { learnedRailWidth = Double(insets.trailing) }
        railWidth = systemColumn ? insets.trailing : leftSplit ? CGFloat(learnedRailWidth) : 0
        nav.reserved = leftSplit ? railWidth : 0
        nav.rail = systemColumn || leftSplit
        nav.railCenterX = leftSplit ? railWidth / 2 : window - railWidth / 2 - shift
        // As on the right: the whole screen's width tells folded from not.
        nav.railTop = Self.statusBottom(screenWidth: Self.screenWidth ?? window) + 14
        nav.screenHeight = size.height + insets.top + insets.bottom
    }

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }

    private static var screenWidth: CGFloat? { scene?.screen.bounds.width }

    /// The app's window stops short of the screen's right edge: Split View,
    /// with the app on the left.
    private static func windowEndsBeforeScreen() -> Bool {
        guard let scene, let window = scene.windows.first else { return false }
        let frame = window.convert(window.bounds, to: scene.screen.coordinateSpace)
        return frame.maxX < scene.screen.bounds.width - 1
    }
}

/// Apple's tab bar, at the bottom.
struct TabLayout: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        @Bindable var nav = nav
        TabView(selection: $nav.tab) {
            ForEach(Tab.allCases, id: \.self) { tab in
                TabPage(tab: tab)
                    .id(nav.builds[tab, default: 0])
                    .environment(\.tabShown, tab == nav.tab)
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    // None at 0.
                    .badge(tab == .marked ? store.markedCount : 0)
                    .tag(tab)
            }
        }
    }
}

private struct TabShownKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// The page's tab is the one showing. A deck stays open behind another
    /// tab: hidden, its video pauses.
    var tabShown: Bool {
        get { self[TabShownKey.self] }
        set { self[TabShownKey.self] = newValue }
    }
}

struct TabPage: View {
    let tab: Tab

    var body: some View {
        switch tab {
        case .photos: MonthsView()
        case .collections: CollectionsView()
        case .marked: MarkedView()
        case .settings: SettingsView()
        }
    }
}

/// The right column on iPhone Duo: what applies to the page, right under
/// the system's indicators, and the tabs at the bottom. Sizes match the
/// system's own buttons in that column.
struct Rail: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// Where the first button starts, from the top of the screen.
    let top: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            if nav.tab == .settings && nav.settingsPath.isEmpty {
                RoundButton(systemImage: "heart.fill", label: "Support Sentei", tint: Look.pink) { nav.sheet = .tips }
            }
            if nav.canGoBack {
                RoundButton(systemImage: "chevron.left", label: "Back") { nav.back() }
            }
            if nav.deckOpen {
                RoundButton(systemImage: "shuffle", label: "Shuffle") { nav.deckCommand = .shuffle }
                RoundButton(
                    systemImage: store.prefs.showDecided ? "eye" : "eye.slash",
                    label: store.prefs.showDecided ? "Show decided photos" : "Hide decided photos",
                    tint: store.prefs.showDecided ? nil : store.accent
                ) { store.setPrefs { $0.showDecided.toggle() } }
            }
            if nav.tab == .photos && nav.photosPath.isEmpty && store.canRead {
                RoundButton(
                    systemImage: "arrow.up.arrow.down",
                    label: store.prefs.oldestFirst ? "Oldest first" : "Newest first",
                    tint: store.prefs.oldestFirst ? store.accent : nil
                ) { store.setPrefs { $0.oldestFirst.toggle() } }
                RoundButton(
                    systemImage: store.prefs.pendingMonths ? "eye.slash" : "eye",
                    label: store.prefs.pendingMonths ? "Months to review" : "All months",
                    tint: store.prefs.pendingMonths ? store.accent : nil
                ) { store.setPrefs { $0.pendingMonths.toggle() } }
            }
            if nav.tab == .collections && nav.collectionsPath.isEmpty && store.canRead {
                RoundButton(systemImage: "plus", label: "New album") { nav.newAlbum = true }
                RoundButton(
                    systemImage: store.prefs.hideDone ? "eye.slash" : "eye",
                    label: store.prefs.hideDone ? "Only those to review" : "All",
                    tint: store.prefs.hideDone ? store.accent : nil
                ) { store.setPrefs { $0.hideDone.toggle() } }
            }
            // Not over one photo open big: it deletes them all.
            if nav.tab == .marked && nav.markedPath.isEmpty && !store.marked.isEmpty {
                RoundButton(systemImage: "trash", label: "Delete", tint: Look.red) { store.deleteMarked() }
            }
            Spacer(minLength: 0)
            RailTabs()
        }
        // From the screen's edges.
        .padding(.top, top)
        .padding(.bottom, 38)
        .animation(Motion.calm(.default), value: nav.canGoBack)
        // The page's own buttons, as it changes.
        .animation(Motion.calm(.default), value: nav.tab)
        .animation(Motion.calm(.default), value: nav.deckOpen)
    }
}

/// The tabs, as icons. A tap picks one. Holding the thumb on them lifts the
/// bar and a glass lens follows the finger, picking where it is let go;
/// held still for most of a second, each name shows under its icon.
///
/// The selection is a circle with the same margin on every side, so the
/// bar's round ends are concentric with it.
struct RailTabs: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var pressing = false
    @State private var hovered: Tab?
    @State private var showLabels = false
    @State private var hold: Task<Void, Never>?
    /// One tick per haptic: the touch, then each tab the finger moves to.
    @State private var ticks = 0

    /// The selection circle; the bar is this plus the margin on each side:
    /// as wide as the system's buttons in this column.
    private let item: CGFloat = 42
    private let margin: CGFloat = 3
    private let gap: CGFloat = 8
    private let tabs = Tab.allCases
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.75)

    private var itemHeight: CGFloat { showLabels ? 58 : item }
    private var pitch: CGFloat { itemHeight + gap }

    var body: some View {
        let current = hovered ?? nav.tab
        let y = CGFloat(tabs.firstIndex(of: current) ?? 0) * pitch
        ZStack(alignment: .top) {
            if !pressing {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: item, height: itemHeight)
                    .offset(y: y)
                    .transition(.opacity)
            }
            VStack(spacing: gap) {
                ForEach(tabs, id: \.self) { tab in
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .symbolVariant(tab == nav.tab ? .fill : .none)
                            .font(.title3)
                            .overlay(alignment: .topTrailing) {
                                if tab == .marked && store.markedCount > 0 {
                                    CountBadge(count: store.markedCount)
                                        .offset(x: 9, y: -7)
                                }
                            }
                        if showLabels {
                            Text(tab.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
                        }
                    }
                    .foregroundStyle(tab == current ? store.accent : Color.primary)
                    .frame(width: item, height: itemHeight)
                }
            }
            if pressing {
                // Past the selection by the same amount on every side.
                Lens()
                    .frame(width: item + 12, height: itemHeight + 12)
                    .offset(y: y - 6)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(margin)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !pressing {
                        ticks += 1
                        animate(spring) { pressing = true }
                        hold = Task {
                            try? await Task.sleep(for: .milliseconds(800))
                            if !Task.isCancelled && pressing {
                                animate(spring) { showLabels = true }
                            }
                        }
                    }
                    let under = tab(at: drag.location.y)
                    if under != hovered {
                        if hovered != nil { ticks += 1 }
                        animate(spring) { hovered = under }
                    }
                }
                .onEnded { drag in
                    hold?.cancel()
                    // Let go far to the left: changed their mind.
                    let picked = drag.location.x > -item ? tab(at: drag.location.y) : nav.tab
                    // The page switches at once; the rail springs back.
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { nav.tab = picked }
                    animate(spring) {
                        pressing = false
                        hovered = nil
                        showLabels = false
                    }
                })
        // Not interactive: the press is handled here, and the system's own
        // bounce fought with it on release.
        .glass(Capsule(), interactive: false)
        .scaleEffect(pressing ? 1.06 : 1)
        .sensoryFeedback(.selection, trigger: ticks)
        .accessibilityElement(children: .ignore)
        .accessibilityRepresentation {
            VStack {
                ForEach(tabs, id: \.self) { tab in
                    Button(tab.title) { nav.tab = tab }
                        .accessibilityAddTraits(tab == nav.tab ? .isSelected : [])
                        .accessibilityValue(tab == .marked && store.markedCount > 0 ? Text(store.markedCount, format: .number) : Text(verbatim: ""))
                }
            }
        }
    }

    private func tab(at y: CGFloat) -> Tab {
        let i = Int(((y - margin + gap / 2) / pitch).rounded(.down))
        return tabs[min(max(i, 0), tabs.count - 1)]
    }
}

/// A count over a tab's icon, as the system's tab bar shows it.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(verbatim: count > 99 ? "99+" : String(count))
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(.red, in: Capsule())
            .fixedSize()
    }
}

/// The selection while the thumb is down: clear glass over the icons.
struct Lens: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.clear, in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
        }
    }
}

/// A round glass button, as big as the system's own in the Duo's column.
struct RoundButton: View {
    static let size: CGFloat = 48

    let systemImage: String
    let label: LocalizedStringKey
    /// Filled with this color, its icon white or black: green saves, red removes.
    var tint: Color?
    /// The system's by default; bigger for what is done most.
    var size: CGFloat = RoundButton.size
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: systemImage, size: size)
                .foregroundStyle(tint?.ink ?? Color.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: tint)
        .accessibilityLabel(Text(label))
    }
}

extension View {
    /// Liquid Glass on iOS 26, a blurred material before it.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

struct SheetView: View {
    let sheet: Sheet

    var body: some View {
        NavigationStack {
            switch sheet {
            case .tips: TipsView()
            }
        }
    }
}

extension View {
    /// The same side margins as a list's rows: 20 points from the screen,
    /// or none where the safe area is already wider (the Duo's column), so
    /// what is not a list lines up with the ones that are.
    func listEdges() -> some View {
        modifier(ListEdges())
    }
}

private struct ListEdges: ViewModifier {
    @Environment(Nav.self) private var nav

    func body(content: Content) -> some View {
        content
            .padding(.leading, nav.railOnLeft ? 0 : 20)
            .padding(.trailing, nav.rail && !nav.railOnLeft ? 0 : 20)
    }
}

/// What could not be saved or deleted, said once for the whole app.
struct ErrorAlert: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content.alert(
            "Can't save",
            isPresented: Binding(
                get: { store.error != nil },
                set: { if !$0 { store.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }
}
