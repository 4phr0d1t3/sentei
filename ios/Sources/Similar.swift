import Photos
import UIKit
import Vision

/// Photos taken one after another that look almost the same: bursts,
/// retakes. Vision compares each photo with the one taken just before it,
/// on the iPhone, and only when they are close in time. What it found is
/// remembered while the app runs, so after the first time only new pairs
/// are compared.
final class Similar {
    static let shared = Similar()

    /// Taken at most this far apart, to be compared at all.
    private static let gap: TimeInterval = 60
    /// Vision's distance between two photos below which they are alike.
    private static let alike: Float = 0.5

    /// One search at a time.
    private let lock = NSLock()
    /// Pairs compared ("earlier\nlater"): alike or not.
    private var pairs: [String: Bool] = [:]
    private let readyLock = NSLock()
    private var searched = false

    /// Searched once: from now on a search only compares new pairs, so it
    /// is quick.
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
        var assets: [PHAsset] = []
        var previous: (asset: PHAsset, seen: VNFeaturePrintObservation?)?
        var inGroup = false
        found.enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot), let date = asset.creationDate else {
                previous = nil
                inGroup = false
                return
            }
            var seen: VNFeaturePrintObservation?
            var same = false
            if let before = previous, let then = before.asset.creationDate, date.timeIntervalSince(then) <= Self.gap {
                let key = before.asset.localIdentifier + "\n" + asset.localIdentifier
                if let known = self.pairs[key] {
                    same = known
                } else {
                    let a = before.seen ?? Self.features(of: before.asset)
                    seen = Self.features(of: asset)
                    var distance: Float = .infinity
                    if let a, let b = seen { try? a.computeDistance(&distance, to: b) }
                    same = distance < Self.alike
                    self.pairs[key] = same
                }
            } else {
                inGroup = false
            }
            if same {
                if !inGroup, let before = previous { assets.append(before.asset) }
                assets.append(asset)
            }
            inGroup = same
            previous = (asset, seen)
        }
        readyLock.lock()
        searched = true
        readyLock.unlock()
        assets.reverse()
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
