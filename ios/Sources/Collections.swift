import Photos
import SwiftUI

/// Photos to review together, besides a month: the recent ones, a kind of
/// photo, or an album.
enum PhotoSet: Hashable {
    case today, yesterday, week
    case shuffle, favorites, similar, screenshots, videos, longVideos, photos, recordings, live, portraits, animated
    /// The photos in none of the user's albums.
    case notInAlbum
    /// One of the user's albums (its `localIdentifier`).
    case album(String)

    static let recents: [PhotoSet] = [.today, .yesterday, .week]
    static let types: [PhotoSet] = [
        .shuffle, .favorites, .similar, .screenshots, .videos, .longVideos, .photos, .recordings, .live, .portraits, .animated,
    ]

    var isAlbum: Bool {
        switch self {
        case .album, .notInAlbum: true
        default: false
        }
    }

    /// The name, but an album's, which is the user's.
    var name: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .week: String(localized: "Last 7 days")
        case .shuffle: String(localized: "Shuffle")
        case .favorites: String(localized: "Favorites")
        case .similar: String(localized: "Similar")
        case .screenshots: String(localized: "Screenshots")
        case .videos: String(localized: "Videos")
        case .longVideos: String(localized: "Long videos")
        case .photos: String(localized: "Photos")
        case .recordings: String(localized: "Screen recordings")
        case .live: String(localized: "Live Photos")
        case .portraits: String(localized: "Portraits")
        case .animated: String(localized: "Animated")
        case .notInAlbum: String(localized: "Not in an album")
        case .album: ""
        }
    }

    /// The symbol Photos uses for it.
    var symbol: String? {
        switch self {
        case .shuffle: "shuffle"
        case .favorites: "heart.fill"
        case .similar: "square.on.square"
        case .screenshots: "camera.viewfinder"
        case .videos: "video.fill"
        case .longVideos: "film.stack"
        case .photos: "photo"
        case .recordings: "record.circle"
        case .live: "livephoto"
        case .portraits: "cube"
        case .animated: "square.stack.3d.forward.dottedline"
        default: nil
        }
    }
}

/// How far a collection's or album's review is, and the photo it shows.
struct CollectionInfo {
    let progress: Progress
    let cover: PHAsset?
    /// An album's name.
    let title: String?

    var left: Int { Int(progress.total) - Int(progress.decided) }
}

extension Store {
    func title(of set: PhotoSet) -> String {
        if case .album = set { return collections[set]?.title ?? "" }
        return set.name
    }
}

