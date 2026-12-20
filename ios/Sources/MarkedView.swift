import Photos
import SwiftUI

/// The photos waiting to be deleted. A tap keeps one after all; the red
/// button deletes the rest, and iOS asks before it does.
struct MarkedView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 3)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if !store.marked.isEmpty {
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(store.marked, id: \.localIdentifier) { asset in
                            Button {
                                withAnimation { store.keep(asset) }
                            } label: {
                                Thumbnail(asset: asset)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(Text("Keep"))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Tap a photo to keep it. Deleted ones stay in Recently Deleted for 30 days, and use space until then.")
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
                        Button("Delete", systemImage: "trash") { store.deleteMarked() }
                            .tint(.red)
                    }
                }
            }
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
            .contentShape(Rectangle())
    }
}
