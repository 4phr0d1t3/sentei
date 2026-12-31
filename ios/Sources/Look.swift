import SwiftUI

/// How things look.
enum Look {
    /// The app's colors to choose from (0xRRGGBB), as in Tally. The settings
    /// store a position in this list: never reorder it; only append.
    static let colors: [UInt32] = [
        0x636366, 0xE05A5A, 0xF0A04B, 0xE5B93C, 0x4FC785,
        0x42BDB3, 0x5E9FF0, 0x7B7FF0, 0xA98CF0, 0xE88CC4,
        0x8E8E93, 0xAC8E68, 0x4CB8E8, 0x9CC244,
    ]

    /// The tip jar's: the system's pink reads as red, more so under glass.
    static let pink = Color(hex: 0xFF6EB4)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// An SF Symbol fitted in a square that is a fixed part of its circle, so
/// every icon looks the same size in every circle of the app (badges,
/// pickers, buttons), whatever the symbol's shape.
struct Glyph: View {
    static let ratio: CGFloat = 0.46

    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .frame(width: size * Self.ratio, height: size * Self.ratio)
    }
}
