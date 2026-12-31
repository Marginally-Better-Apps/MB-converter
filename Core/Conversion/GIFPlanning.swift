import CoreGraphics
import Foundation

/// Settings for one GIF. Colors only drop once the picture can't get any smaller.
struct GIFPlan: Hashable {
    let dimensions: CGSize
    let fps: Double
    var colors = GIFPlanner.maximumColors
}

/// Chooses GIF settings for a size limit.
///
/// GIF has no bitrate. Its size follows from pixels, frames and colors, and from how busy the
/// picture is, which varies about eightfold between clips. So plans start from a typical value and
/// `GIFConverter` corrects them with what it measures.
enum GIFPlanner {
    /// Larger or faster GIFs run to hundreds of megabytes and stutter in most apps.
    static let maximumShortEdge = 720.0
    static let maximumFPS = 25.0
    static let maximumColors = 256
    /// The largest size offered; past this a video is always the better choice.
    static let maximumOfferedBytes: Int64 = 50_000_000
    static let defaultTargetBytes: Int64 = 10_000_000

    static let resolutionPresets = [720.0, 480, 360, 240]
    private static let presetSteps = [(720.0, 25.0), (480, 15), (360, 12), (240, 10)]
    /// Small pictures look fine at low rates, and frames cost as much as pixels do. These steps are
    /// closer together than the presets, so a corrected GIF can use most of its size limit.
    private static let fineSteps = [
        (720.0, 25.0), (720, 20), (640, 20), (560, 20), (560, 15), (480, 15), (420, 15), (420, 12),
        (360, 12), (320, 12), (320, 10), (280, 10), (240, 10), (200, 10), (160, 10)
    ]
    /// Mostly whole hundredths of a second per frame, the unit GIF stores delays in.
    static let fpsPresets = [25.0, 20, 15, 12, 10]

    /// Typical bytes per pixel per frame of phone footage at full color.
    static let typicalDensity = 0.3

    private static let colorSteps = [256, 128, 64, 32, 16]

    /// The steps `config` allows for a video whose edited picture measures `source`.
    static func steps(source: CGSize, sourceFPS: Double?, config: ConversionConfig, fine: Bool) -> [GIFPlan] {
        let locks = config.operationMode == .autoTarget ? config.autoTargetLockPolicy : .manual
        return steps(
            source: source, sourceFPS: sourceFPS,
            lockedDimensions: locks.resolution ? config.targetDimensions ?? largestDimensions(for: source) : nil,
            lockedFPS: locks.fps ? config.targetFPS ?? maximumFPS : nil,
            fine: fine
        )
    }

    static func bytes(for plan: GIFPlan, duration: Double, density: Double = typicalDensity) -> Int64 {
        Int64((density * cost(plan) * max(duration, 0)).rounded(.up))
    }

    static func density(bytes: Int64, plan: GIFPlan, duration: Double) -> Double {
        let work = cost(plan) * duration
        return work > 0 ? Double(bytes) / work : typicalDensity
    }

    /// Every step from best to smallest. Locked values stay as they are.
    static func steps(
        source: CGSize, sourceFPS: Double?, lockedDimensions: CGSize?, lockedFPS: Double?, fine: Bool
    ) -> [GIFPlan] {
        let sourceRate = sourceFPS.flatMap { $0 > 0 ? $0 : nil } ?? maximumFPS
        func rate(_ fps: Double) -> Double { min(fps, sourceRate, maximumFPS) }

        var steps: [GIFPlan]
        switch (lockedDimensions, lockedFPS) {
        case let (dimensions?, fps?):
            steps = [GIFPlan(dimensions: dimensions, fps: rate(fps))]
        case let (dimensions?, nil):
            steps = fpsPresets.map { GIFPlan(dimensions: dimensions, fps: rate($0)) }
        case let (nil, fps):
            // A source smaller than the largest steps starts at its own size and their rates.
            steps = (fine ? fineSteps : presetSteps).map { edge, suitableFPS in
                GIFPlan(dimensions: scaled(source, toShortEdge: edge), fps: rate(fps ?? suitableFPS))
            }
        }
        steps = steps.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        if let smallest = steps.last {
            steps += colorSteps.dropFirst().map {
                GIFPlan(dimensions: smallest.dimensions, fps: smallest.fps, colors: $0)
            }
        }
        return steps
    }

    /// The best step expected to fit, or the smallest one when none is.
    static func plan(
        steps: [GIFPlan], targetBytes: Int64?, duration: Double, density: Double = typicalDensity
    ) -> GIFPlan? {
        guard let targetBytes else { return steps.first }
        return steps.first { bytes(for: $0, duration: duration, density: density) <= targetBytes } ?? steps.last
    }

    static func largestDimensions(for source: CGSize) -> CGSize {
        scaled(source, toShortEdge: maximumShortEdge)
    }

    static func scaled(_ source: CGSize, toShortEdge edge: Double) -> CGSize {
        let shortEdge = Double(min(source.width, source.height))
        guard shortEdge > edge else { return source }
        let scale = edge / shortEdge
        return CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
    }

    private static func cost(_ plan: GIFPlan) -> Double {
        let colorFactor = switch plan.colors {
        case 129...: 1.0
        case 65...128: 0.82
        case 33...64: 0.63
        case 17...32: 0.47
        default: 0.33
        }
        return Double(plan.dimensions.width * plan.dimensions.height) * plan.fps * colorFactor
    }
}

/// Moves from one encoded attempt to the next until a GIF makes good use of its size limit.
struct GIFSizeSearch {
    static let maximumAttempts = 4
    /// Below this share of the limit, a sharper GIF is worth encoding again.
    static let worthwhileShare = 0.65

    let steps: [GIFPlan]
    let targetBytes: Int64
    let duration: Double
    /// Steps before this index are known to be too big.
    private var firstUntested = 0
    private var encoded: Set<GIFPlan> = []

    init(steps: [GIFPlan], targetBytes: Int64, duration: Double) {
        self.steps = steps
        self.targetBytes = targetBytes
        self.duration = duration
    }

    /// The plan to encode next, or `nil` when `bytes` is as good as it is likely to get.
    mutating func next(after plan: GIFPlan, bytes: Int64) -> GIFPlan? {
        encoded.insert(plan)
        guard encoded.count < Self.maximumAttempts, let index = steps.firstIndex(of: plan) else { return nil }
        let density = GIFPlanner.density(bytes: bytes, plan: plan, duration: duration)
        func fits(_ candidate: GIFPlan) -> Bool {
            // Smaller pictures pack slightly worse, so leave some room.
            Double(GIFPlanner.bytes(for: candidate, duration: duration, density: density)) <= Double(targetBytes) * 0.95
        }

        if bytes > targetBytes {
            firstUntested = index + 1
            guard let next = steps[firstUntested...].first(where: fits) ?? steps.last else { return nil }
            return encoded.contains(next) ? nil : next
        }
        guard Double(bytes) < Double(targetBytes) * Self.worthwhileShare, firstUntested < index else { return nil }
        return steps[firstUntested..<index].first(where: fits)
    }
}
