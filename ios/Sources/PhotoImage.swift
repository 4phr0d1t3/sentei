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
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    /// Only the blurred one so far: the good one is still coming, maybe
    /// from iCloud.
    @State private var blurred = false
    /// Still blurred after a moment: worth saying it is on its way.
    @State private var slow = false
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
        .overlay(alignment: .topLeading) {
            // Only on big ones: decide on the photo, not on its blur.
            if !fill && (slow || failed) {
                Group {
                    if failed {
                        Image(systemName: "exclamationmark.icloud")
                            .foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: 32, height: 32)
                .background(.black.opacity(0.55), in: Circle())
                .padding(8)
                .accessibilityHidden(true)
            }
        }
        .task(id: blurred) {
            slow = false
            guard blurred else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { slow = blurred }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isImage)
        .onAppear(perform: load)
        .onChange(of: target ?? size) { _, _ in load() }
        .onDisappear {
            cancel()
            image = nil
            blurred = false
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
        let wanted = target ?? size
        guard wanted.width > 0, wanted.height > 0 else { return }
        request = store.images.requestImage(
            for: asset,
            targetSize: Self.pixels(wanted, scale: scale),
            contentMode: fill ? .aspectFill : .aspectFit,
            options: Self.options()
        ) { loaded, info in
            // On the main thread: the request is not synchronous.
            if let loaded { image = loaded }
            let cancelled = info?[PHImageCancelledKey] as? Bool ?? false
            guard !cancelled else { return }
            blurred = loaded != nil && (info?[PHImageResultIsDegradedKey] as? Bool ?? false)
            failed = info?[PHImageErrorKey] != nil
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
        if asset.mediaType == .video {
            Label {
                Text(Duration.seconds(asset.duration.rounded()).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
            } icon: {
                Image(systemName: "play.fill")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(6)
        }
    }
}

extension PHAsset {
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
