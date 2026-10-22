import SwiftUI
import UIKit

/// App color and layout tokens. Colors resolve automatically on light/dark trait changes.
///
/// Surfaces lean on the system grouped palette so the app sits naturally beside Settings,
/// Files, and Photos. The brand tint is pulled from the app icon's sky-to-navy gradient.
enum Theme {

    // MARK: - Brand

    /// Primary brand tint for controls, selection, and progress.
    static let primary = dynamic(light: 0x0E6FC7, dark: 0x2F93F0)
    /// Soft tint fill behind selected or accented content.
    static let primarySoft = dynamic(light: 0xE3F0FB, dark: 0x13314A)
    /// Foreground drawn on top of `primary` fills.
    static let onPrimary = Color.white

    /// Icon gradient stops (light sky → deep navy).
    static let brandTop = Color(UIColor.fromHex(0x7FC7F0))
    static let brandBottom = Color(UIColor.fromHex(0x0F5680))
    static var brandGradient: LinearGradient {
        LinearGradient(colors: [brandTop, brandBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Text

    static let text = Color(uiColor: .label)
    static let textMuted = Color(uiColor: .secondaryLabel)
    static let textTertiary = Color(uiColor: .tertiaryLabel)

    // MARK: - Surfaces

    /// Screen background.
    static let background = Color(uiColor: .systemGroupedBackground)
    /// Card / grouped-row surface.
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    /// Inset fill inside a card (fields, wells, nested groups).
    static let well = Color(uiColor: .quaternarySystemFill)
    /// Tinted fill used for inactive chips and icon wells.
    static let fill = Color(uiColor: .tertiarySystemFill)
    /// Hairline separators and card borders.
    static let separator = Color(uiColor: .separator)

    /// Legacy aliases kept so older call sites resolve to the new palette.
    static let secondary = primarySoft
    static let accent = separator

    // MARK: - Status

    static let success = Color(uiColor: .systemGreen)
    static let warning = Color(uiColor: .systemOrange)
    static let destructive = Color(uiColor: .systemRed)

    // MARK: - Layout

    enum Radius {
        static let card: CGFloat = 22
        static let control: CGFloat = 14
        static let small: CGFloat = 10
    }

    enum Spacing {
        static let screen: CGFloat = 20
        static let section: CGFloat = 28
        static let card: CGFloat = 18
    }

    // MARK: - Construction

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(UIColor { trait in
            UIColor.fromHex(trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

// MARK: - Media identity

extension MediaCategory {
    /// Each media family carries its own hue so the same idea reads the same everywhere.
    var tint: Color {
        switch self {
        case .video: Color(uiColor: .systemIndigo)
        case .audio: Color(uiColor: .systemPink)
        case .image: Color(uiColor: .systemTeal)
        case .animatedImage: Color(uiColor: .systemOrange)
        }
    }

    var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .image: "photo"
        case .animatedImage: "square.stack.3d.forward.dottedline"
        }
    }

    var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Photo"
        case .animatedImage: "Animated"
        }
    }
}

extension UIColor {
    static func fromHex(_ hex: Int) -> UIColor {
        UIColor(
            red:   CGFloat((hex >> 16) & 0xff) / 255.0,
            green: CGFloat((hex >>  8) & 0xff) / 255.0,
            blue:  CGFloat( hex        & 0xff) / 255.0,
            alpha: 1
        )
    }
}
