import Photos
import SwiftUI

/// A month's photos still to review, as a deck: swipe right to keep one,
/// left to mark it to delete, up to see it again at the end, or use the
/// buttons. Each decision is saved at once, so leaving halfway loses
/// nothing; sending one for later is not saved.
struct DeckView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.displayScale) private var scale
    @Environment(\.verticalSizeClass) private var vertical
    let month: Month

    @State private var photos: [PHAsset] = []
    /// What was decided here: one per photo behind the current one.
    @State private var choices: [Choice] = []
    /// Everything done here, last one last: what undo takes back.
    @State private var steps: [Step] = []
    @State private var drag: CGSize = .zero
    @State private var opened = false
    /// The photos loading ahead.
    @State private var warm: [PHAsset] = []
    @State private var card: CGSize = .zero
    /// The album a photo just went into, shown for a moment.
    @State private var flashed: String?
    /// Asking for a new album's name.
    @State private var naming = false
    @State private var albumName = ""

    private enum Step {
        case decided
        /// Sent to the end of the deck.
        case later
        /// Put in this album, and kept.
        case album(String)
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

    /// How far a photo has to be dragged, or thrown, to decide.
    private static let far: CGFloat = 100
    /// Photos loaded ahead of the one on top.
    private static let ahead = 6
    /// The buttons: keep and mark, and undo and later.
    private static let big: CGFloat = 60
    private static let small: CGFloat = 44

    var body: some View {
        Group {
            if opened && current >= photos.count {
                finished
            } else if vertical == .compact {
                // Landscape: the buttons beside the photo, which needs all
                // the height there is.
                HStack(spacing: 16) {
                    VStack(spacing: 12) {
                        deck
                        strip(margins: false)
                    }
                    buttons(column: true)
                }
                .listEdges()
            } else {
                VStack(spacing: 12) {
                    deck.listEdges()
                    strip(margins: true)
                    buttons(column: false)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(Text(verbatim: month.title))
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
            if current < photos.count {
                ToolbarItem(placement: .principal) {
                    TakenTitle(date: photos[current].creationDate)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text(verbatim: "\(current + 1)/\(photos.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: steps.count)
        // Crossing the line, so the thumb knows before letting go.
        .sensoryFeedback(trigger: past) { _, now in now ? .selection : nil }
        .onAppear {
            guard !opened else { return }
            photos = store.pending(month)
            store.readAlbums()
            opened = true
        }
        .alert("New album", isPresented: $naming) {
            TextField("Name", text: $albumName)
            Button("Create") { createAlbum() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The photo goes in it and is kept.")
        }
        .onChange(of: current) { _, _ in heat() }
        .onChange(of: card) { _, _ in
            // Loaded for another size (the phone turned or unfolded).
            store.images.stopCachingImagesForAllAssets()
            warm = []
            heat()
        }
        .onDisappear {
            // Only its own: the next month's deck may be loading already.
            let size = PhotoImage.pixels(card, scale: scale)
            store.images.stopCachingImages(for: warm, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
            warm = []
            store.refresh()
        }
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
                        rise: top && rising ? -drag.height / Self.far : 0)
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
            .gesture(swipe)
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

    private func decide(_ choice: Choice, step: Step = .decided) {
        guard current < photos.count else { return }
        store.decide(photos[current], choice)
        steps.append(step)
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
                steps.append(.later)
                drag = .zero
            }
            heat()
        }
    }

    private func undo() {
        guard let last = steps.popLast() else { return }
        switch last {
        case .decided, .album:
            let asset = photos[current - 1]
            if case .album(let id) = last { store.remove(asset, fromAlbum: id) }
            store.decide(asset, .undecided)
            withAnimation(.snappy(duration: 0.3)) { _ = choices.removeLast() }
        case .later:
            // The last one sent for later is the last of the deck.
            withAnimation(.snappy(duration: 0.3)) { photos.insert(photos.removeLast(), at: current) }
            heat()
        }
    }

    // MARK: Albums

    private func strip(margins: Bool) -> some View {
        AlbumStrip(flashed: flashed, margins: margins, add: add) {
            albumName = ""
            naming = true
        }
        .disabled(current >= photos.count)
    }

    /// One tap: the photo goes in the album, is kept, and the next one comes.
    private func add(_ album: PHAssetCollection) {
        guard current < photos.count else { return }
        store.add(photos[current], to: album)
        decide(.keep, step: .album(album.localIdentifier))
        flash(album.localIdentifier)
    }

    private func createAlbum() {
        let name = albumName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, current < photos.count else { return }
        let asset = photos[current]
        store.createAlbum(name, with: asset) { id in
            // The new album goes first, where the thumb just was.
            store.readAlbums()
            if current < photos.count && photos[current] == asset {
                decide(.keep, step: .album(id))
                flash(id)
            }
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
    }

    // MARK: The end

    private var finished: some View {
        let next = nextMonth
        // In a row where the screen is short (landscape), so they fit.
        let layout = vertical == .compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        return ContentUnavailableView {
            Label("Month reviewed", systemImage: "checkmark.circle")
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

    /// The next month of the list with photos left to review: below this
    /// one, or else from the top.
    private var nextMonth: Month? {
        let months = store.months
        let here = months.firstIndex { $0.id == month.id } ?? -1
        let order = months[(here + 1)...] + months[..<max(here, 0)]
        return order.first { $0.id != month.id && $0.decided < $0.total }
    }
}

/// A photo of the deck, whole, with what letting go would do.
private struct PhotoCard: View {
    let asset: PHAsset
    let size: CGSize
    /// -1 about to be marked, 1 about to be kept.
    let lean: CGFloat
    /// 1 about to wait for later.
    var rise: CGFloat = 0

    /// Red marks, green keeps; waiting decides nothing, so gray.
    private var tint: Color { rise > 0 ? Color(uiColor: .systemGray) : lean < 0 ? .red : .green }
    private var glyph: String { rise > 0 ? "clock" : lean < 0 ? "trash" : "checkmark" }
    private var strength: CGFloat { min(max(abs(lean), rise), 1) }

    var body: some View {
        PhotoImage(asset: asset, size: asset.fitted(in: size), fill: false, target: size)
            .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            .overlay(alignment: .bottomLeading) { FavoriteBadge(asset: asset) }
            .overlay { tint.opacity(strength * 0.28) }
            .overlay {
                Glyph(name: glyph, size: 88)
                    .foregroundStyle(.white)
                    .frame(width: 88, height: 88)
                    .background(tint, in: Circle())
                    .opacity(strength)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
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
                    .accessibilityHint(Text("Adds the photo to this album and keeps it."))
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
