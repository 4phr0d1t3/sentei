import Photos
import PhotosUI
import SwiftUI
import UIKit

/// The gallery by month, newest first, each with how far its review is. Tap
/// one to review it.
struct MonthsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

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
            .navigationDestination(for: Month.self) { DeckView(month: $0).id($0.id) }
        }
    }

    private var months: some View {
        List {
            if store.loaded && store.review.total > 0 {
                Section { GalleryProgress(review: store.review) }
            }
            if store.access == .limited {
                Section {
                    Button("Choose more photos", systemImage: "photo.badge.plus") { chooseMore() }
                } footer: {
                    Text("Sentei only sees the photos you chose.")
                }
            }
            ForEach(years, id: \.year) { group in
                Section {
                    ForEach(group.months, id: \.id) { month in
                        NavigationLink(value: month) { MonthRow(month: month) }
                    }
                } header: {
                    if group.year > 0 { Text(verbatim: String(group.year)) }
                }
            }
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

    /// The months come newest first, so each year's are together.
    private var years: [Year] {
        var groups: [Year] = []
        for month in store.months {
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

struct MonthRow: View {
    @Environment(Store.self) private var store
    let month: Month

    private var done: Bool { month.decided == month.total }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let cover = store.cover(month) {
                    PhotoImage(asset: cover, size: CGSize(width: 52, height: 52))
                        // Another photo is another request.
                        .id(cover.localIdentifier)
                        .accessibilityHidden(true)
                } else {
                    Color(uiColor: .secondarySystemFill)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(month.name)
                Text("\(Int(month.decided)) of \(Int(month.total)) reviewed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
            } else {
                Ring(part: Double(month.decided) / Double(max(month.total, 1)))
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
        }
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
            ProgressView(value: part)
                .tint(store.accent)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// How much of something is done, as a circle that closes.
struct Ring: View {
    @Environment(Store.self) private var store
    let part: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color(uiColor: .systemFill), lineWidth: 3)
            Circle()
                .trim(from: 0, to: part)
                .stroke(store.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
