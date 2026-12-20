import Observation
import Photos
import SwiftUI
import UIKit

/// The gallery as the screens see it. PhotoKit has the photos; Rust
/// (`Library`) keeps the user's decisions and does the counting; this keeps
/// what is on screen and reloads it after changes.
@Observable
final class Store {
    @ObservationIgnored let library: Library
    /// Thumbnails and photos, with the next ones loaded ahead.
    @ObservationIgnored let images = PHCachingImageManager()

    /// What the user lets the app see.
    private(set) var access: PHAuthorizationStatus
    var canRead: Bool { access == .authorized || access == .limited }
    /// The gallery was read at least once.
    private(set) var loaded = false

    private(set) var months: [Month] = []
    /// The photos waiting to be deleted, newest first.
    private(set) var marked: [PHAsset] = []
    /// How many: for the tab, up to date after each decision (the list is
    /// read only when a tab opens).
    private(set) var markedCount = 0
    private(set) var review: Review
    /// The user's own albums that take photos: the last used here first,
    /// then the most used, then the rest as Photos orders them.
    private(set) var albums: [PHAssetCollection] = []
    /// What could not be saved or deleted, for the alert.
    var error: String?
    /// The order and filters, the deck's settings, and the month reviewed
    /// last.
    private(set) var prefs: Prefs
    /// Each collection's and album's review, once read.
    private(set) var collections: [PhotoSet: CollectionInfo] = [:]
    /// The user's albums as Photos orders them, for the Collections tab.
    private(set) var albumList: [PhotoSet] = []
    @ObservationIgnored private var readingCollections = false
    @ObservationIgnored private var collectionsAgain = false
    /// Something changed since the collections were read: decisions, the
    /// gallery or the albums. Without it, opening a tab reads nothing.
    @ObservationIgnored private var collectionsStale = true

    /// The app's color: 0 the system's, `n` the list's `n - 1`, 255 the
    /// user's own.
    private(set) var accentIndex: UInt8 = 0
    /// The user's own color, red, green and blue (Rust's Vec<u8> arrives as
    /// Data).
    private var accentRGB = Data([0, 0, 0])
    /// Asks for Face ID, Touch ID or the passcode when the app opens.
    private(set) var locked = false

    /// The system's library, newest first: Rust's positions are positions in
    /// it. It reads each photo only when asked for it.
    @ObservationIgnored private var fetched: PHFetchResult<PHAsset>?
    @ObservationIgnored private var observer: LibraryObserver?
    /// A reload is reading the gallery: changes meanwhile wait for it.
    @ObservationIgnored private var reading = false
    /// The gallery changed while it was being read: read it once more.
    @ObservationIgnored private var readAgain = false
    /// Decisions are saved here, one after another: each waits for the disk,
    /// which would make swiping stutter on the main thread.
    @ObservationIgnored private let saving = DispatchQueue(label: "saving", qos: .userInitiated)

    /// Opens the data in Application Support/Sentei, creating it on first
    /// launch.
    init() throws {
        let dir = URL.applicationSupportDirectory.appending(path: "Sentei", directoryHint: .isDirectory)
        library = try Library.open(dir: dir.path(percentEncoded: false))
        Similar.shared.library = library
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        review = library.review()
        prefs = library.prefs()
        readPreferences()
        if canRead { start() }
    }

    // MARK: The gallery

    func requestAccess() {
        Task { @MainActor in
            access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            if canRead { start() }
        }
    }

    func checkAccess() {
        let now = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard now != access else { return }
        access = now
        if canRead { start() }
    }

    private func start() {
        if observer == nil {
            let observer = LibraryObserver { [weak self] change in
                DispatchQueue.main.async { self?.libraryChanged(change) }
            }
            PHPhotoLibrary.shared().register(observer)
            self.observer = observer
        }
        reload()
    }

    private func libraryChanged(_ change: PHChange) {
        guard let fetched, change.changeDetails(for: fetched) != nil else { return }
        reload()
    }

