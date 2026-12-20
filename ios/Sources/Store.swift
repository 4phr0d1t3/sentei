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
    private(set) var review: Review
    /// The user's own albums that take photos, as Photos orders them, the
    /// ones used here first.
    private(set) var albums: [PHAssetCollection] = []
    /// Albums used here, last used first (`localIdentifier`); only while
    /// the app runs.
    @ObservationIgnored private var usedAlbums: [String] = []
    /// What could not be saved or deleted, for the alert.
    var error: String?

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
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        review = library.review()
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
                if self.readAgain {
                    self.readAgain = false
                    self.reload()
                }
            }
        }
    }

    /// Shows the decisions saved so far, once they all are.
    func refresh() {
        saving.async {
            DispatchQueue.main.async { self.show() }
        }
    }

    private func show() {
        months = library.months()
        marked = assets(library.marked())
        review = library.review()
    }

    /// The photos of a month still to review.
    func pending(_ month: Month) -> [PHAsset] {
        // After the decisions still being saved.
        assets(saving.sync { library.pending(year: month.year, month: month.month) })
    }

    /// The photo a month shows in the list.
    func cover(_ month: Month) -> PHAsset? {
        assets([month.cover]).first
    }

    private func assets(_ positions: [UInt32]) -> [PHAsset] {
        guard let fetched else { return [] }
        return positions.lazy.map(Int.init).filter { $0 < fetched.count }.map { fetched.object(at: $0) }
    }

    // MARK: Decisions

    func decide(_ asset: PHAsset, _ choice: Choice) {
        let id = asset.localIdentifier
        saving.async {
            do {
                try self.library.decide(id: id, choice: choice)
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
        let used = usedAlbums
        func rank(_ a: PHAssetCollection) -> Int { used.firstIndex(of: a.localIdentifier) ?? used.count }
        // Stable: the rest keep Photos' order.
        albums = list.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Puts a photo in an album. iOS does not ask: the photo is not changed.
    func add(_ asset: PHAsset, to album: PHAssetCollection) {
        used(album.localIdentifier)
        change {
            PHAssetCollectionChangeRequest(for: album)?.addAssets([asset] as NSArray)
        }
    }

    /// Takes a photo out of an album (undo): the photo stays in the library.
    func remove(_ asset: PHAsset, fromAlbum id: String) {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        else { return }
        change {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets([asset] as NSArray)
        }
    }

    /// Makes an album with a photo in it, and answers with the album's
    /// identifier, for undo.
    func createAlbum(_ name: String, with asset: PHAsset, done: @escaping (String) -> Void) {
        // Filled in by the change, read when it is done.
        final class Made { var id: String? }
        let made = Made()
        PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            request.addAssets([asset] as NSArray)
            made.id = request.placeholderForCreatedAssetCollection.localIdentifier
        } completionHandler: { ok, error in
            DispatchQueue.main.async {
                if ok, let id = made.id {
                    self.used(id)
                    done(id)
                } else if let error {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func used(_ id: String) {
        usedAlbums.removeAll { $0 == id }
        usedAlbums.insert(id, at: 0)
    }

    private func change(_ request: @escaping @Sendable () -> Void) {
        PHPhotoLibrary.shared().performChanges(request) { ok, error in
            if !ok, let error {
                let text = error.localizedDescription
                DispatchQueue.main.async { self.error = text }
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
