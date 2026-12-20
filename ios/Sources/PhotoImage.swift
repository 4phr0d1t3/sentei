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
        .accessibilityElement()
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isImage)
        .onAppear(perform: load)
        .onChange(of: target ?? size) { _, _ in load() }
        .onDisappear {
            cancel()
            image = nil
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
        let wanted = target ?? size
        guard wanted.width > 0, wanted.height > 0 else { return }
        request = store.images.requestImage(
            for: asset,
            targetSize: Self.pixels(wanted, scale: scale),
            contentMode: fill ? .aspectFill : .aspectFit,
            options: Self.options()
        ) { loaded, _ in
            if let loaded { image = loaded }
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
