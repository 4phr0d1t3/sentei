import StoreKit
import SwiftUI

/// A tip for Sentei, with in-app purchases: it unlocks nothing. The tips are
/// a two-by-two grid, so the whole page fits on the Duo without scrolling.
struct TipsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @State private var products: [Product] = []
    @State private var loading = true
    /// The tip being bought, while the system's sheet is up.
    @State private var buying: String?
    @State private var thanked = false

    /// Consumables in App Store Connect, smallest first, with their icons.
    static let tips: [(id: String, icon: String)] = [
        ("io.github.4phr0d1t3.sentei.tip.small", "cup.and.saucer.fill"),
        ("io.github.4phr0d1t3.sentei.tip.medium", "takeoutbag.and.cup.and.straw.fill"),
        ("io.github.4phr0d1t3.sentei.tip.large", "fork.knife"),
        ("io.github.4phr0d1t3.sentei.tip.huge", "gift.fill"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Look.pink.ink)
                        .frame(width: 68, height: 68)
                        .background(Look.pink, in: Circle())
                    Text("Support Sentei")
                        .font(.title2.bold())
                    Text("Sentei is made by one person, with care. No ads, no accounts, and your photos never leave your iPhone. If it helps you, a tip keeps it growing.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                if loading {
                    ProgressView().frame(height: 160)
                } else if products.isEmpty {
                    ContentUnavailableView(
                        "Tips aren't available right now",
                        systemImage: "heart.slash",
                        description: Text("Try again later."))
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(products) { tile($0) }
                    }
                }
                Text("A one-time tip. It unlocks nothing: all of Sentei is free for everyone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .task { await load() }
        .sensoryFeedback(.success, trigger: thanked) { _, new in new }
        .alert("Thank you!", isPresented: $thanked) {
            Button("OK") { dismiss() }
        } message: {
            Text("Your support means a lot. ❤️")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
    }

    private func tile(_ product: Product) -> some View {
        Button {
            Task { await buy(product) }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: Self.tips.first { $0.id == product.id }?.icon ?? "heart.fill")
                    .font(.title)
                    .foregroundStyle(Look.pink)
                    .frame(height: 34)
                Text(product.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Group {
                    if buying == product.id {
                        ProgressView().tint(Look.pink.ink)
                    } else {
                        Text(product.displayPrice).monospacedDigit()
                    }
                }
                .font(.headline)
                .foregroundStyle(Look.pink.ink)
                .frame(minWidth: 72, minHeight: 22)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Look.pink, in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(buying != nil)
    }

    /// The tips, in our order: StoreKit returns them in any.
    private func load() async {
        let found = (try? await Product.products(for: Self.tips.map(\.id))) ?? []
        products = Self.tips.compactMap { tip in found.first { $0.id == tip.id } }
        loading = false
    }

    private func buy(_ product: Product) async {
        buying = product.id
        defer { buying = nil }
        if case .success(.verified(let transaction)) = try? await purchase(product) {
            await transaction.finish()
            thanked = true
        }
    }
}

/// Finishes the tips StoreKit hands over later (an Ask to Buy approved, a
/// purchase interrupted), so they are not offered again on every launch.
func finishPendingTips() async {
    for await update in Transaction.updates {
        if case .verified(let transaction) = update {
            await transaction.finish()
        }
    }
}