/// The recent photos, each kind of photo, and the albums, each with how much
/// is left to review. Tap one to review it.
struct CollectionsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var resetting: PhotoSet?
    @State private var albumName = ""

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 12)]

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.collectionsPath) {
            ScrollView {
                if store.canRead {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        group("Recent", PhotoSet.recents)
                        group("Types", PhotoSet.types)
                        albums
                    }
                    .listEdges()
                    .padding(.bottom, 20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .overlay {
                if !store.canRead {
                    ContentUnavailableView("Sentei can't see your photos", systemImage: "lock")
                } else if store.collections.isEmpty {
                    ProgressView()
                }
            }
            .navigationTitle("Collections")
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .primaryAction) { HideDoneButton() }
                }
            }
            .navigationDestination(for: PhotoSet.self) { DeckView(source: .set($0)).id($0) }
            .onAppear { store.readCollections() }
            .alert("New album", isPresented: $nav.newAlbum) {
                TextField("Name", text: $albumName)
                Button("Create") {
                    let name = albumName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { store.createAlbum(name) }
                    albumName = ""
                }
                Button("Cancel", role: .cancel) { albumName = "" }
            }
            .modifier(ResetDialog(resetting: $resetting))
        }
    }

    /// The ones with photos, and only those left to review if so chosen.
    private func shown(_ sets: [PhotoSet]) -> [PhotoSet] {
        sets.filter { set in
            guard let info = store.collections[set], info.progress.total > 0 else { return false }
            return !store.prefs.hideDone || info.left > 0
        }
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, _ sets: [PhotoSet]) -> some View {
        let list = shown(sets)
        if !list.isEmpty {
            Text(title)
                .font(.title3.bold())
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(list, id: \.self) { set in
                    let info = store.collections[set]
                    NavigationLink(value: set) {
                        CoverCard(
                            cover: info?.cover,
                            title: store.title(of: set),
                            left: info?.left ?? 0,
                            symbol: set.symbol)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { resetButton(set) }
                }
            }
        }
    }

    @ViewBuilder
    private var albums: some View {
        let all = [PhotoSet.notInAlbum] + store.albumList
        let list = shown(all)
        HStack {
            Text("Albums").font(.title3.bold())
                + Text(verbatim: " \(store.albumList.count)").font(.title3.bold()).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if !nav.rail {
                Button("New album", systemImage: "plus") { nav.newAlbum = true }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .padding(.top, 12)
        .accessibilityAddTraits(.isHeader)
        ForEach(list, id: \.self) { set in
            let info = store.collections[set]
            NavigationLink(value: set) {
                AlbumRow(cover: info?.cover, title: store.title(of: set), left: info?.left ?? 0)
            }
            .buttonStyle(.plain)
            .contextMenu { resetButton(set) }
        }
        if store.prefs.hideDone && list.count < all.filter({ (store.collections[$0]?.progress.total ?? 0) > 0 }).count {
            HStack(spacing: 4) {
                Text("Reviewed ones are hidden.")
                Button("Show all") { store.setPrefs { $0.hideDone = false } }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func resetButton(_ set: PhotoSet) -> some View {
        if (store.collections[set]?.progress.decided ?? 0) > 0 {
            Button(set.isAlbum ? "Reset album" : "Reset collection", systemImage: "arrow.counterclockwise", role: .destructive) {
                resetting = set
            }
        }
    }
}

/// Asks before starting a collection's or album's review again.
private struct ResetDialog: ViewModifier {
    @Environment(Store.self) private var store
    @Binding var resetting: PhotoSet?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Start the review again?",
            isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
            titleVisibility: .visible,
            presenting: resetting
        ) { set in
            Button(set.isAlbum ? "Reset album" : "Reset collection", role: .destructive) {
                Task { await store.reset(.set(set)) }
            }
        } message: { _ in
            Text("The photos you kept are to review again. Marked ones stay marked.")
        }
    }
}

/// Shows the reviewed ones too, or hides them: in the bar, an eye that
/// fills when hiding.
struct HideDoneButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        let on = store.prefs.hideDone
        Button {
            store.setPrefs { $0.hideDone.toggle() }
        } label: {
            Label(on ? "Only those to review" : "All", systemImage: on ? "eye.slash.circle.fill" : "eye")
        }
        .sensoryFeedback(.selection, trigger: on)
    }
}

/// A month or a collection, as a card: its photo, its name, and how many are
/// left to review.
struct CoverCard: View {
    @Environment(Store.self) private var store
    let cover: PHAsset?
    let title: String
    let left: Int
    var symbol: String?
    /// The one to continue: outlined, with a word over it.
    var resume = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16) }

    var body: some View {
        Color.clear
            .aspectRatio(0.75, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    if let cover {
                        PhotoImage(asset: cover, size: g.size)
                            // Another photo is another request.
                            .id(cover.localIdentifier)
                    } else {
                        Color(uiColor: .secondarySystemFill)
                    }
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if left == 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    } else {
                        Text(left, format: .number)
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(left)))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .foregroundStyle(.white)
                .padding(10)
            }
            .overlay(alignment: .topLeading) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .padding(9)
                }
            }
            .clipShape(shape)
            .overlay {
                if resume { shape.strokeBorder(store.accent, lineWidth: 3) }
            }
            .overlay(alignment: .top) {
                if resume {
                    Text("Continue")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(store.accent.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(store.accent, in: Capsule())
                        .offset(y: -10)
                }
            }
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(left == 0 ? Text("Reviewed") : Text("\(left) to review"))
            .accessibilityHint(resume ? Text("Continue") : Text(verbatim: ""))
    }
}

/// An album in the list: its name and how many are left, and its photo.
struct AlbumRow: View {
    let cover: PHAsset?
    let title: String
    let left: Int

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Group {
                    if left == 0 {
                        Label("Reviewed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Look.green)
                    } else {
                        Text("\(left) to review")
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: Double(left)))
                    }
                }
                .font(.subheadline)
                .monospacedDigit()
            }
            Spacer(minLength: 8)
            Group {
                if let cover {
                    PhotoImage(asset: cover, size: CGSize(width: 56, height: 56))
                        .id(cover.localIdentifier)
                } else {
                    Color(uiColor: .secondarySystemFill)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
