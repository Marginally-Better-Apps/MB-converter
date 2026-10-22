import SwiftUI
import UIKit

/// App color tokens. Resolves automatically on light/dark trait changes.
/// A restrained navy-and-sky palette: one brand blue for actions, quiet neutrals everywhere else.
enum Theme {

    // Light hex            // Dark hex
    static let text       = dynamic(light: 0x0B1622, dark: 0xEEF4F9)
    static let background = dynamic(light: 0xF2F5F8, dark: 0x0A121B)
    /// Brand blue for primary actions and selection.
    static let primary    = dynamic(light: 0x0B4A78, dark: 0x9FD4FA)
    static let secondary  = dynamic(light: 0x7FC0E8, dark: 0x0F5680)
    /// Hairline borders and dividers.
    static let accent     = dynamic(light: 0xDCE4EC, dark: 0x213246)

    // MARK: - Surfaces & text

    /// Cards and grouped rows.
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x111C28)

    /// Inset wells inside cards (search fields, segmented tracks, thumbnails).
    static let surfaceSunken = dynamic(light: 0xF4F7FA, dark: 0x0D1620)

    /// Subtle text for secondary labels.
    static let textMuted = dynamic(light: 0x5A6A79, dark: 0x8FA1B3)

    /// Faint text for tertiary details and placeholders.
    static let textFaint = dynamic(light: 0x8D9AA7, dark: 0x5F7184)

    /// Interactive tint for icons and links — a touch brighter than `primary`.
    static let tint = dynamic(light: 0x1769B8, dark: 0x7FC4F5)

    /// Foreground on `primary` fills.
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x061320)

    static let separator = accent

    static let success = dynamic(light: 0x1C7C63, dark: 0x5FD3AE)
    static let warning = dynamic(light: 0x9A6400, dark: 0xF2C25C)
    static let danger = dynamic(light: 0xB42318, dark: 0xFF8A80)

    // MARK: - Shape & spacing

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Per-category hues, all within the blue family so the palette stays calm.
    static func tint(for category: ToolCategory) -> Color {
        switch category {
        case .pdf: dynamic(light: 0x1D5C99, dark: 0x8CC6F5)
        case .documents: dynamic(light: 0x2C6CB0, dark: 0x9CCBF7)
        case .spreadsheets: dynamic(light: 0x16788A, dark: 0x7FD3E2)
        case .images: dynamic(light: 0x3B5FC4, dark: 0xA9BEFA)
        case .video: dynamic(light: 0x2A4F9E, dark: 0x9EB6F2)
        case .audio: dynamic(light: 0x10788F, dark: 0x7ED0E5)
        case .utilities: dynamic(light: 0x4A5F75, dark: 0xAEBFD1)
        }
    }

    // MARK: - Construction

    static func dynamic(light: Int, dark: Int) -> Color {
        Color(UIColor { trait in
            let hex = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor.fromHex(hex)
        })
    }
}

private extension UIColor {
    static func fromHex(_ hex: Int) -> UIColor {
        UIColor(
            red:   CGFloat((hex >> 16) & 0xff) / 255.0,
            green: CGFloat((hex >>  8) & 0xff) / 255.0,
            blue:  CGFloat( hex        & 0xff) / 255.0,
            alpha: 1
        )
    }
}