    /// Reads the gallery again: off the main thread, since a big one takes a
    /// moment. One read at a time: the many changes iCloud makes while it
    /// syncs become one more read, not one each.
    func reload() {
        guard !reading else {
            readAgain = true
            return
        }
        reading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let found = PHAsset.fetchAssets(with: options)
            var photos: [Photo] = []
            photos.reserveCapacity(found.count)
            found.enumerateObjects { asset, _, _ in
                photos.append(
                    Photo(
                        id: asset.localIdentifier,
                        taken: asset.creationDate.map { Int64($0.timeIntervalSince1970) }))
            }
            let all = photos
            DispatchQueue.main.async {
                // Together, so positions always match the photos they mean.
                self.fetched = found
                self.library.load(photos: all)
                self.show()
                self.loaded = true
                self.reading = false
                self.readCollections(force: true)
                if self.readAgain {
                    self.readAgain = false
                    self.reload()
                }
            }
        }
    }

    /// Shows the decisions saved so far, once they all are. Not animated,
    /// right away: for a tab about to show, so it does not move as it opens.
    func refresh(animated: Bool = true) {
        if animated {
            saving.async {
                DispatchQueue.main.async { self.show() }
            }
        } else {
            saving.sync {}
            show(animated: false)
        }
        readCollections()
    }

    /// Smoothly: cards and counts change in place, and marked photos kept
    /// leave their place.
    private func show(animated: Bool = true) {
        let months = library.months()
        let marked = assets(library.marked())
        let review = library.review()
        // Only what changed: a new list of the same photos would still
        // draw them again.
        let same = marked.map(\.localIdentifier) == self.marked.map(\.localIdentifier)
        let update = {
            if months != self.months { self.months = months }
            if !same { self.marked = marked }
            if marked.count != self.markedCount { self.markedCount = marked.count }
            if review != self.review { self.review = review }
        }
        if animated {
            withAnimation(.snappy, update)
        } else {
            update()
        }
    }

    /// The months in the order and with the filter chosen; the photos
    /// without a date always last.
    var shownMonths: [Month] {
        let dated = months.filter { $0.year != 0 }
        let undated = months.filter { $0.year == 0 }
        let ordered = (prefs.oldestFirst ? Array(dated.reversed()) : dated) + undated
        return prefs.pendingMonths ? ordered.filter { $0.decided < $0.total } : ordered
    }

    /// The month reviewed last, while it is not done: the one to continue.
    func resumes(_ month: Month) -> Bool {
        month.year != 0 && month.year == prefs.lastYear && month.month == prefs.lastMonth
            && month.decided > 0 && month.decided < month.total
    }

    /// The photos a deck shows: those still to review, or all of them.
    @MainActor
    func photos(of source: DeckSource, all: Bool) async -> [PHAsset] {
        switch source {
        case .month(let month):
            return assets(saving.sync { library.monthPhotos(year: month.year, month: month.month, all: all) })
        case .set(let set):
            let ids = await Task.detached { Self.members(of: set).ids }.value
            // After the decisions still being saved.
            let found = assets(saving.sync { library.photosOf(ids: ids, all: all) })
            return set == .shuffle ? found.shuffled() : found
        }
    }

    /// How far a deck's review is when it opens.
    func progress(of source: DeckSource) -> (decided: Int, total: Int) {
        switch source {
        case .month(let month):
            let now = months.first { $0.id == month.id } ?? month
            return (Int(now.decided), Int(now.total))
        case .set(let set):
            guard let p = collections[set]?.progress else { return (0, 0) }
            return (Int(p.decided), Int(p.total))
        }
    }

    /// What the user decided about each photo, after what is being saved.
    func choices(_ assets: [PHAsset]) -> [String: Choice] {
        let ids = assets.map(\.localIdentifier)
        let found = saving.sync { library.choices(ids: ids) }
        return Dictionary(zip(ids, found), uniquingKeysWith: { a, _ in a })
    }

    /// Remembers the month as the one to continue.
    func opened(_ month: Month) {
        guard prefs.lastYear != month.year || prefs.lastMonth != month.month else { return }
        setPrefs {
            $0.lastYear = month.year
            $0.lastMonth = month.month
        }
    }

    /// Starts a month's, collection's or album's review again: the kept
    /// photos are to review once more; the marked ones stay marked.
    @MainActor
    func reset(_ source: DeckSource) async {
        switch source {
        case .month(let month):
            saving.sync { run { _ = try $0.resetMonth(year: month.year, month: month.month) } }
        case .set(let set):
            let ids = await Task.detached { Self.members(of: set).ids }.value
            saving.sync { run { _ = try $0.reset(ids: ids) } }
        }
        collectionsStale = true
        refresh()
    }

    /// The same for the whole gallery.
    func resetAll() {
        saving.sync { run { _ = try $0.resetAll() } }
        collectionsStale = true
        refresh()
    }

    /// The photo a month shows in the list.
    func cover(_ month: Month) -> PHAsset? {
        assets([month.cover]).first
    }

    private func assets(_ positions: [UInt32]) -> [PHAsset] {
        guard let fetched else { return [] }
        return positions.lazy.map(Int.init).filter { $0 < fetched.count }.map { fetched.object(at: $0) }
    }

    // MARK: Collections

    /// Reads how far each collection and album is, off the main thread:
    /// after a reload, and when decisions were made. One read at a time.
    func readCollections(force: Bool = false) {
        guard canRead, force || collectionsStale else { return }
        guard !readingCollections else {
            collectionsAgain = true
            return
        }
        readingCollections = true
        collectionsStale = false
        let library = library
        // After the decisions still being saved.
        saving.async {
            DispatchQueue.global(qos: .utility).async {
                let albums = Self.userAlbums()
                var titles: [PhotoSet: String] = [:]
                var found: [PhotoSet: CollectionInfo] = [:]
                for album in albums {
                    titles[.album(album.localIdentifier)] = album.localizedTitle ?? ""
                }
                // The similar ones, slow the first time, come after the rest.
                let searched = Similar.shared.ready
                let types = PhotoSet.types.filter { $0 != .similar || searched }
                let all = PhotoSet.recents + types + [PhotoSet.notInAlbum] + albums.map { PhotoSet.album($0.localIdentifier) }
                for collection in all {
                    let members = Self.members(of: collection, albums: albums)
                    let progress = library.progress(ids: members.ids)
                    found[collection] = CollectionInfo(
                        progress: progress,
                        cover: progress.cover.map { members.asset(Int($0)) },
                        title: titles[collection])
                }
                let list = albums.map { PhotoSet.album($0.localIdentifier) }
                DispatchQueue.main.async {
                    withAnimation(.snappy) {
                        self.collections = found
                        self.albumList = list
                    }
                    self.readingCollections = false
                    if self.collectionsAgain {
                        self.collectionsAgain = false
                        self.readCollections(force: true)
                    } else if !searched {
                        DispatchQueue.global(qos: .utility).async {
                            _ = Similar.shared.members()
                            DispatchQueue.main.async { self.readCollections(force: true) }
                        }
                    }
                }
            }
        }
    }

    /// The user's own albums, as Photos orders them.
    private static func userAlbums() -> [PHAssetCollection] {
        let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var list: [PHAssetCollection] = []
        found.enumerateObjects { album, _, _ in list.append(album) }
        return list
    }

    /// A collection's photos: their identifiers, newest first, and each
    /// photo by its place in that list.
    struct Members {
        let ids: [String]
        let asset: (Int) -> PHAsset
    }

    static func members(of collection: PhotoSet, albums: [PHAssetCollection]? = nil) -> Members {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func since(_ start: Date, before end: Date? = nil) -> PHFetchResult<PHAsset> {
            if let end {
                options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)
            } else {
                options.predicate = NSPredicate(format: "creationDate >= %@", start as NSDate)
            }
            return PHAsset.fetchAssets(with: options)
        }
        func smart(_ subtype: PHAssetCollectionSubtype) -> PHFetchResult<PHAsset>? {
            PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
                .firstObject.map { PHAsset.fetchAssets(in: $0, options: options) }
        }
        let fetched: PHFetchResult<PHAsset>?
        switch collection {
        case .today: fetched = since(today)
        case .yesterday: fetched = since(calendar.date(byAdding: .day, value: -1, to: today) ?? today, before: today)
        case .week: fetched = since(calendar.date(byAdding: .day, value: -6, to: today) ?? today)
        case .shuffle: fetched = PHAsset.fetchAssets(with: options)
        case .similar:
            let similar = Similar.shared.members()
            return Members(ids: similar.ids) { similar.assets[$0] }
        case .longVideos:
            // The longest first: they take the most space.
            options.predicate = NSPredicate(format: "mediaType == %d AND duration >= %f", PHAssetMediaType.video.rawValue, 60.0)
            var videos: [PHAsset] = []
            PHAsset.fetchAssets(with: options).enumerateObjects { video, _, _ in videos.append(video) }
            videos.sort { $0.duration > $1.duration }
            return Members(ids: videos.map(\.localIdentifier)) { videos[$0] }
        case .photos: fetched = PHAsset.fetchAssets(with: .image, options: options)
        case .favorites: fetched = smart(.smartAlbumFavorites)
        case .screenshots: fetched = smart(.smartAlbumScreenshots)
        case .videos: fetched = smart(.smartAlbumVideos)
        case .recordings: fetched = smart(.smartAlbumScreenRecordings)
        case .live: fetched = smart(.smartAlbumLivePhotos)
        case .portraits: fetched = smart(.smartAlbumDepthEffect)
        case .animated: fetched = smart(.smartAlbumAnimated)
        case .album(let id):
            fetched = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
                .firstObject.map { PHAsset.fetchAssets(in: $0, options: options) }
        case .notInAlbum:
            // The whole gallery, but the photos of the user's albums.
            var inAlbums = Set<String>()
            for album in albums ?? userAlbums() {
                PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in
                    inAlbums.insert(asset.localIdentifier)
                }
            }
            let everything = PHAsset.fetchAssets(with: options)
            var ids: [String] = []
            var places: [Int] = []
            everything.enumerateObjects { asset, i, _ in
                if !inAlbums.contains(asset.localIdentifier) {
                    ids.append(asset.localIdentifier)
                    places.append(i)
                }
            }
            return Members(ids: ids) { everything.object(at: places[$0]) }
        }
        guard let fetched else { return Members(ids: []) { _ in PHAsset() } }
        var ids: [String] = []
        ids.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
        return Members(ids: ids) { fetched.object(at: $0) }
    }

    // MARK: Decisions

    func decide(_ asset: PHAsset, _ choice: Choice) {
        collectionsStale = true
        let id = asset.localIdentifier
        saving.async {
            do {
                try self.library.decide(id: id, choice: choice)
                let count = Int(self.library.markedCount())
                DispatchQueue.main.async {
                    if count != self.markedCount { self.markedCount = count }
                }
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async { self.error = text }
            }
        }
    }

    /// Takes a photo out of the ones marked.
    func keep(_ asset: PHAsset) {
        decide(asset, .keep)
        refresh()
    }

    /// Deletes every photo marked. iOS asks the user first, always, and
    /// moves them to Recently Deleted.
    func deleteMarked() {
        let assets = marked
        guard !assets.isEmpty else { return }
        let ids = assets.map(\.localIdentifier)
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        } completionHandler: { done, error in
            DispatchQueue.main.async {
                if done {
                    self.run { try $0.deleted(ids: ids) }
                    self.reload()
                } else if let error, (error as? PHPhotosError)?.code != .userCancelled {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    // MARK: Albums

    /// Reads the albums again: when a deck opens, and after making one (it
    /// goes first). Not on every change: an album moving under the thumb
    /// would take the wrong photos.
    func readAlbums() {
        let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var list: [PHAssetCollection] = []
        list.reserveCapacity(found.count)
        found.enumerateObjects { album, _, _ in
            if album.canPerform(.addContent) { list.append(album) }
        }
        let ids = list.map(\.localIdentifier)
        let order = saving.sync { library.albumOrder(ids: ids) }
        albums = order.map { list[Int($0)] }
    }

    /// The albums of `albums` this photo is in (`localIdentifier`).
    func albumIDs(containing asset: PHAsset) -> Set<String> {
        let found = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var ids = Set<String>()
        found.enumerateObjects { album, _, _ in
            if album.assetCollectionSubtype == .albumRegular { ids.insert(album.localIdentifier) }
        }
        return ids
    }

    /// Makes a photo a favorite, or not. It changes the photo, so iOS may
    /// ask first.
    func setFavorite(_ asset: PHAsset, _ on: Bool) {
        change {
            PHAssetChangeRequest(for: asset).isFavorite = on
        }
    }

    /// The photo an album shows in the lists.
    @ObservationIgnored private var albumCovers: [String: PHAsset] = [:]

    func cover(of album: PHAssetCollection) -> PHAsset? {
        if let cached = albumCovers[album.localIdentifier] { return cached }
        let cover = PHAsset.fetchKeyAssets(in: album, options: nil)?.firstObject
        albumCovers[album.localIdentifier] = cover
        return cover
    }

    /// Puts a photo in an album. iOS does not ask: the photo is not changed.
    func add(_ asset: PHAsset, to album: PHAssetCollection) {
        used(album.localIdentifier)
        change {
            PHAssetCollectionChangeRequest(for: album)?.addAssets([asset] as NSArray)
        }
    }

    /// Takes a photo out of an album: the photo stays in the library.
    func remove(_ asset: PHAsset, fromAlbum id: String) {
        guard let album = album(id) else { return }
        change {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets([asset] as NSArray)
        }
    }

    /// Puts a photo back in an album it was taken out of (undo); it does not
    /// count as a use.
    func putBack(_ asset: PHAsset, inAlbum id: String) {
        guard let album = album(id) else { return }
        change {
            PHAssetCollectionChangeRequest(for: album)?.addAssets([asset] as NSArray)
        }
    }

    private func album(_ id: String) -> PHAssetCollection? {
        albums.first { $0.localIdentifier == id }
            ?? PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Makes an album, with a photo in it or empty, and answers with the
    /// album's identifier, for undo.
    func createAlbum(_ name: String, with asset: PHAsset? = nil, done: @escaping (String) -> Void = { _ in }) {
        // Filled in by the change, read when it is done.
        final class Made { var id: String? }
        let made = Made()
        PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            if let asset { request.addAssets([asset] as NSArray) }
            made.id = request.placeholderForCreatedAssetCollection.localIdentifier
        } completionHandler: { ok, error in
            DispatchQueue.main.async {
                if ok, let id = made.id {
                    self.used(id)
                    done(id)
                    self.readCollections(force: true)
                } else if let error {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    /// Counts the use, to order the albums next time.
    private func used(_ id: String) {
        saving.async {
            do {
                try self.library.albumUsed(id: id)
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async { self.error = text }
            }
        }
    }

    private func change(_ request: @escaping @Sendable () -> Void) {
        PHPhotoLibrary.shared().performChanges(request) { ok, error in
            DispatchQueue.main.async {
                // Albums and favorites count again, once changed.
                self.collectionsStale = true
                if !ok, let error { self.error = error.localizedDescription }
            }
        }
    }

    private func run(_ change: (Library) throws -> Void) {
        do {
            try change(library)
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Preferences

    var accent: Color {
        switch accentIndex {
        case Self.ownAccent where accentRGB.count == 3:
            Color(red: Double(accentRGB[0]) / 255, green: Double(accentRGB[1]) / 255, blue: Double(accentRGB[2]) / 255)
        case let n where n > 0 && Int(n) <= Look.colors.count:
            Color(hex: Look.colors[Int(n) - 1])
        // The system's blue itself: `.accentColor` follows the tint, which
        // is this very color.
        default: Color(uiColor: .systemBlue)
        }
    }
    static let ownAccent: UInt8 = 255

    private func readPreferences() {
        accentIndex = library.accent()
        accentRGB = library.accentRgb()
        locked = library.locked()
    }

    func setAccent(_ index: UInt8) {
        run { try $0.setAccent(accent: index) }
        readPreferences()
    }

    /// Makes `color` the app's own accent.
    func setAccent(_ color: Color) {
        var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: nil) else { return }
        // The picker's colors can be outside sRGB.
        func byte(_ x: CGFloat) -> UInt8 { UInt8((min(max(x, 0), 1) * 255).rounded()) }
        run { try $0.setAccentRgb(red: byte(r), green: byte(g), blue: byte(b)) }
        readPreferences()
    }

    func setPrefs(_ change: (inout Prefs) -> Void) {
        var new = prefs
        change(&new)
        run { try $0.setPrefs(prefs: new) }
        // What the order and filters show moves into place.
        let saved = library.prefs()
        withAnimation(.snappy) { prefs = saved }
    }

    func setLocked(_ on: Bool) {
        run { try $0.setLocked(locked: on) }
        readPreferences()
    }
}

/// Tells when photos are added, edited or deleted, here or anywhere else.
final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let changed: (PHChange) -> Void

    init(changed: @escaping (PHChange) -> Void) {
        self.changed = changed
        super.init()
    }

    func photoLibraryDidChange(_ change: PHChange) { changed(change) }
}
