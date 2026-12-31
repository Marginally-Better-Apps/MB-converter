import CoreGraphics
import Foundation

/// The shape the crop frame keeps while it is resized.
enum CropAspect: String, CaseIterable, Identifiable, Hashable {
    case freeform, original
    case square
    case portrait4x5, portrait3x4, portrait9x16
    case landscape5x4, landscape4x3, landscape16x9

    static let groups: [[CropAspect]] = [
        [.freeform, .original],
        [.square],
        [.portrait4x5, .portrait3x4, .portrait9x16],
        [.landscape5x4, .landscape4x3, .landscape16x9]
    ]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .freeform: "Freeform"
        case .original: "Original"
        case .square: "Square"
        case .portrait4x5: "4:5"
        case .portrait3x4: "3:4"
        case .portrait9x16: "9:16"
        case .landscape5x4: "5:4"
        case .landscape4x3: "4:3"
        case .landscape16x9: "16:9"
        }
    }

    /// Width divided by height, or `nil` when the frame can take any shape.
    func ratio(for source: CGSize) -> Double? {
        switch self {
        case .freeform: nil
        case .original: source.width > 0 && source.height > 0 ? Double(source.width / source.height) : nil
        case .square: 1
        case .portrait4x5: 4.0 / 5
        case .portrait3x4: 3.0 / 4
        case .portrait9x16: 9.0 / 16
        case .landscape5x4: 5.0 / 4
        case .landscape4x3: 4.0 / 3
        case .landscape16x9: 16.0 / 9
        }
    }

    /// The same frame after the media turns 90 degrees.
    var rotated: CropAspect {
        switch self {
        case .freeform, .original, .square: self
        case .portrait4x5: .landscape5x4
        case .portrait3x4: .landscape4x3
        case .portrait9x16: .landscape16x9
        case .landscape5x4: .portrait4x5
        case .landscape4x3: .portrait3x4
        case .landscape16x9: .portrait9x16
        }
    }

    /// The preset an existing crop was made with, allowing for whole-pixel rounding.
    static func matching(_ crop: CropRegion?, in source: CGSize) -> CropAspect {
        guard let crop, crop.width > 0, crop.height > 0 else { return .freeform }
        return allCases.first { aspect in
            guard let ratio = aspect.ratio(for: source) else { return false }
            return abs(crop.width - crop.height * ratio) <= max(1, ratio)
        } ?? .freeform
    }
}

extension CropRegion {
    /// The largest region of this shape, kept as close as possible to the current one.
    func reshaped(to ratio: Double, in source: CGSize) -> CropRegion {
        let width = min(Double(source.width), Double(source.height) * ratio)
        let height = width / ratio
        let region = CropRegion(x: x + (self.width - width) / 2, y: y + (self.height - height) / 2,
                                width: width, height: height)
        return region.clamped(to: source) ?? self
    }

    /// Gives a freely dragged region a fixed shape. The side opposite the dragged handle stays
    /// put; `anchorX` and `anchorY` say which one (0 leading or top, 1 trailing or bottom), or
    /// 0.5 when that axis wasn't dragged and grows evenly from its center.
    func constrained(
        to ratio: Double, anchorX: Double, anchorY: Double, in source: CGSize, minimumSize: Double
    ) -> CropRegion {
        let fixedX = x + width * anchorX
        let fixedY = y + height * anchorY
        func room(_ position: Double, _ limit: Double, _ anchor: Double) -> Double {
            switch anchor {
            case 0: limit - position
            case 1: position
            default: 2 * min(position, limit - position)
            }
        }
        let wanted = anchorX == 0.5 ? height * ratio : anchorY == 0.5 ? width : (width + height * ratio) / 2
        let available = min(room(fixedX, Double(source.width), anchorX),
                            room(fixedY, Double(source.height), anchorY) * ratio)
        let newWidth = min(max(wanted, minimumSize * max(1, ratio)), available)
        let newHeight = newWidth / ratio
        return CropRegion(x: fixedX - newWidth * anchorX, y: fixedY - newHeight * anchorY,
                          width: newWidth, height: newHeight)
    }
}
