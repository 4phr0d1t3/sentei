import Photos
import UIKit
import Vision

/// Photos taken one after another that look almost the same: bursts,
/// retakes. Vision compares each photo with the one taken just before it,
/// on the iPhone, and only when they are close in time. Each pair compared
/// is saved (`pairs.sti`), so only new photos are compared again.
final class Similar {
    static let shared = Similar()

    /// Taken at most this far apart, to be compared at all.
    private static let gap: TimeInterval = 60
    /// Vision's distance between two photos below which they are alike.
    private static let alike: Float = 0.5

    /// Where the pairs are saved: set when the app opens.
    var library: Library?
    /// One search at a time.
    private let lock = NSLock()
    private let readyLock = NSLock()
    private var searched = false

    /// Searched once since the app opened: from now on a search only
    /// compares new pairs, so it is quick.
    var ready: Bool {
        readyLock.lock()
        defer { readyLock.unlock() }
        return searched
    }

    /// The photos with at least one alike next to them, newest first: each
    /// group together, as it was taken.
    func members() -> (ids: [String], assets: [PHAsset]) {
        lock.lock()
        defer { lock.unlock() }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let found = PHAsset.fetchAssets(with: .image, options: options)
        // The photos, oldest first, and the pairs close in time: each one
        // with the photo before it.
        var photos: [PHAsset] = []
        var pairs: [Int] = []
        var previous: Date?
        found.enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot), let date = asset.creationDate else {
                previous = nil
                return
            }
            if let previous, date.timeIntervalSince(previous) <= Self.gap { pairs.append(photos.count) }
            photos.append(asset)
            previous = date
        }
        let keys = pairs.map { photos[$0 - 1].localIdentifier + "\n" + photos[$0].localIdentifier }
        // nil: never compared.
        let saved = library?.pairs(pairs: keys) ?? Data(count: keys.count)
        var known: [Bool?] = saved.map { $0 == 0 ? nil : $0 == 1 }

        // Only the new ones go through Vision; a photo's features serve its
        // pair with the next one too.
        var seen: (at: Int, features: VNFeaturePrintObservation?)?
        func features(_ i: Int) -> VNFeaturePrintObservation? {
            if let seen, seen.at == i { return seen.features }
            let found = Self.features(of: photos[i])
            seen = (i, found)
            return found
        }
        var newKeys: [String] = []
        var newAlike: [Bool] = []
        for (n, i) in pairs.enumerated() where known[n] == nil {
            let a = features(i - 1)
            let b = features(i)
            var distance: Float = .infinity
            if let a, let b { try? a.computeDistance(&distance, to: b) }
            let same = distance < Self.alike
            known[n] = same
            // Not saved when a photo had no copy on the iPhone: maybe later.
            if a != nil && b != nil {
                newKeys.append(keys[n])
                newAlike.append(same)
            }
        }
        if !newKeys.isEmpty { try? library?.setPairs(pairs: newKeys, alike: newAlike) }

        // Groups: runs of photos joined by alike pairs.
        var inGroup = Set<Int>()
        for (n, i) in pairs.enumerated() where known[n] == true {
            inGroup.insert(i - 1)
            inGroup.insert(i)
        }
        let assets = inGroup.sorted(by: >).map { photos[$0] }
        readyLock.lock()
        searched = true
        readyLock.unlock()
        return (assets.map(\.localIdentifier), assets)
    }

    /// What Vision sees in a photo, from a small copy already on the iPhone
    /// (nothing is downloaded for this).
    private static func features(of asset: PHAsset) -> VNFeaturePrintObservation? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var image: CGImage?
        PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: 256, height: 256), contentMode: .aspectFit, options: options
        ) { found, _ in image = found?.cgImage }
        guard let image else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.first
    }
}
