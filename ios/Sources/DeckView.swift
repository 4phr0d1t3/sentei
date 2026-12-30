import AVKit
import Photos
import PhotosUI
import SwiftUI
import TipKit

/// Where a deck's photos come from: a month, or a collection or album.
enum DeckSource: Hashable {
    case month(Month)
    case set(PhotoSet)
}

/// What the Duo's column asks of the open deck.
enum DeckCommand {
    case shuffle
}

/// Photos to review, as a deck: swipe right to keep one, left to mark it to
/// delete, up to see it again at the end. The strip under it moves through
/// the deck. Each decision is saved at once, so leaving halfway loses
/// nothing; sending one for later or shuffling is not saved.
struct DeckView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.displayScale) private var scale
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.tabShown) private var tabShown
    let source: DeckSource

    @State private var photos: [PHAsset] = []
    /// The photo on top.
    @State private var index = 0
    /// The strip's photo in the middle: moving the strip moves the deck.
    @State private var centered: Int?
    /// What was decided here, by photo.
    @State private var decided: [String: Choice] = [:]
    /// What the user had decided before, when the deck also shows those.
    @State private var before: [String: Choice] = [:]
    /// Everything done here, last one last: what undo takes back.
    @State private var steps: [Step] = []
    @State private var drag: CGSize = .zero
    @State private var opened = false
    /// The photos loading ahead.
    @State private var warm: [PHAsset] = []
    @State private var card: CGSize = .zero
    /// How far the review was when the deck opened.
    @State private var start = (decided: 0, total: 0)
    /// Favorites changed here: a photo's own value is from before.
    @State private var favored: [String: Bool] = [:]
    /// The album a photo just went into, shown for a moment.
    @State private var flashed: String?
    /// The albums each photo is in (`localIdentifier`), read when it comes
    /// on top and kept up to date here.
    @State private var inAlbums: [String: Set<String>] = [:]
    /// Asking for a new album's name.
    @State private var naming = false
    @State private var albumName = ""
    /// The albums' row is showing.
    @State private var showAlbums = true
    /// The albums' sheet is open, and how much of the screen it covers.
    @State private var sheet = false
    @State private var sheetHeight: CGFloat = 0
    @State private var bottomInset: CGFloat = 0
    @State private var confirmReset = false
    /// Pinched in: how much, and how far moved; while a pinch or a move
    /// goes on, the live part.
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var pinch: CGFloat = 1
    @State private var moving: CGSize = .zero
    /// Two fingers are, or just were, on the photo: their drag is no swipe.
    @State private var pinched = false

    private enum Step {
        /// Decided where it was; what it was before, for undo.
        case decided(PHAsset, was: Choice, at: Int, also: Also)
        /// Put in this album, not kept: undo takes it out.
        case added(String, PHAsset)
        /// Taken out of this album: undo puts it back.
        case removed(String, PHAsset)
        /// Sent to the end of the deck from here.
        case later(PHAsset, at: Int)
        /// The deck from here shuffled: its order before.
        case shuffled([PHAsset], at: Int)
    }

    /// What came with a decision, and goes with its undo.
    private enum Also {
        case nothing, album(String), favorite
    }

    private var markedHere: Int { decided.values.lazy.filter { $0 == .delete }.count }
    private var keptHere: Int { decided.values.lazy.filter { $0 == .keep }.count }
    /// Dragged up more than sideways: for later, not a decision.
    private var rising: Bool { -drag.height > abs(drag.width) }
    /// Dragged far enough that letting go does it.
    private var past: Bool {
        if zoomed || pinched { return false }
        return rising ? canWait && -drag.height > Self.far : abs(drag.width) > Self.far
    }
    /// More than one photo left, so one can wait.
    private var canWait: Bool { photos.count - index > 1 }
    private var showDecided: Bool { store.prefs.showDecided }
    /// Where the screen is short (landscape), iOS opens sheets whole, over
    /// the photo: there the row instead.
    private var useSheet: Bool { store.prefs.albumSheet && vertical != .compact }
    private var rowAlbums: Bool { showAlbums && !useSheet }
    private var showStrip: Bool { !store.prefs.hideStrip }
    private var zoomed: Bool { zoom * pinch > 1.01 }

    /// Decided here and not before.
    private var gained: Int {
        decided.reduce(0) { n, entry in
            n + (entry.value != .undecided && (before[entry.key] ?? .undecided) == .undecided ? 1 : 0)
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

    /// What the photo shows as decided: here, or before.
    private func choice(_ asset: PHAsset) -> Choice { choice(of: asset.localIdentifier) }

    private func choice(of id: String) -> Choice { decided[id] ?? before[id] ?? .undecided }

    private func isFavorite(_ asset: PHAsset) -> Bool { favored[asset.localIdentifier] ?? asset.isFavorite }

    /// The photo on top.
    private var topID: String? { index < photos.count ? photos[index].localIdentifier : nil }

    /// The albums the photo on top is in.
    private var topAlbums: Set<String> { topID.flatMap { inAlbums[$0] } ?? [] }

    /// The albums a photo is in, by name: the first as `store.albums`
    /// orders them, and how many more.
    private func albumsTag(_ asset: PHAsset) -> (name: String, more: Int, all: [String])? {
        guard let ids = inAlbums[asset.localIdentifier], !ids.isEmpty else { return nil }
        let names = store.albums.filter { ids.contains($0.localIdentifier) }.map { $0.localizedTitle ?? "" }
        guard let first = names.first else { return nil }
        return (first, names.count - 1, names)
    }

    /// Reads which albums the photo on top is in, the first time it comes;
    /// after that, what is done here keeps it.
    private func readMembership() {
        guard let id = topID, inAlbums[id] == nil else { return }
        inAlbums[id] = store.albumIDs(containing: photos[index])
    }

    private func setAlbum(_ album: String, of asset: PHAsset, _ on: Bool) {
        animate(.snappy) {
            if on {
                inAlbums[asset.localIdentifier, default: []].insert(album)
            } else {
                inAlbums[asset.localIdentifier]?.remove(album)
            }
        }
    }

    /// How far a photo has to be dragged, or thrown, to decide.
    private static let far: CGFloat = 100
    /// Photos loaded ahead of the one on top.
    private static let ahead = 6
    /// A photo of the strip.
    private static let thumb = CGSize(width: 36, height: 48)
    /// How to swipe, the first time.
    private let swipeTip = SwipeTip()

    var body: some View {
        Group {
            if !opened {
                ProgressView()
            } else if index >= photos.count {
                finished
            } else if vertical == .compact {
                // Landscape: the buttons beside the photo, which needs all
                // the height there is.
                HStack(spacing: 16) {
                    VStack(spacing: 10) {
                        deck.zIndex(zoomed ? 1 : 0)
                        if !sheet {
                            if rowAlbums { strip(margins: false) }
                            filmstrip
                        }
                    }
                    .zIndex(zoomed ? 1 : 0)
                    if !sheet { controls(column: true) }
                }
                .listEdges()
            } else {
                VStack(spacing: 12) {
                    deck.listEdges().zIndex(zoomed ? 1 : 0)
                    if !sheet {
                        if rowAlbums { strip(margins: true) }
                        controls(column: false).listEdges()
                        filmstrip
                    }
                }
            }
        }
        // Opening again (a reset, or the decided ones shown) fades in.
        .animation(Motion.calm(.smooth), value: opened)
        .padding(.bottom, sheet ? max(sheetHeight - bottomInset, 0) + 8 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { g in
                Color(uiColor: .systemGroupedBackground)
                    .onAppear { bottomInset = g.safeAreaInsets.bottom }
                    .onChange(of: g.safeAreaInsets.bottom) { _, new in bottomInset = new }
            }
        }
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
            // A tap on the name: starting again.
            ToolbarItem(placement: .principal) {
                let top = index < photos.count
                Menu {
                    Button(resetTitle, systemImage: "arrow.counterclockwise", role: .destructive) { confirmReset = true }
                } label: {
                    DeckTitle(
                        title: title,
                        part: part,
                        date: top ? photos[index].creationDate : nil,
                        position: top && vertical == .compact && !showStrip ? (index + 1, photos.count) : nil)
                }
            }
            // On the Duo, in the column.
            if !nav.rail {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Shuffle", systemImage: "shuffle") { shuffle() }
                        .disabled(!canWait)
                    HideDecidedButton()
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
            if store.prefs.keepOnAlbum {
                Text("The photo goes in it and is kept.")
            } else {
                Text("The photo goes in it.")
            }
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
        .sheet(isPresented: $sheet) {
            AlbumSheet(flashed: flashed, inside: topAlbums, canUndo: !steps.isEmpty, tap: tap, create: createAlbum, undo: undo)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
                .background {
                    GeometryReader { g in
                        Color.clear
                            .onAppear { sheetHeight = g.size.height + g.safeAreaInsets.bottom }
                            .onChange(of: g.size.height) { _, new in sheetHeight = new + g.safeAreaInsets.bottom }
                    }
                }
                .environment(store)
                .tint(store.accent)
        }
        .onChange(of: topID, initial: true) { readMembership() }
        .onChange(of: index) { _, new in
            if centered != new { animate(.snappy) { centered = new } }
            zoom = 1
            pan = .zero
            heat()
        }
        .onChange(of: centered) { _, new in
            // The strip moved by the thumb.
            guard let new, new != index, new < photos.count else { return }
            drag = .zero
            index = new
        }
        .onChange(of: vertical) { _, now in
            if now == .compact { sheet = false }
        }
        .onChange(of: tabShown) { _, shown in
            if shown {
                caughtUp()
            } else {
                sheet = false
            }
        }
        .onChange(of: card) { _, _ in
            // Loaded for another size (the phone turned or unfolded).
            store.images.stopCachingImagesForAllAssets()
            warm = []
            heat()
        }
        .onChange(of: store.prefs.showDecided) { _, _ in
            Task { await refilter() }
        }
        .onChange(of: nav.deckCommand) { _, command in
            // Only the deck in sight: another may be open behind a tab.
            guard let command, tabShown else { return }
            nav.deckCommand = nil
            switch command {
            case .shuffle: shuffle()
            }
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
        before = showDecided ? store.choices(list) : [:]
        photos = list
        decided = [:]
        steps = []
        favored = [:]
        drag = .zero
        index = 0
        centered = 0
        opened = true
        heat()
    }

    /// The decided ones shown again, or hidden, staying on the same photo;
    /// hidden, from the next one not decided.
    private func refilter() async {
        let old = photos
        let here = index
        let list = await store.photos(of: source, all: showDecided)
        var place: [String: Int] = [:]
        for (i, asset) in list.enumerated() { place[asset.localIdentifier] = i }
        // What each photo decided here was before: its first decision's.
        var first: [String: Choice] = [:]
        for step in steps {
            if case .decided(let asset, let was, _, _) = step, first[asset.localIdentifier] == nil {
                first[asset.localIdentifier] = was
            }
        }
        if showDecided {
            var found = store.choices(list)
            for (id, was) in first { found[id] = was }
            before = found
        } else {
            before = [:]
        }
        let next = here < old.count ? old[here...].lazy.compactMap { place[$0.localIdentifier] }.first : nil
        withAnimation(Motion.fade(.snappy)) {
            photos = list
            index = next ?? firstOpen(from: 0)
            centered = index
            drag = .zero
        }
        heat()
    }

    private func reopen() async {
        opened = false
        await open()
    }

    // MARK: The deck

    /// A photo of the deck and where it is in it. Known by the photo, not
    /// the place: one sent for later changes place.
    private struct Slot: Identifiable {
        let index: Int
        let asset: PHAsset
        var id: String { asset.localIdentifier }
    }

    /// The one before, off the screen, so going back brings it from where
    /// it went; the one on top; the next two.
    private var visible: [Slot] {
        let low = max(index - 1, 0)
        let high = min(index + 3, photos.count)
        guard low < high else { return [] }
        return (low..<high).map { Slot(index: $0, asset: photos[$0]) }
    }

    private var deck: some View {
        GeometryReader { g in
            ZStack {
                // Behind the photo grown big, the rest darkens.
                if zoomed {
                    Color.black.opacity(0.85)
                        .frame(width: g.size.width * 8, height: g.size.height * 8)
                        .zIndex(Double(-index) - 0.5)
                        .transition(.opacity)
                }
                ForEach(visible) { slot in
                    let i = slot.index
                    let top = i == index
                    PhotoCard(
                        asset: slot.asset,
                        size: g.size,
                        lean: top && !rising ? drag.width / Self.far : 0,
                        rise: top && rising ? -drag.height / Self.far : 0,
                        top: top,
                        favorite: isFavorite(slot.asset),
                        albums: top ? albumsTag(slot.asset) : nil,
                        was: choice(slot.asset),
                        dim: dim(i))
                        // Pinched in, the one on top grows over the screen.
                        .scaleEffect(top ? zoom * pinch : behind(i))
                        // With Reduce Motion it fades instead of flying off.
                        .opacity(Motion.reduced && i < index ? 0 : 1)
                        .rotationEffect(.degrees(top ? Double(drag.width / 24) : 0))
                        .offset(offset(slot, size: g.size))
                        .zIndex(Double(-i))
                        .allowsHitTesting(top)
                        // Swiping is not there with VoiceOver: the same, as actions.
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: Text("Keep")) { decide(.keep) }
                        .accessibilityAction(named: Text("Mark to delete")) { decide(.delete) }
                        .accessibilityAction(named: Text("Review later")) { later() }
                        .accessibilityHidden(!top)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            // Grown big, the whole screen moves it.
            .contentShape(Rectangle().inset(by: zoomed ? -2000 : 0))
            // Alongside a video's own controls.
            .simultaneousGesture(swipe)
            .simultaneousGesture(magnify)
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { zoomToggle(at: $0.location) })
            .overlay(alignment: .top) {
                TipView(swipeTip)
                    .padding(12)
            }
            .onAppear { card = g.size }
            .onChange(of: g.size) { _, new in card = new }
        }
        .padding(.top, 8)
    }

    /// The ones behind the top, darker so the top stands out; the next one
    /// lights up as the top is dragged away.
    private func dim(_ i: Int) -> Double {
        guard i > index else { return 0 }
        let away = Double(min(max(abs(drag.width), -drag.height, 0) / Self.far, 1))
        return i == index + 1 ? 0.45 * (1 - away) : 0.45
    }

    /// The ones behind the top, a little smaller; all the same with Reduce
    /// Motion.
    private func behind(_ i: Int) -> CGFloat {
        if Motion.reduced || i <= index { return 1 }
        return i == index + 1 ? 0.97 : 0.94
    }

    /// The one on top follows the thumb; the one behind went where its
    /// decision sent it, or up if it was passed by.
    private func offset(_ slot: Slot, size: CGSize) -> CGSize {
        if slot.index == index {
            return CGSize(width: drag.width + pan.width + moving.width, height: drag.height + pan.height + moving.height)
        }
        guard slot.index < index, !Motion.reduced else { return .zero }
        switch choice(slot.asset) {
        case .delete: return CGSize(width: -size.width * 1.6, height: 0)
        case .keep: return CGSize(width: size.width * 1.6, height: 0)
        case .undecided: return CGSize(width: 0, height: -size.height * 1.4)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { change in
                // Pinched in, one finger moves the photo; two fingers only
                // pinch.
                if pinched { return }
                if zoomed {
                    moving = change.translation
                } else {
                    drag = change.translation
                }
            }
            .onEnded { end in
                if pinched {
                    animate(.snappy) { drag = .zero }
                    return
                }
                if zoomed {
                    let total = CGSize(width: pan.width + end.translation.width, height: pan.height + end.translation.height)
                    animate(.snappy) {
                        moving = .zero
                        pan = clamped(total)
                    }
                    return
                }
                let (x, y) = (end.translation.width, end.translation.height)
                let thrown = end.predictedEndTranslation
                // Thrown the same way it was dragged.
                if -y > abs(x) {
                    if canWait && (-y > Self.far || (-thrown.height > Self.far * 2.5 && y < 0)) {
                        later()
                    } else {
                        animate(.snappy) { drag = .zero }
                    }
                } else if abs(x) > Self.far || (abs(thrown.width) > Self.far * 2.5 && x * thrown.width > 0) {
                    decide(x < 0 ? .delete : .keep)
                } else {
                    animate(.snappy) { drag = .zero }
                }
            }
    }

    /// Two fingers make the photo on top grow out of its card, over the
    /// screen: up to 4 times, and back into the card below its size.
    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                pinched = true
                drag = .zero
                pinch = value.magnification
                // The point between the fingers stays under them.
                moving = toward(value.startLocation, from: 1, to: value.magnification)
            }
            .onEnded { value in
                let new = min(max(zoom * value.magnification, 1), Self.maxZoom)
                let final = new < 1.05 ? 1 : new
                let moved = toward(value.startLocation, from: zoom, to: final)
                animate(.snappy) {
                    pinch = 1
                    moving = .zero
                    zoom = final
                    pan = zoom == 1 ? .zero : clamped(CGSize(width: pan.width + moved.width, height: pan.height + moved.height))
                }
                // The fingers' drag ends about now: not a swipe.
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    pinched = false
                }
            }
    }

    /// A double tap zooms in where it was, or back to whole.
    private func zoomToggle(at point: CGPoint) {
        guard index < photos.count else { return }
        animate(.snappy) {
            if zoom > 1.01 {
                zoom = 1
                pan = .zero
            } else {
                pan = toward(point, from: 1, to: 2.5)
                zoom = 2.5
                pan = clamped(pan)
            }
        }
    }

    /// How much more the photo moves, growing from `from` times its size to
    /// `to` times, so the point at `point` (in the deck) stays where it is.
    private func toward(_ point: CGPoint, from: CGFloat, to: CGFloat) -> CGSize {
        // From the photo's center as it shows now.
        let x = point.x - card.width / 2 - pan.width
        let y = point.y - card.height / 2 - pan.height
        let grow = 1 - to / from
        return CGSize(width: x * grow, height: y * grow)
    }

    /// Moved no farther than the grown photo's edges.
    private func clamped(_ offset: CGSize) -> CGSize {
        guard index < photos.count else { return .zero }
        let size = photos[index].fitted(in: card)
        let x = size.width * (zoom - 1) / 2
        let y = size.height * (zoom - 1) / 2
        return CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
    }

    private static let maxZoom: CGFloat = 4

    /// Undo, favorite and albums, spread across; in landscape a column.
    /// Keeping, marking and later are the swipes; the first two also have
    /// buttons if so chosen, each on the side its swipe goes.
    @ViewBuilder
    private func controls(column: Bool) -> some View {
        if column {
            VStack(spacing: 16) {
                if store.prefs.decideButtons {
                    HStack(spacing: 12) {
                        markButton
                        keepButton
                    }
                }
                favoriteAction(named: false)
                albumsAction(named: false)
                undoButton
            }
        } else {
            HStack(spacing: 0) {
                if store.prefs.decideButtons { markButton.frame(maxWidth: .infinity) }
                undoButton.frame(maxWidth: .infinity)
                favoriteAction(named: true).frame(maxWidth: .infinity)
                albumsAction(named: true).frame(maxWidth: .infinity)
                if store.prefs.decideButtons { keepButton.frame(maxWidth: .infinity) }
            }
        }
    }

    private var markButton: some View {
        RoundButton(systemImage: "trash", label: "Mark to delete", tint: Look.red) { decide(.delete) }
    }

    private var keepButton: some View {
        RoundButton(systemImage: "checkmark", label: "Keep", tint: Look.green) { decide(.keep) }
    }

    private var undoButton: some View {
        RoundButton(systemImage: "arrow.uturn.backward", label: "Undo") { undo() }
            .disabled(steps.isEmpty)
            .opacity(steps.isEmpty ? 0.35 : 1)
    }

    private func favoriteAction(named: Bool) -> some View {
        let on = index < photos.count && isFavorite(photos[index])
        return DeckAction(title: "Favorite", systemImage: on ? "heart.fill" : "heart", named: named) { toggleFavorite() }
    }

    private func albumsAction(named: Bool) -> some View {
        let on = useSheet ? sheet : showAlbums
        return DeckAction(
            title: "Albums",
            systemImage: on ? "rectangle.stack.fill.badge.plus" : "rectangle.stack.badge.plus",
            named: named
        ) {
            if useSheet {
                sheet.toggle()
            } else {
                animate(.snappy) { showAlbums.toggle() }
            }
        }
    }

    /// The whole deck, small: moving it, or a tap, brings that photo to the
    /// top; nothing changes place. It can be hidden, for a bigger photo.
    private var filmstrip: some View {
        VStack(spacing: 2) {
            if showStrip {
                GeometryReader { g in
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 4) {
                                ForEach(photos.indices, id: \.self) { i in
                                    thumbnail(i)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollIndicators(.hidden)
                        .scrollTargetBehavior(.viewAligned)
                        .scrollPosition(id: $centered, anchor: .center)
                        .contentMargins(.horizontal, max((g.size.width - Self.thumb.width) / 2, 0), for: .scrollContent)
                        // The position alone is not applied on opening, nor
                        // when the width changes: the photo on top in the
                        // middle, once laid out.
                        .onAppear {
                            DispatchQueue.main.async { proxy.scrollTo(index, anchor: .center) }
                        }
                        .onChange(of: g.size.width) { _, _ in
                            DispatchQueue.main.async { proxy.scrollTo(index, anchor: .center) }
                        }
                    }
                }
                .frame(height: Self.thumb.height)
                // In line with the photo, and not under the Duo's column.
                .listEdges()
                .transition(.opacity)
            }
            HStack(spacing: 4) {
                Text("\(index + 1) of \(photos.count)")
                    .monospacedDigit()
                Button {
                    animate(.snappy) { store.setPrefs { $0.hideStrip.toggle() } }
                } label: {
                    Image(systemName: showStrip ? "chevron.down" : "chevron.up")
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(showStrip ? Text("Hide the photos") : Text("Show the photos"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func thumbnail(_ i: Int) -> some View {
        let asset = photos[i]
        let mark = choice(asset)
        return Button {
            animate(.snappy) { centered = i }
        } label: {
            PhotoImage(asset: asset, size: Self.thumb)
                .id(asset.localIdentifier)
                .frame(width: Self.thumb.width, height: Self.thumb.height)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    if i == index { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary, lineWidth: 2) }
                }
                .overlay(alignment: .bottom) {
                    if mark != .undecided {
                        Circle()
                            .fill(mark == .keep ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                            .padding(3)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(i + 1) of \(photos.count)"))
    }

    // MARK: Doing

    /// The first photo from `from` not decided here, else from the top;
    /// past the end when all are.
    private func firstOpen(from: Int) -> Int {
        let isOpen = { (j: Int) in (decided[photos[j].localIdentifier] ?? .undecided) == .undecided }
        let start = min(max(from, 0), photos.count)
        return (start..<photos.count).first(where: isOpen) ?? (0..<start).first(where: isOpen) ?? photos.count
    }

    private func decide(_ choice: Choice, also: Also = .nothing) {
        guard index < photos.count else { return }
        let asset = photos[index]
        let was = self.choice(asset)
        swipeTip.invalidate(reason: .actionPerformed)
        store.decide(asset, choice)
        steps.append(.decided(asset, was: was, at: index, also: also))
        // Back in its place at once, to fade there.
        if Motion.reduced { drag = .zero }
        withAnimation(Motion.fade(.snappy(duration: 0.3))) {
            decided[asset.localIdentifier] = choice
            index = firstOpen(from: index + 1)
            drag = .zero
        } completion: {
            // Hiding the decided ones: it leaves the deck, once gone.
            guard !showDecided else { return }
            hide(asset)
        }
    }

    /// Takes a decided photo out of the deck, unless undone meanwhile.
    private func hide(_ asset: PHAsset) {
        guard decided[asset.localIdentifier] != nil, let i = photos.firstIndex(of: asset) else { return }
        withAnimation(Motion.fade(.snappy)) {
            photos.remove(at: i)
            if i < index { index -= 1 }
        }
    }

    /// Sends the photo on top to the end of the deck, still undecided: it
    /// flies up, and the next one comes forward.
    private func later() {
        guard canWait else { return }
        let asset = photos[index]
        swipeTip.invalidate(reason: .actionPerformed)
        if Motion.reduced {
            drag = .zero
            sendLast(asset)
            return
        }
        withAnimation(.snappy(duration: 0.2)) {
            drag = CGSize(width: drag.width, height: -card.height * 1.4)
        } completion: {
            // Unless something else moved the deck meanwhile.
            guard index < photos.count, photos[index] == asset else {
                drag = .zero
                return
            }
            sendLast(asset)
        }
    }

    /// The photo on top goes to the end, and the next one comes.
    private func sendLast(_ asset: PHAsset) {
        let at = index
        withAnimation(Motion.fade(.snappy(duration: 0.3))) {
            photos.append(photos.remove(at: at))
            steps.append(.later(asset, at: at))
            index = firstOpen(from: at)
            drag = .zero
        }
        heat()
    }

    private func shuffle() {
        guard canWait else { return }
        let at = index
        let order = Array(photos[at...])
        withAnimation(Motion.fade(.snappy(duration: 0.3))) {
            photos.replaceSubrange(at..., with: order.shuffled())
            steps.append(.shuffled(order, at: at))
            index = firstOpen(from: at)
        }
        heat()
    }

    private func undo() {
        guard let last = steps.popLast() else { return }
        switch last {
        case .decided(let asset, let was, let at, let also):
            let id = asset.localIdentifier
            switch also {
            case .album(let album):
                store.remove(asset, fromAlbum: album)
                setAlbum(album, of: asset, false)
            case .favorite:
                favored[id] = false
                store.setFavorite(asset, false)
            case .nothing: break
            }
            store.decide(asset, was)
            withAnimation(Motion.fade(.snappy(duration: 0.3))) {
                decided[id] = was == (before[id] ?? .undecided) ? nil : was
                if let i = photos.firstIndex(of: asset) {
                    index = i
                } else {
                    // Hidden once decided: back in its place.
                    let i = min(at, photos.count)
                    photos.insert(asset, at: i)
                    index = i
                }
            }
        case .added(let id, let asset):
            store.remove(asset, fromAlbum: id)
            setAlbum(id, of: asset, false)
            show(asset)
        case .removed(let id, let asset):
            store.putBack(asset, inAlbum: id)
            setAlbum(id, of: asset, true)
            show(asset)
        case .later(let asset, let at):
            guard let i = photos.lastIndex(of: asset) else { return }
            withAnimation(Motion.fade(.snappy(duration: 0.3))) {
                photos.insert(photos.remove(at: i), at: min(at, photos.count))
                index = min(at, photos.count - 1)
            }
            heat()
        case .shuffled(let order, let at):
            guard at + order.count == photos.count else { return }
            withAnimation(Motion.fade(.snappy(duration: 0.3))) {
                photos.replaceSubrange(at..., with: order)
                index = at
            }
            heat()
        }
    }

    /// Back from another tab, where photos may have been kept or deleted:
    /// the deck shows that, from the same place.
    private func caughtUp() {
        let ids = photos.map(\.localIdentifier)
        var alive = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            alive.insert(asset.localIdentifier)
        }
        if alive.count < photos.count {
            let before = photos[..<min(index, photos.count)].filter { !alive.contains($0.localIdentifier) }.count
            photos.removeAll { !alive.contains($0.localIdentifier) }
            index = min(index - before, photos.count)
            // Undo would bring back photos that are gone.
            steps.removeAll()
        }
        for (id, now) in store.choices(photos) where choice(of: id) != now {
            decided[id] = now
        }
        heat()
    }

    /// Brings a photo still in the deck back on top.
    private func show(_ asset: PHAsset) {
        guard let i = photos.firstIndex(of: asset), i != index else { return }
        withAnimation(Motion.fade(.snappy(duration: 0.3))) { index = i }
    }

    /// Makes the photo on top a favorite, or not; a new favorite is kept if
    /// so chosen.
    private func toggleFavorite() {
        guard index < photos.count else { return }
        let asset = photos[index]
        let on = !isFavorite(asset)
        favored[asset.localIdentifier] = on
        store.setFavorite(asset, on)
        if on && store.prefs.keepOnFavorite { decide(.keep, also: .favorite) }
    }

    // MARK: Albums

    private func strip(margins: Bool) -> some View {
        AlbumStrip(flashed: flashed, inside: topAlbums, margins: margins, tap: tap) {
            albumName = ""
            naming = true
        }
        .disabled(index >= photos.count)
    }

    /// One tap: the photo goes in the album, and, if so chosen, is kept and
    /// the next one comes. If it is already in it, it comes out.
    private func tap(_ album: PHAssetCollection) {
        guard index < photos.count else { return }
        let asset = photos[index]
        let id = album.localIdentifier
        if topAlbums.contains(id) {
            store.remove(asset, fromAlbum: id)
            setAlbum(id, of: asset, false)
            steps.append(.removed(id, asset))
            if flashed == id { flashed = nil }
            return
        }
        store.add(asset, to: album)
        added(asset, to: id)
    }

    private func added(_ asset: PHAsset, to id: String) {
        setAlbum(id, of: asset, true)
        if store.prefs.keepOnAlbum {
            decide(.keep, also: .album(id))
        } else {
            steps.append(.added(id, asset))
        }
        flash(id)
    }

    private func createAlbum(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, index < photos.count else { return }
        let asset = photos[index]
        store.createAlbum(name, with: asset) { id in
            // The new album goes first, where the thumb just was.
            store.readAlbums()
            if index < photos.count && photos[index] == asset { added(asset, to: id) }
        }
    }

    private func flash(_ id: String) {
        flashed = id
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if flashed == id { animate { flashed = nil } }
        }
    }

    /// Loads the next photos, and lets go of the ones left behind.
    private func heat() {
        guard card.width > 0 else { return }
        let start = min(index, photos.count)
        let new = Array(photos[start..<min(start + Self.ahead, photos.count)])
        let size = PhotoImage.pixels(card, scale: scale)
        let gone = warm.filter { !new.contains($0) }
        let next = new.filter { !warm.contains($0) }
        store.images.stopCachingImages(for: gone, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        store.images.startCachingImages(for: next, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        warm = new
    }

    // MARK: The end

    private var finished: some View {
        let next = nextMonth
        let compact = vertical == .compact
        // In a row where the screen is short (landscape), so they fit.
        let layout = compact ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
        return VStack(spacing: compact ? 12 : 20) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: compact ? 48 : 76))
                .foregroundStyle(Look.green)
                .accessibilityHidden(true)
            Group {
                if case .month = source {
                    Text("Month reviewed")
                } else {
                    Text("All reviewed")
                }
            }
            .font(.largeTitle.bold())
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
            if keptHere + markedHere > 0 {
                HStack(spacing: 20) {
                    Label { Text(verbatim: "\(keptHere)") } icon: { Image(systemName: "checkmark") }
                        .foregroundStyle(Look.green)
                        .accessibilityLabel(Text("Kept: \(keptHere)"))
                    Label { Text(verbatim: "\(markedHere)") } icon: { Image(systemName: "trash") }
                        .foregroundStyle(Look.red)
                        .accessibilityLabel(Text("Marked to delete: \(markedHere)"))
                }
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .accessibilityElement(children: .contain)
            }
            layout {
                if let next {
                    Button("Next month") { nav.photosPath = [next] }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(store.accent.ink)
                }
                if markedHere > 0 {
                    let marked = Button("See the marked ones") { nav.tab = .marked }
                    if next == nil {
                        marked.buttonStyle(.borderedProminent).foregroundStyle(store.accent.ink)
                    } else {
                        marked.buttonStyle(.bordered)
                    }
                }
                if !steps.isEmpty {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                        .buttonStyle(.bordered)
                }
            }
            .font(.title3.weight(.semibold))
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .padding(.top, compact ? 0 : 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// How to decide, shown over the first deck until the first swipe.
struct SwipeTip: Tip {
    var title: Text { Text("Swipe to decide") }
    var message: Text? {
        Text("Right keeps the photo, left marks it to delete, and up leaves it for later.")
    }
    var image: Image? { Image(systemName: "hand.draw") }
}

/// Hides the photos already decided, or shows them too: an eye, filled in
/// the bar when hiding.
struct HideDecidedButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        let hiding = !store.prefs.showDecided
        Button {
            store.setPrefs { $0.showDecided.toggle() }
        } label: {
            Label(hiding ? "Hide decided photos" : "Show decided photos", systemImage: hiding ? "eye.slash.circle.fill" : "eye")
        }
        .sensoryFeedback(.selection, trigger: hiding)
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
            .tint(Look.green)
            .frame(width: 28)
        Group {
            if vertical == .compact {
                HStack(spacing: 6) {
                    Text(verbatim: title).font(.headline)
                    bar
                    chevron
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
                        chevron
                    }
                    if let date {
                        Text(date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .foregroundStyle(Color.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// It opens a menu, as a title menu in Apple's apps.
    private var chevron: some View {
        Image(systemName: "chevron.down")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
    }
}

/// Favorite or albums: an icon, with its name under it.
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
    /// The albums it is in: the first one's name, and how many more.
    var albums: (name: String, more: Int, all: [String])?
    /// What was decided about it, here or before.
    var was: Choice = .undecided
    /// How much darker it is, behind the one on top.
    var dim: Double = 0

    /// Red marks, green keeps; waiting decides nothing, so gray.
    private var tint: Color { rise > 0 ? Color(uiColor: .systemGray) : lean < 0 ? Look.red : Look.green }
    private var glyph: String { rise > 0 ? "clock" : lean < 0 ? "trash" : "checkmark" }
    private var strength: CGFloat { min(max(abs(lean), rise), 1) }

    var body: some View {
        Group {
            if top && asset.mediaType == .video {
                VideoCard(asset: asset, size: asset.fitted(in: size), target: size)
                    // Above, clear of the player's own controls.
                    .overlay(alignment: .topTrailing) { VideoBadge(asset: asset).allowsHitTesting(false) }
            } else if top && asset.isAnimated {
                AnimatedImage(asset: asset, size: asset.fitted(in: size), target: size)
                    .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            } else if top && asset.mediaSubtypes.contains(.photoLive) {
                LiveCard(asset: asset, size: asset.fitted(in: size), target: size)
            } else {
                PhotoImage(asset: asset, size: asset.fitted(in: size), fill: false, target: size)
                    .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            }
        }
        .overlay(alignment: .bottomLeading) { FavoriteBadge(on: favorite) }
        .overlay(alignment: .topLeading) {
            if let albums { AlbumsBadge(name: albums.name, more: albums.more, all: albums.all) }
        }
        .overlay(alignment: .top) {
            if was != .undecided { DecidedTag(kept: was == .keep) }
        }
        .overlay {
            tint.opacity(strength * 0.28).allowsHitTesting(false)
        }
        .overlay {
            Color.black.opacity(dim).allowsHitTesting(false)
        }
        .overlay {
            Glyph(name: glyph, size: 88)
                .foregroundStyle(tint.ink)
                .frame(width: 88, height: 88)
                .background(tint, in: Circle())
                .opacity(strength)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

/// The albums a photo is in: the first one's name, and "+2" for two more.
private struct AlbumsBadge: View {
    let name: String
    let more: Int
    let all: [String]

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "rectangle.stack")
            Text(name)
                .lineLimit(1)
            if more > 0 {
                Text(verbatim: "+\(more)")
                    .monospacedDigit()
                    .layoutPriority(1)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.black.opacity(0.55), in: Capsule())
        .frame(maxWidth: 180, alignment: .leading)
        .padding(6)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("In \(all.formatted(.list(type: .and)))"))
        .transition(.opacity)
    }
}

/// What was decided about a photo the deck shows again.
private struct DecidedTag: View {
    let kept: Bool

    var body: some View {
        Group {
            if kept {
                Label("Kept", systemImage: "checkmark")
            } else {
                Label("Marked", systemImage: "trash")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(kept ? Look.green.ink : Look.red.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(kept ? Look.green : Look.red, in: Capsule())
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
    @Environment(\.tabShown) private var tabShown
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    /// Coming from iCloud: how much has arrived, 0 to 1.
    @State private var download: Double?
    @State private var failed = false
    /// Silenced with the player's button: the next videos start silent too,
    /// while the app runs.
    private static var muted = false

    var body: some View {
        ZStack {
            PhotoImage(asset: asset, size: size, fill: false, target: target, cloud: false)
            if let player {
                VideoPlayer(player: player)
                    .frame(width: size.width, height: size.height)
            }
        }
        .overlay(alignment: .bottom) {
            if player == nil { CloudStatus(download: download, failed: failed) }
        }
        .task(id: asset.localIdentifier) {
            download = nil
            failed = false
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .automatic
            // Only while it comes from iCloud; off the main thread.
            options.progressHandler = { part, _, _, _ in
                guard part < 1 else { return }
                DispatchQueue.main.async { download = part }
            }
            let item: AVPlayerItem? = await withCheckedContinuation { done in
                PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, info in
                    let error = info?[PHImageErrorKey] != nil
                    DispatchQueue.main.async { if error { failed = true } }
                    done.resume(returning: item)
                }
            }
            download = nil
            guard let item, !Task.isCancelled else { return }
            let player = AVQueuePlayer()
            player.isMuted = Self.muted
            looper = AVPlayerLooper(player: player, templateItem: item)
            self.player = player
            if tabShown { player.play() }
        }
        .onChange(of: tabShown) { _, shown in
            if shown { player?.play() } else { player?.pause() }
        }
        .onDisappear {
            if let player { Self.muted = player.isMuted }
            player?.pause()
            player = nil
            looper = nil
        }
    }
}

/// A Live Photo on top of the deck: it plays while the finger stays on it,
/// with the system's own view, as in Photos.
private struct LiveCard: View {
    @Environment(\.displayScale) private var scale
    let asset: PHAsset
    let size: CGSize
    let target: CGSize
    @State private var live: PHLivePhoto?
    @State private var request: PHImageRequestID?

    var body: some View {
        PhotoImage(asset: asset, size: size, fill: false, target: target)
            .overlay {
                if let live {
                    LivePhotoView(live: live)
                        .frame(width: size.width, height: size.height)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                Image(uiImage: PHLivePhotoView.livePhotoBadgeImage(options: .overContent))
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityLabel(Text("Live Photo"))
            }
            .onAppear {
                let options = PHLivePhotoRequestOptions()
                options.isNetworkAccessAllowed = true
                options.deliveryMode = .opportunistic
                request = PHImageManager.default().requestLivePhoto(
                    for: asset, targetSize: PhotoImage.pixels(target, scale: scale), contentMode: .aspectFit, options: options
                ) { found, _ in
                    if let found { live = found }
                }
            }
            .onDisappear {
                if let request { PHImageManager.default().cancelImageRequest(request) }
                request = nil
                live = nil
            }
    }
}

private struct LivePhotoView: UIViewRepresentable {
    let live: PHLivePhoto

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = live
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== live { view.livePhoto = live }
    }
}

/// The albums in a sheet over the lower half, as Photos' "Add to Album":
/// search one, or make it with the name typed. The photo stays above it,
/// and can still be swiped.
private struct AlbumSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The album a photo just went into.
    let flashed: String?
    /// The albums the photo is in: a tap takes it out.
    let inside: Set<String>
    let canUndo: Bool
    let tap: (PHAssetCollection) -> Void
    let create: (String) -> Void
    let undo: () -> Void
    @State private var search = ""
    @State private var naming = false
    @State private var name = ""

    private var typed: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func hint(_ isIn: Bool) -> Text {
        albumHint(isIn: isIn, keeps: store.prefs.keepOnAlbum)
    }

    private var matches: [PHAssetCollection] {
        typed.isEmpty ? store.albums : store.albums.filter { ($0.localizedTitle ?? "").localizedStandardContains(typed) }
    }

    /// No album has exactly the name typed.
    private var isNew: Bool {
        !typed.isEmpty && !store.albums.contains { ($0.localizedTitle ?? "").localizedCaseInsensitiveCompare(typed) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            List {
                if isNew {
                    Button {
                        create(typed)
                        search = ""
                    } label: {
                        Label("Create “\(typed)”", systemImage: "plus")
                    }
                } else if typed.isEmpty {
                    Button {
                        name = ""
                        naming = true
                    } label: {
                        Label("New album", systemImage: "plus")
                    }
                }
                ForEach(matches, id: \.localIdentifier) { album in
                    let isIn = inside.contains(album.localIdentifier)
                    Button {
                        tap(album)
                    } label: {
                        HStack(spacing: 12) {
                            Group {
                                if let cover = store.cover(of: album) {
                                    PhotoImage(asset: cover, size: CGSize(width: 44, height: 44))
                                } else {
                                    Color(uiColor: .secondarySystemFill)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(album.localizedTitle ?? "")
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if isIn || album.localIdentifier == flashed {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.tint)
                                    .transition(.scale)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isIn ? .isSelected : [])
                    .accessibilityHint(hint(isIn))
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search or create"))
            .onSubmit(of: .search) {
                if isNew {
                    create(typed)
                    search = ""
                }
            }
            .navigationTitle("Albums")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                        .disabled(!canUndo)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New album", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Create") { create(name) }
                Button("Cancel", role: .cancel) {}
            } message: {
                if store.prefs.keepOnAlbum {
                    Text("The photo goes in it and is kept.")
                } else {
                    Text("The photo goes in it.")
                }
            }
        }
    }
}

/// The deck's settings, in Settings: what keeps a photo on its own, and how
/// to choose an album.
struct DeckSettingsSections: View {
    @Environment(Store.self) private var store

    var body: some View {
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
        .tint(store.accent)
        Section {
            Toggle(isOn: bind(\.decideButtons)) {
                Label("Buttons to keep and mark", systemImage: "hand.tap")
            }
        } footer: {
            Text("To decide without swiping. Swiping still works.")
        }
        .tint(store.accent)
        Section("Choosing an album") {
            Picker("Choosing an album", selection: bind(\.albumSheet)) {
                choice("Row", detail: "Under the photo", symbol: "rectangle.bottomhalf.inset.filled").tag(false)
                choice("Sheet", detail: "Over the lower half, with search", symbol: "rectangle.portrait.bottomhalf.inset.filled")
                    .tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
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

/// What a tap on an album does.
private func albumHint(isIn: Bool, keeps: Bool) -> Text {
    if isIn { return Text("Takes the photo out of this album.") }
    return keeps ? Text("Adds the photo to this album and keeps it.") : Text("Adds the photo to this album.")
}

/// The albums under the photo, as Slidebox and Photos' own pickers do it in
/// one row: a tap puts the photo in one and keeps it, or takes it out of
/// one it is in (checked); the first one makes a new album.
private struct AlbumStrip: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The album a photo just went into.
    let flashed: String?
    /// The albums the photo is in: a tap takes it out.
    let inside: Set<String>
    /// The list's margins inside the row, so it scrolls to the screen's
    /// edges (not where the row is already inside them).
    let margins: Bool
    let tap: (PHAssetCollection) -> Void
    let create: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button(action: create) {
                    Label("New album", systemImage: "plus")
                }
                ForEach(store.albums, id: \.localIdentifier) { album in
                    let isIn = inside.contains(album.localIdentifier)
                    let done = isIn || album.localIdentifier == flashed
                    let button = Button {
                        tap(album)
                    } label: {
                        Label(album.localizedTitle ?? "", systemImage: done ? "checkmark" : "rectangle.stack")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    // In it: filled, as a chosen one.
                    Group {
                        if done {
                            button.buttonStyle(.borderedProminent).foregroundStyle(store.accent.ink)
                        } else {
                            button
                        }
                    }
                    .accessibilityAddTraits(isIn ? .isSelected : [])
                    .accessibilityHint(albumHint(isIn: isIn, keeps: store.prefs.keepOnAlbum))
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
