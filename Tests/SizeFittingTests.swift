import CoreGraphics
import XCTest
@testable import Converter

/// A chosen size is a limit: it often comes from somewhere the file has to be sent.
final class SizeFittingTests: XCTestCase {
    private let source = VideoEncodePlan(targetDimensions: nil, targetFPS: nil, audioBitrateKbps: 64, videoBitrateKbps: 1_000)

    /// Stands in for an encoder: writes files of the given sizes and records what it was asked for.
    private final class FakeEncoder {
        var sizes: [Int]
        var plans: [VideoEncodePlan] = []
        var urls: [URL] = []
        init(_ sizes: [Int]) { self.sizes = sizes }

        func encode(_ plan: VideoEncodePlan) throws -> URL {
            plans.append(plan)
            let url = TempStorage.url(extension: "fit")
            try Data(count: sizes.removeFirst()).write(to: url)
            urls.append(url)
            return url
        }

        var remaining: [URL] { urls.filter { FileManager.default.fileExists(atPath: $0.path) } }
    }

    private func plan(for budget: Int64?, seconds: Double) -> VideoEncodePlan {
        var plan = source
        plan.videoBitrateKbps = BitrateCalculator.videoBitrateKbps(
            targetBytes: budget ?? 0, durationSec: seconds, audioBitrateKbps: 64, minimumVideoBitrateKbps: 40
        )
        return plan
    }

    func testAFileThatFitsIsEncodedOnce() async throws {
        let encoder = FakeEncoder([900_000])
        let encoded = try await VideoSizeFitter.encode(
            target: 1_000_000, duration: 10, plan: { budget, _ in self.plan(for: budget, seconds: 10) },
            onRetry: { _ in XCTFail("Fits already") }, encode: encoder.encode
        )
        defer { try? FileManager.default.removeItem(at: encoded.url) }
        XCTAssertEqual(encoder.plans.count, 1)
        XCTAssertEqual(encoder.remaining, [encoded.url])
    }

    func testAnOversizedFileIsEncodedAgainLowerAndTheFirstOneIsDeleted() async throws {
        let encoder = FakeEncoder([1_200_000, 970_000])
        var retries: [Int64] = []
        let encoded = try await VideoSizeFitter.encode(
            target: 1_000_000, duration: 10, plan: { budget, _ in self.plan(for: budget, seconds: 10) },
            onRetry: { retries.append($0) }, encode: encoder.encode
        )
        defer { try? FileManager.default.removeItem(at: encoded.url) }
        XCTAssertEqual(retries, [1_000_000])
        XCTAssertEqual(encoder.plans.count, 2)
        XCTAssertLessThan(encoder.plans[1].videoBitrateKbps, encoder.plans[0].videoBitrateKbps)
        XCTAssertEqual(encoded.url, encoder.urls[1])
        XCTAssertEqual(encoder.remaining, [encoded.url])
    }

    func testAStuckEncoderGetsASmallerPictureWhenThatIsAllowed() async throws {
        let encoder = FakeEncoder([3_500_000, 3_450_000, 900_000])
        let encoded = try await VideoSizeFitter.encode(
            target: 1_000_000, duration: 10,
            plan: { budget, retry in
                var plan = self.plan(for: budget, seconds: 10)
                if retry?.encoderAtLimit == true { plan.targetDimensions = CGSize(width: 640, height: 360) }
                return plan
            },
            onRetry: { _ in }, encode: encoder.encode
        )
        defer { try? FileManager.default.removeItem(at: encoded.url) }
        XCTAssertNil(encoder.plans[1].targetDimensions)
        XCTAssertEqual(encoded.plan.targetDimensions, CGSize(width: 640, height: 360))
        XCTAssertEqual(encoder.remaining, [encoded.url])
    }

    func testAStuckEncoderWithLockedFramesStopsAndKeepsTheSmallestFile() async throws {
        let encoder = FakeEncoder([3_500_000, 3_450_000])
        let encoded = try await VideoSizeFitter.encode(
            target: 1_000_000, duration: 10, plan: { budget, _ in self.plan(for: budget, seconds: 10) },
            onRetry: { _ in }, encode: encoder.encode
        )
        defer { try? FileManager.default.removeItem(at: encoded.url) }
        XCTAssertEqual(encoder.plans.count, 2)
        XCTAssertEqual(encoder.remaining, [encoder.urls[1]])
    }

