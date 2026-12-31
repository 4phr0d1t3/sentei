import Photos
import SwiftUI

/// The photos waiting to be deleted. A tap opens one big; touching and
/// holding keeps it after all. The red button deletes the rest, and iOS
/// asks before it does.
struct MarkedView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 3)]

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.markedPath) {
            ScrollView {
                if !store.marked.isEmpty {
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(store.marked, id: \.localIdentifier) { asset in
                            Button {
                                nav.markedPath.append(asset.localIdentifier)
                            } label: {
                                Thumbnail(asset: asset)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Keep", systemImage: "checkmark") {
                                    withAnimation { store.keep(asset) }
                                }
                            } preview: {
                                // Passed on: the preview is shown outside
                                // this screen.
                                PhotoImage(asset: asset, size: asset.fitted(in: CGSize(width: 340, height: 440)), fill: false)
                                    .environment(store)
                            }
                            .accessibilityAction(named: Text("Keep")) { store.keep(asset) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Tap a photo to see it, or touch and hold to keep it. Deleted ones stay in Recently Deleted for 30 days, and use space until then.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                }
            }
            .listEdges()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .overlay {
                if store.marked.isEmpty {
                    ContentUnavailableView(
                        "Nothing marked",
                        systemImage: "trash",
                        description: Text("Photos you swipe left wait here until you delete them."))
                }
            }
            .navigationTitle("Marked")
            .toolbar {
                if !nav.rail && !store.marked.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Delete \(store.marked.count)") { store.deleteMarked() }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                    }
                }
            }
            .navigationDestination(for: String.self) { MarkedPhotoView(start: $0) }
        }
    }
}

/// A square of the grid.
private struct Thumbnail: View {
    let asset: PHAsset

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { g in PhotoImage(asset: asset, size: g.size) }
            }
            .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            .overlay(alignment: .bottomLeading) { FavoriteBadge(asset: asset) }
            .contentShape(Rectangle())
    }
}

/// The marked photos one at a time, big, from the one tapped: swipe to the
/// next, and keep the ones that should stay.
struct MarkedPhotoView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let start: String
    /// The photo shown (its `localIdentifier`), as the pages scroll.
    @State private var shown: String?

    private var current: PHAsset? {
        store.marked.first { $0.localIdentifier == shown }
    }

    var body: some View {
        VStack(spacing: 16) {
            // Pages in a lazy stack: only the ones near the screen are
            // built, however many are marked.
            GeometryReader { g in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(store.marked, id: \.localIdentifier) { asset in
                                page(asset).frame(width: g.size.width, height: g.size.height)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: $shown)
                    .onAppear {
                        shown = start
                        proxy.scrollTo(start)
                    }
                }
            }
            .padding(.top, 8)
            RoundButton(systemImage: "checkmark", label: "Keep", tint: .green) { keep() }
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Marked")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar {
            ToolbarItem(placement: .principal) {
                TakenTitle(date: current?.creationDate)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: store.marked.count)
        .onChange(of: store.marked.count) { _, _ in
            // Deleted or kept somewhere else.
            if store.marked.isEmpty {
                nav.back()
            } else if current == nil {
                shown = store.marked.first?.localIdentifier
            }
        }
    }

    /// One photo, whole, inside the same margins as the grid.
    private func page(_ asset: PHAsset) -> some View {
        GeometryReader { g in
            Group {
                if asset.isAnimated {
                    AnimatedImage(asset: asset, size: asset.fitted(in: g.size), target: g.size)
                } else {
                    PhotoImage(asset: asset, size: asset.fitted(in: g.size), fill: false, target: g.size)
                }
            }
            .overlay(alignment: .bottomTrailing) { VideoBadge(asset: asset) }
            .overlay(alignment: .bottomLeading) { FavoriteBadge(asset: asset) }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .frame(width: g.size.width, height: g.size.height)
        }
        .listEdges()
    }

    /// Keeps the one shown and moves to the next, or back to the grid after
    /// the last.
    private func keep() {
        let marked = store.marked
        guard let i = marked.firstIndex(where: { $0.localIdentifier == shown }) else { return }
        let next = i + 1 < marked.count ? marked[i + 1] : i > 0 ? marked[i - 1] : nil
        if let next {
            withAnimation { shown = next.localIdentifier }
        } else {
            nav.back()
        }
        store.keep(marked[i])
    }
}
