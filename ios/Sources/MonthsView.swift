import Photos
import PhotosUI
import SwiftUI
import UIKit

/// The gallery by month, as cards by year, each with how many are left to
/// review. Tap one to review it.
struct MonthsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var resetting: Month?

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.photosPath) {
            Group {
                switch store.access {
                case .authorized, .limited: months
                case .notDetermined: welcome
                default: noAccess
                }
            }
            .navigationTitle("Photos")
            // Its own state per month: "Next month" replaces the one shown.
            .navigationDestination(for: Month.self) { DeckView(source: .month($0)).id($0.id) }
        }
    }

    private var months: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if store.loaded && store.review.total > 0 {
                    GalleryProgress(review: store.review)
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                if store.access == .limited {
                    VStack(alignment: .leading, spacing: 6) {
                        Button("Choose more photos", systemImage: "photo.badge.plus") { chooseMore() }
                        Text("Sentei only sees the photos you chose.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(years, id: \.year) { group in
                    Text(group.year > 0 ? String(group.year) : String(localized: "No date"))
                        .font(.title3.bold())
                        .padding(.top, 12)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(group.months, id: \.id) { month in
                            NavigationLink(value: month) {
                                CoverCard(
                                    cover: store.cover(month),
                                    title: month.name,
                                    left: Int(month.total) - Int(month.decided),
                                    resume: store.resumes(month))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if month.decided > 0 {
                                    Button("Reset month", systemImage: "arrow.counterclockwise", role: .destructive) {
                                        resetting = month
                                    }
                                }
                            }
                        }
                    }
                    // Room for the word over the month to continue.
                    .padding(.top, 6)
                }
                if store.prefs.pendingMonths && store.loaded && store.shownMonths.count < store.months.count {
                    HStack(spacing: 4) {
                        Text("Reviewed months are hidden.")
                        Button("Show all") { store.setPrefs { $0.pendingMonths = false } }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
            }
            .listEdges()
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbar {
            if !nav.rail {
                ToolbarItemGroup(placement: .primaryAction) { MonthsButtons() }
            }
        }
        .confirmationDialog(
            "Start the review again?",
            isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
            titleVisibility: .visible,
            presenting: resetting
        ) { month in
            Button("Reset month", role: .destructive) {
                Task { await store.reset(.month(month)) }
            }
        } message: { _ in
            Text("The photos you kept are to review again. Marked ones stay marked.")
        }
        .overlay {
            if !store.loaded {
                ProgressView()
            } else if store.months.isEmpty {
                ContentUnavailableView(
                    "No photos",
                    systemImage: "photo.on.rectangle",
                    description: Text("Photos and videos you take show up here."))
            }
        }
    }

    /// As many as fit: more unfolded and in landscape.
    private let columns = [GridItem(.adaptive(minimum: 76, maximum: 150), spacing: 10)]

    /// The months in the order chosen, each year's together.
    private var years: [Year] {
        var groups: [Year] = []
        for month in store.shownMonths {
            if groups.last?.year == month.year {
                groups[groups.count - 1].months.append(month)
            } else {
                groups.append(Year(year: month.year, months: [month]))
            }
        }
        return groups
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Clean up your photos", systemImage: "photo.stack")
        } description: {
            Text("Swipe right to keep a photo, left to mark it. Nothing is deleted until you confirm, and your photos never leave your iPhone.")
        } actions: {
            Button("Continue") { store.requestAccess() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(store.accent.ink)
                .controlSize(.large)
        }
    }

    private var noAccess: some View {
        ContentUnavailableView {
            Label("Sentei can't see your photos", systemImage: "lock")
        } description: {
            Text("Allow access to your photos in the iPhone's Settings.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(store.accent.ink)
            .controlSize(.large)
        }
    }

    /// The system's page to choose which photos the app sees.
    private func chooseMore() {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        guard let screen = scene?.windows.first?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: screen)
    }
}

/// A year's months, as a section of the list.
private struct Year {
    let year: Int32
    var months: [Month]
}

extension Month {
    /// Unlike the month itself, the same while its review goes on.
    var id: Int { Int(year) * 100 + Int(month) }

    private var date: Date? {
        month == 0 ? nil : Calendar(identifier: .gregorian).date(from: DateComponents(year: Int(year), month: Int(month)))
    }

    /// "December", under its year in the list.
    var name: String {
        guard let date else { return String(localized: "No date") }
        return date.formatted(Date.FormatStyle(capitalizationContext: .standalone).month(.wide))
    }

    /// "December 2026".
    var title: String {
        guard let date else { return String(localized: "No date") }
        return date.formatted(Date.FormatStyle(capitalizationContext: .standalone).month(.wide).year())
    }
}

/// The whole gallery's review, over the months.
private struct GalleryProgress: View {
    @Environment(Store.self) private var store
    let review: Review

    private var part: Double { Double(review.decided) / Double(max(review.total, 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(Int(review.decided)) of \(Int(review.total)) reviewed")
                Spacer(minLength: 8)
                Text(part, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .contentTransition(.numericText(value: part))
            ProgressView(value: part)
                .tint(store.accent)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The months' order and filter, as two switches in the bar: each fills
/// when on.
struct MonthsButtons: View {
    @Environment(Store.self) private var store

    var body: some View {
        let oldest = store.prefs.oldestFirst
        let pending = store.prefs.pendingMonths
        Button {
            store.setPrefs { $0.oldestFirst.toggle() }
        } label: {
            Label(oldest ? "Oldest first" : "Newest first", systemImage: oldest ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down")
        }
        .sensoryFeedback(.selection, trigger: oldest)
        Button {
            store.setPrefs { $0.pendingMonths.toggle() }
        } label: {
            Label(pending ? "Months to review" : "All months", systemImage: pending ? "eye.slash.circle.fill" : "eye")
        }
        .sensoryFeedback(.selection, trigger: pending)
    }
}