    func testAFailedRetryLeavesNothingBehind() async throws {
        let encoder = FakeEncoder([1_200_000])
        do {
            _ = try await VideoSizeFitter.encode(
                target: 1_000_000, duration: 10, plan: { budget, _ in self.plan(for: budget, seconds: 10) },
                onRetry: { _ in },
                encode: { plan in
                    if !encoder.plans.isEmpty { throw ConversionError.cancelled }
                    return try encoder.encode(plan)
                }
            )
            XCTFail("Expected the cancellation to surface")
        } catch ConversionError.cancelled {}
        XCTAssertTrue(encoder.remaining.isEmpty)
    }

    // MARK: GIF

    private let landscape = CGSize(width: 1920, height: 1080)

    func testGIFStepsShrinkUntilOnlyColorsAreLeft() throws {
        for fine in [false, true] {
            let steps = GIFPlanner.steps(source: landscape, sourceFPS: 60, lockedDimensions: nil, lockedFPS: nil, fine: fine)
            XCTAssertEqual(steps.first, GIFPlan(dimensions: CGSize(width: 1280, height: 720), fps: 25))
            let sizes = steps.map { GIFPlanner.bytes(for: $0, duration: 6) }
            XCTAssertEqual(sizes, sizes.sorted(by: >))
            XCTAssertEqual(Set(steps).count, steps.count)
            let smallest = try XCTUnwrap(steps.last)
            XCTAssertTrue(steps.filter { $0.colors < 256 }.allSatisfy { $0.dimensions == smallest.dimensions })
        }
    }

    func testGIFsNeverOutgrowTheirSource() {
        let steps = GIFPlanner.steps(source: CGSize(width: 320, height: 240), sourceFPS: 12,
                                     lockedDimensions: nil, lockedFPS: nil, fine: true)
        XCTAssertEqual(steps.first, GIFPlan(dimensions: CGSize(width: 320, height: 240), fps: 12))
    }

    func testLockedGIFSettingsStayPut() {
        let locked = CGSize(width: 854, height: 480)
        let both = GIFPlanner.steps(source: landscape, sourceFPS: 30, lockedDimensions: locked, lockedFPS: 10, fine: true)
        XCTAssertTrue(both.allSatisfy { $0.dimensions == locked && $0.fps == 10 })
        XCTAssertEqual(both.map(\.colors), [256, 128, 64, 32, 16])
        let rate = GIFPlanner.steps(source: landscape, sourceFPS: 30, lockedDimensions: nil, lockedFPS: 10, fine: true)
        XCTAssertTrue(rate.allSatisfy { $0.fps == 10 })
        let size = GIFPlanner.steps(source: landscape, sourceFPS: 30, lockedDimensions: locked, lockedFPS: nil, fine: true)
        XCTAssertTrue(size.allSatisfy { $0.dimensions == locked })
    }

    /// Busy and calm clips differ widely in size at the same settings; both should land inside the limit.
    func testGIFSearchSettlesInsideTheLimitForAnyKindOfClip() throws {
        let steps = GIFPlanner.steps(source: landscape, sourceFPS: 30, lockedDimensions: nil, lockedFPS: nil, fine: true)
        for density in [0.05, 0.1, 0.2, 0.3, 0.5, 0.9] {
            for target in [Int64(2_000_000), 5_000_000, 10_000_000, 25_000_000] {
                var plan = try XCTUnwrap(GIFPlanner.plan(steps: steps, targetBytes: target, duration: 6))
                var search = GIFSizeSearch(steps: steps, targetBytes: target, duration: 6)
                var tried = [plan]
                var sizes = [GIFPlanner.bytes(for: plan, duration: 6, density: density)]
                while let next = search.next(after: plan, bytes: sizes.last!) {
                    plan = next
                    tried.append(plan)
                    sizes.append(GIFPlanner.bytes(for: plan, duration: 6, density: density))
                }
                XCTAssertLessThanOrEqual(tried.count, GIFSizeSearch.maximumAttempts)
                XCTAssertEqual(Set(tried).count, tried.count, "No settings are encoded twice")
                let best = try XCTUnwrap(sizes.filter { $0 <= target }.max(), "density \(density), target \(target)")
                if best < target * 6 / 10 { XCTAssertTrue(tried.contains(steps[0]), "Only the best GIF may leave room unused") }
            }
        }
    }

