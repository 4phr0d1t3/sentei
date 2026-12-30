import SwiftUI
import UIKit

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

    /// Green and red to write with and to fill buttons: darker in light
    /// mode, where the system's are too pale to read on white (2.2 and 3.6
    /// to 1; the least is 4.5). In dark mode, the system's.
    static let green = Color(light: 0x1E7B34, dark: .systemGreen)
    static let red = Color(light: 0xD70015, dark: .systemRed)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// One color for light mode and another for dark mode.
    init(light: UInt32, dark: UIColor) {
        let pale = UIColor(Color(hex: light))
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark.resolvedColor(with: $0) : pale })
    }

    /// What reads over this color: white, or black where white would not
    /// reach 4.5 to 1. The system's blue keeps white, as in Apple's buttons.
    var ink: Color {
        let back = UIColor(self)
        return Color(uiColor: UIColor { traits in
            let shown = back.resolvedColor(with: traits)
            let blue = UIColor.systemBlue.resolvedColor(with: traits)
            return shown == blue || 1.05 / (shown.luminance + 0.05) >= 4.5 ? .white : .black
        })
    }

    /// Its name for VoiceOver, in the iPhone's language.
    var spoken: String { UIColor(self).accessibilityName }
}

extension UIColor {
    /// How bright it is, from 0 to 1, as WCAG measures contrast.
    fileprivate var luminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ v: CGFloat) -> CGFloat {
            let v = min(max(v, 0), 1)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

/// Reduce Motion, from the iPhone's settings: `RootView` keeps it up to date.
enum Motion {
    static var reduced = false

    /// None with Reduce Motion: things change place at once.
    static func calm(_ animation: Animation?) -> Animation? { reduced ? nil : animation }

    /// A short fade with Reduce Motion, for the photos of the deck: they
    /// fade where they are instead of flying off.
    static func fade(_ animation: Animation) -> Animation { reduced ? .easeInOut(duration: 0.2) : animation }
}

/// `withAnimation`, unless Reduce Motion is on.
func animate<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.calm(animation), body)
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
