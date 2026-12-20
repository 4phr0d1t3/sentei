import Photos
import SwiftUI

/// A month's photos still to review, as a deck: swipe right to keep one,
/// left to mark it to delete, or use the buttons. Each decision is saved at
/// once, so leaving halfway loses nothing.
struct DeckView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.displayScale) private var scale
    let month: Month

    @State private var photos: [PHAsset] = []
    /// What was decided here: one per photo behind the current one.
    @State private var choices: [Choice] = []
    @State private var drag: CGSize = .zero
    @State private var opened = false
    /// The photos loading ahead.
    @State private var warm: Range<Int> = 0..<0
    @State private var card: CGSize = .zero

    /// The photo on top.
    private var current: Int { choices.count }
    private var markedHere: Int { choices.lazy.filter { $0 == .delete }.count }

    /// How far a photo has to be dragged, or thrown, to decide.
    private static let far: CGFloat = 100
    /// Photos loaded ahead of the one on top.
    private static let ahead = 6

    var body: some View {
        VStack(spacing: 16) {
            if opened && current >= photos.count {
                finished
            } else {
                deck
                buttons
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
                ToolbarItem(placement: .topBarTrailing) {
                    Text(verbatim: "\(current + 1)/\(photos.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: current)
        .onAppear {
            guard !opened else { return }
            photos = store.pending(month)
            opened = true
        }
        .onChange(of: current) { _, _ in heat() }
        .onChange(of: card) { _, _ in
            // Loaded for another size (the phone turned or unfolded).
            store.images.stopCachingImagesForAllAssets()
            warm = 0..<0
            heat()
        }
        .onDisappear {
            store.images.stopCachingImagesForAllAssets()
            warm = 0..<0
            store.refresh()
        }
    }

    // MARK: The deck

    private var deck: some View {
        GeometryReader { g in
            ZStack {
                // The last one decided, off the screen, so undoing brings it
                // back from where it went; the one on top; the next two.
                ForEach(Array(max(current - 1, 0)..<min(current + 3, max(photos.count, current))), id: \.self) { i in
                    PhotoCard(asset: photos[i], size: g.size, lean: i == current ? drag.width / Self.far : 0)
                        .scaleEffect(i > current + 1 ? 0.94 : i > current ? 0.97 : 1)
                        .rotationEffect(.degrees(i == current ? Double(drag.width / 24) : 0))
                        .offset(offset(i, width: g.size.width))
                        .zIndex(Double(-i))
                        .allowsHitTesting(i == current)
                        .accessibilityHidden(i != current)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(swipe)
            .onAppear { card = g.size }
            .onChange(of: g.size) { _, new in card = new }
        }
        .listEdges()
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
                let x = end.translation.width
                let thrown = end.predictedEndTranslation.width
                // Thrown the same way it was dragged.
                if abs(x) > Self.far || (abs(thrown) > Self.far * 2.5 && x * thrown > 0) {
                    decide(x < 0 ? .delete : .keep)
                } else {
                    withAnimation(.snappy) { drag = .zero }
                }
            }
    }

    private var buttons: some View {
        HStack(spacing: 28) {
            RoundButton(systemImage: "trash", label: "Mark to delete", tint: .red) { decide(.delete) }
            RoundButton(systemImage: "arrow.uturn.backward", label: "Undo") { undo() }
                .disabled(choices.isEmpty)
                .opacity(choices.isEmpty ? 0.35 : 1)
            RoundButton(systemImage: "checkmark", label: "Keep", tint: .green) { decide(.keep) }
        }
    }

    private func decide(_ choice: Choice) {
        guard current < photos.count else { return }
        store.decide(photos[current], choice)
        withAnimation(.snappy(duration: 0.3)) {
            choices.append(choice)
            drag = .zero
        }
    }

    private func undo() {
        guard !choices.isEmpty else { return }
        store.decide(photos[current - 1], .undecided)
        withAnimation(.snappy(duration: 0.3)) { _ = choices.removeLast() }
    }

    /// Loads the next photos, and lets go of the ones left behind.
    private func heat() {
        guard card.width > 0 else { return }
        let start = min(current, photos.count)
        let new = start..<min(start + Self.ahead, photos.count)
        let size = PhotoImage.pixels(card, scale: scale)
        let gone = warm.filter { !new.contains($0) }.map { photos[$0] }
        let next = new.filter { !warm.contains($0) }.map { photos[$0] }
        store.images.stopCachingImages(for: gone, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        store.images.startCachingImages(for: next, targetSize: size, contentMode: .aspectFit, options: PhotoImage.options())
        warm = new
    }

    // MARK: The end

    private var finished: some View {
        ContentUnavailableView {
            Label("Month reviewed", systemImage: "checkmark.circle")
        } description: {
            if markedHere > 0 { Text("Marked to delete: \(markedHere)") }
        } actions: {
            if !choices.isEmpty {
                Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
            }
            if markedHere > 0 {
                Button("See the marked ones") { nav.tab = .marked }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// A photo of the deck, whole, with what letting go would do.
private struct PhotoCard: View {
    let asset: PHAsset
    let size: CGSize
    /// -1 about to be marked, 1 about to be kept.
    let lean: CGFloat

    /// The photo's own shape, as big as it fits.
    private var fitted: CGSize {
        let (w, h) = (CGFloat(max(asset.pixelWidth, 1)), CGFloat(max(asset.pixelHeight, 1)))
        let ratio = min(size.width / w, size.height / h)
        return CGSize(width: w * ratio, height: h * ratio)
    }

    var body: some View {
        PhotoImage(asset: asset, size: fitted, fill: false, target: size)
            .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            .overlay {
                (lean < 0 ? Color.red : Color.green)
                    .opacity(min(abs(lean), 1) * 0.28)
            }
            .overlay {
                Glyph(name: lean < 0 ? "trash" : "checkmark", size: 88)
                    .foregroundStyle(.white)
                    .frame(width: 88, height: 88)
                    .background(lean < 0 ? Color.red : Color.green, in: Circle())
                    .opacity(min(abs(lean), 1))
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}