    func testAudioRoundsDownToABitrateThatFits() {
        // 175 kbps of room is not enough for 192.
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 21_875_000, durationSec: 1_000), 160)
        // 128 kbps needs 16 MB plus 2% reserved for the container.
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 16_320_000, durationSec: 1_000), 128)
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 16_319_999, durationSec: 1_000), 96)
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 15_800_000, durationSec: 1_000), 96)
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 1_000_000, durationSec: 51), 128)
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 20_000_000, durationSec: 1_020), 128)
        XCTAssertEqual(BitrateCalculator.audioBitrateKbps(targetBytes: 1, durationSec: 1_000), 32)
    }

    func testAudioRetriesEvenOneByteOverAndRemovesOldOutput() async throws {
        var rates: [Int] = []
        var urls: [URL] = []
        var retries: [Int64] = []
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        let result = try await AudioConverter.encodeToFit(
            target: 1_000, bitrate: 128, minimum: 32, onRetry: { retries.append($0) }
        ) { rate in
            let url = TempStorage.url(for: .mp3)
            let bytes = rate == 128 ? 1_001 : 800
            try Data(count: bytes).write(to: url)
            rates.append(rate)
            urls.append(url)
            return ConversionResult(url: url, outputFormat: .mp3, sizeOnDisk: Int64(bytes))
        }
        XCTAssertEqual(rates, [128, 96])
        XCTAssertEqual(retries, [1_000])
        XCTAssertEqual(urls.filter { FileManager.default.fileExists(atPath: $0.path) }, [result.url])
        XCTAssertEqual(result.sizeOnDisk, 800)
    }

    func testAudioStopsAtFormatFloorAndLeavesQualityModeAlone() async throws {
        for target: Int64? in [1_000, nil] {
            var rates: [Int] = []
            _ = try await AudioConverter.encodeToFit(
                target: target, bitrate: 96, minimum: 64, onRetry: { _ in }
            ) { rate in
                rates.append(rate)
                return ConversionResult(url: TempStorage.url(for: .m4a), outputFormat: .m4a, sizeOnDisk: 2_000)
            }
            XCTAssertEqual(rates, target == nil ? [96] : [96, 64])
        }
    }

    func testAudioCancellationDuringRetryRemovesTheEarlierFile() async throws {
        let first = TempStorage.url(for: .mp3)
        defer { try? FileManager.default.removeItem(at: first) }
        do {
            _ = try await AudioConverter.encodeToFit(
                target: 1_000, bitrate: 128, minimum: 32, onRetry: { _ in }
            ) { rate in
                guard rate == 128 else { throw CancellationError() }
                try Data(count: 1_001).write(to: first)
                return ConversionResult(url: first, outputFormat: .mp3, sizeOnDisk: 1_001)
            }
            XCTFail("A cancelled encode must not publish the oversized output")
        } catch ConversionError.cancelled {
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        }
    }

    func testAudioKeepsTheSmallestUsableResultIfALowerRateFails() async throws {
        let first = TempStorage.url(for: .ogg)
        defer { try? FileManager.default.removeItem(at: first) }
        let result = try await AudioConverter.encodeToFit(
            target: 1_000, bitrate: 64, minimum: 32, onRetry: { _ in }
        ) { rate in
            guard rate == 64 else { throw ConversionError.engineFailed("Unsupported bitrate") }
            try Data(count: 1_001).write(to: first)
            return ConversionResult(url: first, outputFormat: .ogg, sizeOnDisk: 1_001)
        }
        XCTAssertEqual(result.url, first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
    }
}
