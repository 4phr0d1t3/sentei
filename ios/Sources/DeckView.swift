import AVKit
import Photos
import SwiftUI

/// Where a deck's photos come from: a month, or a collection or album.
enum DeckSource: Hashable {
    case month(Month)
    case set(PhotoSet)
}

/// Photos to review, as a deck: swipe right to keep one, left to mark it to
/// delete, up to see it again at the end, or use the buttons. Each decision
/// is saved at once, so leaving halfway loses nothing; sending one for
/// later, shuffling or bringing one forward is not saved.
struct DeckView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.displayScale) private var scale
    @Environment(\.verticalSizeClass) private var vertical
    let source: DeckSource

    @State private var photos: [PHAsset] = []
    /// What was decided here: one per photo behind the current one.
    @State private var choices: [Choice] = []
    /// Everything done here, last one last: what undo takes back.
    @State private var steps: [Step] = []
    @State private var drag: CGSize = .zero
    @State private var opened = false
    /// The photos loading ahead.
    @State private var warm: [PHAsset] = []
    /// What the user had decided about the ones loading ahead, when the deck
    /// also shows those already decided.
    @State private var before: [String: Choice] = [:]
    @State private var card: CGSize = .zero
    /// How far the review was when the deck opened.
    @State private var start = (decided: 0, total: 0)
    /// Favorites changed here: a photo's own value is from before.
    @State private var favored: [String: Bool] = [:]
    /// The album a photo just went into, shown for a moment.
    @State private var flashed: String?
    /// Asking for a new album's name.
    @State private var naming = false
    @State private var albumName = ""
    /// The albums' row or list is showing.
    @State private var showAlbums = true
    @State private var settings = false
    @State private var confirmReset = false

    private enum Step {
        /// Decided; what it was before, for undo.
        case decided(Choice)
        /// Put in this album, and kept.
        case album(String, Choice)
        /// Made a favorite, and kept.
        case favorite(Choice)
        /// Put in this album, not kept: undo takes it out.
        case added(String, PHAsset)
        /// Sent to the end of the deck.
        case later(PHAsset)
        /// Brought to the top from this place.
        case moved(PHAsset, from: Int)
        /// The rest of the deck shuffled: its order before.
        case shuffled([PHAsset])
    }

    /// The photo on top.
    private var current: Int { choices.count }
    private var markedHere: Int { choices.lazy.filter { $0 == .delete }.count }
    /// Dragged up more than sideways: for later, not a decision.
    private var rising: Bool { -drag.height > abs(drag.width) }
    /// Dragged far enough that letting go does it.
    private var past: Bool { rising ? -drag.height > Self.far : abs(drag.width) > Self.far }
    /// More than one photo left, so one can wait.
    private var canWait: Bool { photos.count - current > 1 }
    private var showDecided: Bool { store.prefs.showDecided }

    /// Decided here and not before.
    private var gained: Int {
        steps.reduce(0) { n, step in
            switch step {
            case .decided(let was), .album(_, let was), .favorite(let was): n + (was == .undecided ? 1 : 0)
            default: n
            }
        }
    }

    private var part: Double {
        start.total == 0 ? 0 : min(Double(start.decided + gained) / Double(start.total), 1)
    }

    private var title: String {
        switch source {
        case .month(let month): month.title
        case .set(let set): store.title(of: set)
        }
    }

    private var resetTitle: LocalizedStringKey {
        switch source {
        case .month: "Reset month"
        case .set(let set): set.isAlbum ? "Reset album" : "Reset collection"
        }
    }

    private func isFavorite(_ asset: PHAsset) -> Bool { favored[asset.localIdentifier] ?? asset.isFavorite }

    /// How far a photo has to be dragged, or thrown, to decide.
    private static let far: CGFloat = 100
    /// Photos loaded ahead of the one on top.
    private static let ahead = 6
    /// The buttons: keep and mark, and undo and later.
    private static let big: CGFloat = 60
    private static let small: CGFloat = 44

    var body: some View {
        Group {
            if !opened {
                ProgressView()
            } else if current >= photos.count {
                finished
            } else if vertical == .compact {
                // Landscape: the buttons beside the photo, which needs all
                // the height there is.
                HStack(spacing: 16) {
                    VStack(spacing: 12) {
                        deck
                        if rowAlbums { strip(margins: false) }
                    }
                    actions(column: true)
                    buttons(column: true)
                }
                .listEdges()
            } else {
                VStack(spacing: 12) {
                    deck.listEdges()
                    if rowAlbums { strip(margins: true) }
                    actions(column: false)
                    buttons(column: false)
                    filmstrip
                }
            }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        // Ours, always: with the system's, swiping a photo right could also
        // go back.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if !nav.rail {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back", systemImage: "chevron.left") { nav.back() }
                }
            }
            ToolbarItem(placement: .principal) {
                let top = current < photos.count
                DeckTitle(
                    title: title,
                    part: part,
                    date: top ? photos[current].creationDate : nil,
                    position: top && vertical == .compact ? (current + 1, photos.count) : nil)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Shuffle", systemImage: "shuffle") { shuffle() }
                    .disabled(!canWait)
                Menu {
                    menu
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: steps.count)
        // Crossing the line, so the thumb knows before letting go.
        .sensoryFeedback(trigger: past) { _, now in now ? .selection : nil }
        .task {
            guard !opened else { return }
            if case .month(let month) = source { store.opened(month) }
            store.readAlbums()
            await open()
        }
        .alert("New album", isPresented: $naming) {
            TextField("Name", text: $albumName)
            Button("Create") { createAlbum(albumName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.prefs.keepOnAlbum ? "The photo goes in it and is kept." : "The photo goes in it.")
        }
        .confirmationDialog("Start the review again?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button(resetTitle, role: .destructive) {
                Task {
                    await store.reset(source)
                    await reopen()
                }
            }
        } message: {
            Text("The photos you kept are to review again. Marked ones stay marked.")
        }
        .sheet(isPresented: $settings) {
            NavigationStack { DeckSettings() }
                .environment(store)
                .tint(store.accent)
        }
        .onChange(of: current) { _, _ in heat() }
        .onChange(of: card) { _, _ in
            // Loaded for another size (the phone turned or unfolded).
            store.images.stopCachingImagesForAllAssets()
            warm = []
            heat()
        }
        .onDisappear {
            // Only its own: the next deck may be loading already.
            let size = PhotoImage.pixels(card, scale: scale)
            store.images.stopCachingImages(for: warm, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
            warm = []
            store.refresh()
        }
    }

    /// The photos to review, or all of them if so chosen, from the top.
    private func open() async {
        let list = await store.photos(of: source, all: showDecided)
        start = store.progress(of: source)
        if start.total == 0 { start = (0, list.count) }
        photos = list
        choices = []
        steps = []
        favored = [:]
        before = [:]
        drag = .zero
        opened = true
        heat()
    }

    private func reopen() async {
        opened = false
        await open()
    }

    @ViewBuilder
    private var menu: some View {
        Toggle(
            "Hide decided photos",
            systemImage: "eye.slash",
            isOn: Binding(
                get: { !showDecided },
                set: { hide in
                    store.setPrefs { $0.showDecided = !hide }
                    Task { await reopen() }
                }))
        Button(resetTitle, systemImage: "arrow.counterclockwise", role: .destructive) { confirmReset = true }
        Divider()
        Button("More settings", systemImage: "gearshape") { settings = true }
    }

    // MARK: The deck

    /// A photo of the deck and where it is in it. Known by the photo, not
    /// the place: one sent for later changes place.
    private struct Slot: Identifiable {
        let index: Int
        let asset: PHAsset
        var id: String { asset.localIdentifier }
    }

    /// The last one decided, off the screen, so undoing brings it back from
    /// where it went; the one on top; the next two.
    private var visible: [Slot] {
        (max(current - 1, 0)..<min(current + 3, max(photos.count, current))).map { Slot(index: $0, asset: photos[$0]) }
    }

    private var rowAlbums: Bool { showAlbums && !store.prefs.sideAlbums }

    private var deck: some View {
        GeometryReader { g in
            ZStack {
                ForEach(visible) { slot in
                    let i = slot.index
                    let top = i == current
                    PhotoCard(
                        asset: slot.asset,
                        size: g.size,
                        lean: top && !rising ? drag.width / Self.far : 0,
                        rise: top && rising ? -drag.height / Self.far : 0,
                        top: top,
                        favorite: isFavorite(slot.asset),
                        was: i >= current ? before[slot.id] ?? .undecided : .undecided)
                        .scaleEffect(i > current + 1 ? 0.94 : i > current ? 0.97 : 1)
                        .rotationEffect(.degrees(top ? Double(drag.width / 24) : 0))
                        .offset(offset(i, width: g.size.width))
                        .zIndex(Double(-i))
                        .allowsHitTesting(top)
                        .accessibilityHidden(!top)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            // Alongside a video's own controls.
            .simultaneousGesture(swipe)
            .overlay(alignment: .trailing) {
                if showAlbums && store.prefs.sideAlbums {
                    AlbumSide(flashed: flashed, add: add, create: createAlbum)
                        .frame(maxHeight: g.size.height)
                }
            }
            .onAppear { card = g.size }
            .onChange(of: g.size) { _, new in card = new }
        }
        .padding(.top, 8)
    }

    private func offset(_ i: Int, width: CGFloat) -> CGSize {
        if i == current { return drag }
        if i < current { return CGSize(width: choices[i] == .delete ? -width * 1.6 : width * 1.6, height: 0) }
        return .zero
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { end in
                let (x, y) = (end.translation.width, end.translation.height)
                let thrown = end.predictedEndTranslation
                // Thrown the same way it was dragged.
                if -y > abs(x) {
                    if canWait && (-y > Self.far || (-thrown.height > Self.far * 2.5 && y < 0)) {
                        later()
                    } else {
                        withAnimation(.snappy) { drag = .zero }
                    }
                } else if abs(x) > Self.far || (abs(thrown.width) > Self.far * 2.5 && x * thrown.width > 0) {
                    decide(x < 0 ? .delete : .keep)
                } else {
                    withAnimation(.snappy) { drag = .zero }
                }
            }
    }

    /// Keep on the right and mark on the left, as the swipes; in landscape a
    /// column, keep on top. Those two, done most, are bigger than undo and
    /// later.
    private func buttons(column: Bool) -> some View {
        let layout = column ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            if column {
                keepButton
                laterButton
                undoButton
                markButton
            } else {
                markButton
                undoButton
                laterButton
                keepButton
            }
        }
    }

    private var markButton: some View {
        RoundButton(systemImage: "trash", label: "Mark to delete", tint: .red, size: Self.big) { decide(.delete) }
    }

    private var keepButton: some View {
        RoundButton(systemImage: "checkmark", label: "Keep", tint: .green, size: Self.big) { decide(.keep) }
    }

    private var undoButton: some View {
        RoundButton(systemImage: "arrow.uturn.backward", label: "Undo", size: Self.small) { undo() }
            .disabled(steps.isEmpty)
            .opacity(steps.isEmpty ? 0.35 : 1)
    }

    private var laterButton: some View {
        RoundButton(systemImage: "clock", label: "Later", size: Self.small) { later() }
            .disabled(!canWait)
            .opacity(canWait ? 1 : 0.35)
    }

    /// Favorite, albums and share: with their names in a row, only icons in
    /// a column.
    private func actions(column: Bool) -> some View {
        let layout = column ? AnyLayout(VStackLayout(spacing: 18)) : AnyLayout(HStackLayout(spacing: 32))
        let asset = current < photos.count ? photos[current] : nil
        let favorite = asset.map(isFavorite) ?? false
        return layout {
            DeckAction(title: "Favorite", systemImage: favorite ? "heart.fill" : "heart", named: !column) { toggleFavorite() }
            DeckAction(
                title: "Albums",
                systemImage: showAlbums ? "rectangle.stack.fill.badge.plus" : "rectangle.stack.badge.plus",
                named: !column
            ) {
                withAnimation(.snappy) { showAlbums.toggle() }
            }
            DeckAction(title: "Share", systemImage: "square.and.arrow.up", named: !column) {
                if let asset { store.share(asset) }
            }
        }
    }

    /// The next photos, small: a tap brings one to the top. Under them,
    /// where the deck is.
    private var filmstrip: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(upcoming) { slot in
                        let top = slot.index == current
                        Button {
                            bringForward(slot.index)
                        } label: {
                            PhotoImage(asset: slot.asset, size: CGSize(width: 34, height: 44))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay {
                                    if top { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary, lineWidth: 2) }
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(top)
                        .accessibilityHint(Text("Review this one now"))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.leading, nav.railOnLeft ? 0 : 20, for: .scrollContent)
            .contentMargins(.trailing, nav.rail && !nav.railOnLeft ? 0 : 20, for: .scrollContent)
            .frame(height: 44)
            Text("\(current + 1) of \(photos.count)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private var upcoming: [Slot] {
        (current..<min(current + 30, photos.count)).map { Slot(index: $0, asset: photos[$0]) }
    }

    private func decide(_ choice: Choice, step: ((Choice) -> Step)? = nil) {
        guard current < photos.count else { return }
        let asset = photos[current]
        let was = before[asset.localIdentifier] ?? .undecided
        store.decide(asset, choice)
        steps.append(step?(was) ?? .decided(was))
        withAnimation(.snappy(duration: 0.3)) {
            choices.append(choice)
            drag = .zero
        }
    }

    /// Sends the photo on top to the end of the deck, still undecided: it
    /// flies up, and the next one comes forward.
    private func later() {
        guard canWait else { return }
        let asset = photos[current]
        withAnimation(.snappy(duration: 0.2)) {
            drag = CGSize(width: drag.width, height: -card.height * 1.4)
        } completion: {
            // Unless a button decided it meanwhile.
            guard current < photos.count, photos[current] == asset else {
                drag = .zero
                return
            }
            withAnimation(.snappy(duration: 0.3)) {
                photos.append(photos.remove(at: current))
                steps.append(.later(asset))
                drag = .zero
            }
            heat()
        }
    }

    private func shuffle() {
        guard canWait else { return }
        let order = Array(photos[current...])
        withAnimation(.snappy(duration: 0.3)) {
            photos.replaceSubrange(current..., with: order.shuffled())
            steps.append(.shuffled(order))
        }
        heat()
    }

    private func bringForward(_ index: Int) {
        guard index > current, index < photos.count else { return }
        withAnimation(.snappy(duration: 0.3)) {
            let asset = photos.remove(at: index)
            photos.insert(asset, at: current)
            steps.append(.moved(asset, from: index))
        }
        heat()
    }

    private func undo() {
        guard let last = steps.popLast() else { return }
        switch last {
        case .decided(let was), .album(_, let was), .favorite(let was):
            let asset = photos[current - 1]
            if case .album(let id, _) = last { store.remove(asset, fromAlbum: id) }
            if case .favorite = last {
                favored[asset.localIdentifier] = false
                store.setFavorite(asset, false)
            }
            store.decide(asset, was)
            withAnimation(.snappy(duration: 0.3)) { _ = choices.removeLast() }
        case .added(let id, let asset):
            store.remove(asset, fromAlbum: id)
        case .later(let asset):
            guard let i = photos.lastIndex(of: asset) else { return }
            withAnimation(.snappy(duration: 0.3)) { photos.insert(photos.remove(at: i), at: current) }
            heat()
        case .moved(let asset, let from):
            guard let i = photos.firstIndex(of: asset) else { return }
            withAnimation(.snappy(duration: 0.3)) {
                photos.remove(at: i)
                photos.insert(asset, at: min(from, photos.count))
            }
            heat()
        case .shuffled(let order):
            withAnimation(.snappy(duration: 0.3)) { photos.replaceSubrange(current..., with: order) }
            heat()
        }
    }

    /// Makes the photo on top a favorite, or not; a new favorite is kept if
    /// so chosen.
    private func toggleFavorite() {
        guard current < photos.count else { return }
        let asset = photos[current]
        let on = !isFavorite(asset)
        favored[asset.localIdentifier] = on
        store.setFavorite(asset, on)
        if on && store.prefs.keepOnFavorite { decide(.keep) { .favorite($0) } }
    }

    // MARK: Albums

    private func strip(margins: Bool) -> some View {
        AlbumStrip(flashed: flashed, margins: margins, add: add) {
            albumName = ""
            naming = true
        }
        .disabled(current >= photos.count)
    }

    /// One tap: the photo goes in the album, and, if so chosen, is kept and
    /// the next one comes.
    private func add(_ album: PHAssetCollection) {
        guard current < photos.count else { return }
        let asset = photos[current]
        let id = album.localIdentifier
        store.add(asset, to: album)
        added(asset, to: id)
    }

    private func added(_ asset: PHAsset, to id: String) {
        if store.prefs.keepOnAlbum {
            decide(.keep) { .album(id, $0) }
        } else {
            steps.append(.added(id, asset))
        }
        flash(id)
    }

    private func createAlbum(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, current < photos.count else { return }
        let asset = photos[current]
        store.createAlbum(name, with: asset) { id in
            // The new album goes first, where the thumb just was.
            store.readAlbums()
            if current < photos.count && photos[current] == asset { added(asset, to: id) }
        }
    }

    private func flash(_ id: String) {
        flashed = id
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if flashed == id { withAnimation { flashed = nil } }
        }
    }

    /// Loads the next photos, and lets go of the ones left behind.
    private func heat() {
        guard card.width > 0 else { return }
        let start = min(current, photos.count)
        let new = Array(photos[start..<min(start + Self.ahead, photos.count)])
        let size = PhotoImage.pixels(card, scale: scale)
        let gone = warm.filter { !new.contains($0) }
        let next = new.filter { !warm.contains($0) }
        store.images.stopCachingImages(for: gone, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        store.images.startCachingImages(for: next, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        warm = new
        if showDecided {
            for asset in next where before[asset.localIdentifier] == nil {
                before[asset.localIdentifier] = store.choice(asset)
            }
        }
    }

    // MARK: The end

    private var finished: some View {
        let next = nextMonth
        // In a row where the screen is short (landscape), so they fit.
        let layout = vertical == .compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        return ContentUnavailableView {
            if case .month = source {
                Label("Month reviewed", systemImage: "checkmark.circle")
            } else {
                Label("All reviewed", systemImage: "checkmark.circle")
            }
        } description: {
            if markedHere > 0 { Text("Marked to delete: \(markedHere)") }
        } actions: {
            layout {
                if let next {
                    Button("Next month") { nav.photosPath = [next] }
                        .buttonStyle(.borderedProminent)
                }
                if markedHere > 0 {
                    let marked = Button("See the marked ones") { nav.tab = .marked }
                    if next == nil {
                        marked.buttonStyle(.borderedProminent)
                    } else {
                        marked.buttonStyle(.bordered)
                    }
                }
                if !steps.isEmpty {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                }
            }
        }
    }

    /// The next month of the list with photos left to review: after this
    /// one, or else from the top.
    private var nextMonth: Month? {
        guard case .month(let month) = source else { return nil }
        let months = store.shownMonths
        let here = months.firstIndex { $0.id == month.id } ?? -1
        let order = months[(here + 1)...] + months[..<max(here, 0)]
        return order.first { $0.id != month.id && $0.decided < $0.total }
    }
}

/// The deck's name with how far it is, and when the photo on top was taken;
/// on one line where the bar is short (landscape), with where the deck is.
private struct DeckTitle: View {
    @Environment(\.verticalSizeClass) private var vertical
    let title: String
    let part: Double
    let date: Date?
    let position: (Int, Int)?

    var body: some View {
        let bar = ProgressView(value: part)
            .tint(.green)
            .frame(width: 28)
        Group {
            if vertical == .compact {
                HStack(spacing: 6) {
                    Text(verbatim: title).font(.headline)
                    bar
                    if let date {
                        Text(date, format: .dateTime.day().month().year().hour().minute())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let position {
                        Text("\(position.0) of \(position.1)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(spacing: 1) {
                    HStack(spacing: 6) {
                        Text(verbatim: title).font(.headline)
                        bar
                    }
                    if let date {
                        Text(date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One of favorite, albums and share: an icon, with its name under it.
private struct DeckAction: View {
    let title: LocalizedStringKey
    let systemImage: String
    /// With the name, or only the icon (landscape).
    let named: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .frame(height: 26)
                if named {
                    Text(title).font(.caption)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

/// A photo of the deck, whole, with what letting go would do. On top, a
/// video plays.
private struct PhotoCard: View {
    let asset: PHAsset
    let size: CGSize
    /// -1 about to be marked, 1 about to be kept.
    let lean: CGFloat
    /// 1 about to wait for later.
    var rise: CGFloat = 0
    var top = false
    var favorite = false
    /// What the user had decided about it, when the deck shows those too.
    var was: Choice = .undecided

    /// Red marks, green keeps; waiting decides nothing, so gray.
    private var tint: Color { rise > 0 ? Color(uiColor: .systemGray) : lean < 0 ? .red : .green }
    private var glyph: String { rise > 0 ? "clock" : lean < 0 ? "trash" : "checkmark" }
    private var strength: CGFloat { min(max(abs(lean), rise), 1) }

    var body: some View {
        Group {
            if top && asset.mediaType == .video {
                VideoCard(asset: asset, size: asset.fitted(in: size), target: size)
            } else {
                PhotoImage(asset: asset, size: asset.fitted(in: size), fill: false, target: size)
                    .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            }
        }
        .overlay(alignment: .bottomLeading) { FavoriteBadge(on: favorite) }
        .overlay(alignment: .top) {
            if was != .undecided { DecidedTag(kept: was == .keep) }
        }
        .overlay {
            tint.opacity(strength * 0.28).allowsHitTesting(false)
        }
        .overlay {
            Glyph(name: glyph, size: 88)
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(tint, in: Circle())
                .opacity(strength)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

/// What was decided about a photo the deck shows again.
private struct DecidedTag: View {
    let kept: Bool

    var body: some View {
        Label(kept ? "Kept" : "Marked", systemImage: kept ? "checkmark" : "trash")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(kept ? Color.green : Color.red, in: Capsule())
            .padding(10)
    }
}

/// A video on top of the deck: it plays muted and over again, with the
/// system's controls (sound, pause, speed). Its first frame shows while it
/// loads, from iCloud if needed.
private struct VideoCard: View {
    let asset: PHAsset
    let size: CGSize
    let target: CGSize
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        ZStack {
            PhotoImage(asset: asset, size: size, fill: false, target: target)
            if let player {
                VideoPlayer(player: player)
                    .frame(width: size.width, height: size.height)
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .automatic
            let item: AVPlayerItem? = await withCheckedContinuation { done in
                PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                    done.resume(returning: item)
                }
            }
            guard let item, !Task.isCancelled else { return }
            let player = AVQueuePlayer()
            player.isMuted = true
            looper = AVPlayerLooper(player: player, templateItem: item)
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
            looper = nil
        }
    }
}

/// The albums at the side of the photo, always there while sorting: search
/// one, or make it with the name typed.
private struct AlbumSide: View {
    @Environment(Store.self) private var store
    /// The album a photo just went into.
    let flashed: String?
    let add: (PHAssetCollection) -> Void
    let create: (String) -> Void
    @State private var search = ""

    private var typed: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [PHAssetCollection] {
        typed.isEmpty ? store.albums : store.albums.filter { ($0.localizedTitle ?? "").localizedStandardContains(typed) }
    }

    /// No album has exactly the name typed.
    private var isNew: Bool {
        !typed.isEmpty && !store.albums.contains { ($0.localizedTitle ?? "").localizedCaseInsensitiveCompare(typed) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField("Search or create", text: $search)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit {
                    if isNew {
                        create(typed)
                        search = ""
                    }
                }
            ScrollView {
                VStack(alignment: .trailing, spacing: 6) {
                    if isNew {
                        Button {
                            create(typed)
                            search = ""
                        } label: {
                            Label("Create “\(typed)”", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                    ForEach(matches, id: \.localIdentifier) { album in
                        Button {
                            add(album)
                        } label: {
                            HStack(spacing: 8) {
                                Text(album.localizedTitle ?? "")
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                ZStack {
                                    if album.localIdentifier == flashed {
                                        Color.green
                                        Image(systemName: "checkmark").foregroundStyle(.white)
                                    } else if let cover = store.cover(of: album) {
                                        PhotoImage(asset: cover, size: CGSize(width: 34, height: 34))
                                    } else {
                                        Color(uiColor: .secondarySystemFill)
                                    }
                                }
                                .frame(width: 34, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Adds the photo to this album."))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(10)
        .frame(width: 190)
        .glass(RoundedRectangle(cornerRadius: 20))
        .padding(8)
    }
}

/// The deck's settings: what keeps a photo on its own, and how to choose an
/// album.
struct DeckSettings: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Toggle(isOn: bind(\.keepOnFavorite)) {
                    Label("Making it a favorite", systemImage: "heart")
                }
                Toggle(isOn: bind(\.keepOnAlbum)) {
                    Label("Adding it to an album", systemImage: "rectangle.stack.badge.plus")
                }
            } header: {
                Text("Keep automatically when")
            } footer: {
                Text("The photo is kept and the next one comes.")
            }
            Section("Choosing an album") {
                Picker("Choosing an album", selection: bind(\.sideAlbums)) {
                    choice("Row", detail: "Under the photo", symbol: "rectangle.bottomhalf.inset.filled").tag(false)
                    choice("List", detail: "Beside the photo, with search", symbol: "rectangle.righthalf.inset.filled").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .navigationTitle("More settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func choice(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    private func bind(_ key: WritableKeyPath<Prefs, Bool>) -> Binding<Bool> {
        Binding(get: { store.prefs[keyPath: key] }, set: { on in store.setPrefs { $0[keyPath: key] = on } })
    }
}

/// The albums under the photo, as Slidebox and Photos' own pickers do it in
/// one row: a tap puts the photo in one and keeps it; the first one makes a
/// new album.
private struct AlbumStrip: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The album a photo just went into.
    let flashed: String?
    /// The list's margins inside the row, so it scrolls to the screen's
    /// edges (not where the row is already inside them).
    let margins: Bool
    let add: (PHAssetCollection) -> Void
    let create: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button(action: create) {
                    Label("New album", systemImage: "plus")
                }
                ForEach(store.albums, id: \.localIdentifier) { album in
                    let done = album.localIdentifier == flashed
                    Button {
                        add(album)
                    } label: {
                        Label(album.localizedTitle ?? "", systemImage: done ? "checkmark" : "rectangle.stack")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .tint(done ? Color.green : nil)
                    .accessibilityHint(Text(store.prefs.keepOnAlbum ? "Adds the photo to this album and keeps it." : "Adds the photo to this album."))
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
        }
        .scrollIndicators(.hidden)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .contentMargins(.leading, margins && !nav.railOnLeft ? 20 : 0, for: .scrollContent)
        .contentMargins(.trailing, margins && !(nav.rail && !nav.railOnLeft) ? 20 : 0, for: .scrollContent)
        .fixedSize(horizontal: false, vertical: true)
    }
}
