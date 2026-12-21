import ImageIO
import Photos
import SwiftUI
import UIKit

/// A photo, or a video's first frame, at the size it is shown: never the
/// whole file. A blurred one comes first while the good one loads, from
/// iCloud if it is not on the iPhone.
struct PhotoImage: View {
    @Environment(Store.self) private var store
    @Environment(\.displayScale) private var scale
    let asset: PHAsset
    /// In points.
    let size: CGSize
    /// Covers its place (thumbnails), or shows whole inside it.
    var fill = true
    /// The size to ask for when it is not `size`: the one loaded ahead.
    var target: CGSize?
    /// Says when it comes from iCloud (big ones): not under a video that
    /// says it for itself.
    var cloud = true
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    /// Coming from iCloud: how much has arrived, 0 to 1.
    @State private var download: Double?
    /// iCloud could not send it.
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Color(uiColor: .secondarySystemFill)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay(alignment: .bottom) {
            // Only on big ones: decide on the photo, not on its blur.
            if !fill && cloud { CloudStatus(download: download, failed: failed) }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isImage)
        .onAppear(perform: load)
        .onChange(of: target ?? size) { _, _ in load() }
        .onDisappear {
            cancel()
            image = nil
            download = nil
        }
    }

    /// The same for loading ahead: the system only reuses what it loaded
    /// with equal options.
    static func options() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return options
    }

    static func pixels(_ size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func load() {
        cancel()
        failed = false
        download = nil
        let wanted = target ?? size
        guard wanted.width > 0, wanted.height > 0 else { return }
        let options = Self.options()
        if !fill {
            // Only while it comes from iCloud; off the main thread.
            options.progressHandler = { part, _, _, _ in
                // The last one may come after the photo: not shown.
                guard part < 1 else { return }
                DispatchQueue.main.async { if !failed { download = part } }
            }
        }
        request = store.images.requestImage(
            for: asset,
            targetSize: Self.pixels(wanted, scale: scale),
            contentMode: fill ? .aspectFill : .aspectFit,
            options: options
        ) { loaded, info in
            // On the main thread: the request is not synchronous.
            if let loaded { image = loaded }
            let cancelled = info?[PHImageCancelledKey] as? Bool ?? false
            guard !cancelled else { return }
            failed = info?[PHImageErrorKey] != nil
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
            if failed || (loaded != nil && !degraded) { download = nil }
        }
    }

    private func cancel() {
        if let request { store.images.cancelImageRequest(request) }
        request = nil
    }

    private var label: String {
        asset.creationDate?.formatted(date: .long, time: .shortened) ?? String(localized: "No date")
    }
}

/// A big photo or video on its way from iCloud, and how much has arrived;
/// or that it could not come.
struct CloudStatus: View {
    let download: Double?
    let failed: Bool

    var body: some View {
        if failed || download != nil {
            HStack(spacing: 6) {
                if failed {
                    Image(systemName: "exclamationmark.icloud")
                    Text("Couldn't download from iCloud")
                } else {
                    Image(systemName: "icloud.and.arrow.down")
                    Text("Downloading from iCloud")
                    Text(download ?? 0, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(10)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// A heart over the corner of a favorite, as in Photos.
struct FavoriteBadge: View {
    let on: Bool

    init(asset: PHAsset) { on = asset.isFavorite }
    init(on: Bool) { self.on = on }

    var body: some View {
        if on {
            Image(systemName: "heart.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(.black.opacity(0.55), in: Circle())
                .padding(6)
                .accessibilityLabel(Text("Favorite"))
        }
    }
}

/// A video's length, over its corner.
struct VideoBadge: View {
    let asset: PHAsset

    var body: some View {
        // Only for these: on a Group, the capsule would show empty on photos.
        if asset.mediaType == .video {
            capsule {
                Label {
                    Text(Duration.seconds(asset.duration.rounded()).formatted(.time(pattern: .minuteSecond)))
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "play.fill")
                }
            }
        } else if asset.isAnimated {
            capsule { Text(verbatim: "GIF") }
        }
    }

    private func capsule(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(6)
    }
}

/// A GIF, moving over and over, as in Photos. Its still first frame shows
/// while the file loads; the frames are made at the size shown, not the
/// file's.
struct AnimatedImage: View {
    @Environment(\.displayScale) private var scale
    let asset: PHAsset
    let size: CGSize
    let target: CGSize
    @State private var animated: UIImage?

    var body: some View {
        PhotoImage(asset: asset, size: size, fill: false, target: target)
            .overlay {
                if let animated {
                    MovingImage(image: animated)
                        .frame(width: size.width, height: size.height)
                        .accessibilityHidden(true)
                }
            }
            .task(id: asset.localIdentifier) {
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                let data: Data? = await withCheckedContinuation { done in
                    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                        done.resume(returning: data)
                    }
                }
                guard let data, !Task.isCancelled else { return }
                let side = max(target.width, target.height) * scale
                let image = await Task.detached(priority: .userInitiated) { Self.frames(of: data, side: side) }.value
                if !Task.isCancelled { animated = image }
            }
            .onDisappear { animated = nil }
    }

    /// At most this much memory for one GIF's frames: the pages of the
    /// marked ones keep a few at once.
    nonisolated private static let budget: CGFloat = 32 * 1024 * 1024

    /// Every frame, no bigger than `side` (smaller if there are many), and
    /// how long the whole takes.
    nonisolated private static func frames(of data: Data, side: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        let fits = (budget / (4 * CGFloat(count))).squareRoot()
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(min(side, fits), 64),
        ] as CFDictionary
        var images: [UIImage] = []
        var duration: TimeInterval = 0
        for i in 0..<count {
            guard let frame = CGImageSourceCreateThumbnailAtIndex(source, i, options) else { continue }
            images.append(UIImage(cgImage: frame))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            // As browsers do: almost no delay means the usual one.
            duration += delay < 0.02 ? 0.1 : delay
        }
        return images.isEmpty ? nil : UIImage.animatedImage(with: images, duration: duration)
    }
}

/// The system's image view, which plays an animated image by itself.
private struct MovingImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        // The size SwiftUI gives it, not the image's.
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}

extension PHAsset {
    /// A GIF or another moving image.
    var isAnimated: Bool { mediaType == .image && playbackStyle == .imageAnimated }

    /// Its own shape, as big as it fits in `box`.
    func fitted(in box: CGSize) -> CGSize {
        let (w, h) = (CGFloat(max(pixelWidth, 1)), CGFloat(max(pixelHeight, 1)))
        let ratio = min(box.width / w, box.height / h)
        return CGSize(width: w * ratio, height: h * ratio)
    }
}

/// When a photo was taken, as the bar's title, as in Photos: the day, and
/// the time under it; on one line where the bar is short (landscape).
struct TakenTitle: View {
    @Environment(\.verticalSizeClass) private var vertical
    let date: Date?

    var body: some View {
        Group {
            if let date {
                if vertical == .compact {
                    Text(date, format: .dateTime.day().month(.wide).year().hour().minute())
                        .font(.headline)
                } else {
                    VStack(spacing: 0) {
                        Text(date, format: .dateTime.day().month(.wide).year())
                            .font(.headline)
                        Text(date, format: .dateTime.hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("No date").font(.headline)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
