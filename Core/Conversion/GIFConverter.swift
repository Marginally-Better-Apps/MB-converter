import Foundation

/// Turns a video into a looping GIF.
///
/// Each GIF shares one palette, chosen from the whole clip. That keeps colors steady between
/// frames and lets unchanged areas be skipped, which is most of what makes a GIF small.
final class GIFConverter: Converter {
    private let runner = FFmpegCommandRunner()

    func cancel() {
        runner.cancel()
    }

    func convert(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)? = nil
    ) async throws -> ConversionResult {
        try Task.checkCancellation()
        guard input.category == .video, config.outputFormat == .gif else {
            throw ConversionError.unsupportedConversion
        }
        guard CodecCapability.canEncode(.gif) else {
            throw ConversionError.codecUnavailable(
                reason: CodecCapability.unsupportedReason(for: .gif) ?? "The GIF encoder is unavailable."
            )
        }
        if let issue = CodecCapability.decodeIssue(videoCodec: input.videoCodec) {
            throw ConversionError.codecUnavailable(
                reason: "\(issue.codecLabel) video cannot be decoded by the current FFmpeg runtime. \(issue.reason)"
            )
        }
        guard config.videoSpeed.isFinite, AudioExportParameters.videoSpeedRange.contains(config.videoSpeed) else {
            throw ConversionError.invalidInput("Choose a video speed between 0.5× and 2×.")
        }
        guard let sourceSize = VideoConverter.planningInput(input: input, config: config).dimensions else {
            throw ConversionError.invalidInput("The video’s dimensions could not be read.")
        }

        let duration = input.duration.flatMap { $0 > 0 ? $0 / config.videoSpeed : nil }
        let steps = GIFPlanner.steps(source: sourceSize, sourceFPS: input.fps, config: config, fine: true)
        guard let largest = steps.first,
              var plan = GIFPlanner.plan(steps: steps, targetBytes: config.targetSizeBytes, duration: duration ?? 5)
        else { throw ConversionError.unsupportedConversion }

        var work = Work(url: input.url, filters: { plan in
            var frameConfig = config
            frameConfig.targetDimensions = nil
            frameConfig.targetFPS = plan.fps
            var filters = VideoConverter.frameFilters(input: input, config: frameConfig, includesSpeed: true)
            // A speed change already sets the rate.
            if config.videoSpeed == 1 { filters.append("fps=\(AudioExportParameters.number(plan.fps))") }
            return filters
        })
        var palettes: [Int: URL] = [:]
        var best: Attempt?
        defer {
            if let temporary = work.temporaryURL { try? FileManager.default.removeItem(at: temporary) }
            palettes.values.forEach { try? FileManager.default.removeItem(at: $0) }
        }

        do {
            let isHDR = input.videoColor?.isHDR == true
            if isHDR {
                work = try await renderStandardRange(work, plan: largest, duration: duration,
                                                     progress: { progress($0 * 0.4) }, encodingStats: encodingStats)
            }
            let encodingStart = isHDR ? 0.4 : 0
            var search: GIFSizeSearch?
            while true {
                let palette: URL
                if let existing = palettes[plan.colors] {
                    palette = existing
                } else {
                    palette = try await makePalette(work, plan: plan, encodingStats: encodingStats)
                    palettes[plan.colors] = palette
                }
                let start = best == nil ? encodingStart : 0
                let url = try await encode(work, plan: plan, palette: palette, metadata: config.metadata, duration: duration,
                                           progress: { progress(start + $0 * (1 - start)) }, encodingStats: encodingStats)
                let attempt = Attempt(url: url, plan: plan, bytes: Self.fileSize(url), target: config.targetSizeBytes)
                if let previous = best {
                    best = attempt.isBetter(than: previous) ? attempt : previous
                    try? FileManager.default.removeItem(at: attempt.isBetter(than: previous) ? previous.url : url)
                } else {
                    best = attempt
                }

                guard let target = config.targetSizeBytes else { break }
                if search == nil {
                    let measured = if let duration { duration } else { try await MediaInspector.inspect(url: url).duration ?? 1 }
                    search = GIFSizeSearch(steps: steps, targetBytes: target, duration: measured)
                }
                guard let next = search?.next(after: plan, bytes: attempt.bytes) else { break }
                plan = next
                encodingStats?(FFmpegEncodingDisplayStats(refittingBytes: target))
            }
            guard let best else { throw ConversionError.engineFailed("No GIF was written.") }
            progress(1)
            let media = try await MediaInspector.inspect(url: best.url)
            // Frame delays are whole hundredths of a second, so the measured rate reads like 15.05.
            return ConversionResult(url: best.url, outputFormat: .gif, sizeOnDisk: media.sizeOnDisk,
                                    dimensions: media.dimensions, duration: media.duration, fps: best.plan.fps)
        } catch {
            if let best { try? FileManager.default.removeItem(at: best.url) }
            throw error
        }
    }

    // MARK: Stages

    /// The video frames come from, and the edits still to be applied to them.
    private struct Work {
        let url: URL
        let filters: (GIFPlan) -> [String]
        var temporaryURL: URL?
    }

    private struct Attempt {
        let url: URL
        let plan: GIFPlan
        let bytes: Int64
        let target: Int64?

        /// Prefer the largest file within the limit, or the smallest one when none fits.
        func isBetter(than other: Attempt) -> Bool {
            guard let target else { return false }
            switch (bytes <= target, other.bytes <= target) {
            case (true, true): return bytes > other.bytes
            case (false, false): return bytes < other.bytes
            case (let fits, _): return fits
            }
        }
    }

    /// Palettes only work on standard-range color. HDR is tone mapped first, with every edit applied,
    /// into a small high-bitrate copy that the GIF passes then read.
    private func renderStandardRange(
        _ work: Work, plan: GIFPlan, duration: Double?,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> Work {
        let output = TempStorage.url(extension: "mp4")
        let size = VideoEncodeDimensions.even(width: Int(plan.dimensions.width.rounded()), height: Int(plan.dimensions.height.rounded()))
            ?? (width: 2, height: 2)
        let filters = work.filters(plan) + ["scale=\(size.width):\(size.height)"]
        let kbps = max(2_000, Int(Double(size.width * size.height) * plan.fps * 0.35 / 1_000))
        do {
            try await runner.run(
                "-y -mb-acceleration auto -i \(FFmpegCommandRunner.quoted(work.url.path)) -vf \(FFmpegCommandRunner.quoted(filters.joined(separator: ","))) -c:v h264_videotoolbox -b:v \(kbps)k -an -f mp4 \(FFmpegCommandRunner.quoted(output.path))",
                duration: duration, progress: progress, onEncodingStats: encodingStats
            )
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        return Work(url: output, filters: { ["fps=\(AudioExportParameters.number($0.fps))"] }, temporaryURL: output)
    }

    private func makePalette(
        _ work: Work, plan: GIFPlan, encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> URL {
        let palette = TempStorage.url(extension: "png")
        let filters = frames(work, plan: plan) + ["palettegen=max_colors=\(plan.colors):stats_mode=diff"]
        do {
            try await runner.run(
                "-y -mb-acceleration auto -i \(FFmpegCommandRunner.quoted(work.url.path)) -vf \(FFmpegCommandRunner.quoted(filters.joined(separator: ","))) -frames:v 1 -an -c:v png -pix_fmt rgba -f image2 \(FFmpegCommandRunner.quoted(palette.path))",
                duration: nil, progress: { _ in }
            )
        } catch {
            try? FileManager.default.removeItem(at: palette)
            throw error
        }
        return palette
    }

    private func encode(
        _ work: Work, plan: GIFPlan, palette: URL, metadata: MetadataExportPolicy, duration: Double?,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> URL {
        let output = TempStorage.url(for: .gif)
        // An ordered dither pattern stays put between frames; error diffusion shimmers and packs worse.
        let graph = "\(frames(work, plan: plan).joined(separator: ","))[video];movie='\(palette.path)'[palette];"
            + "[video][palette]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle"
        do {
            try await runner.run(
                "-y -mb-acceleration auto -i \(FFmpegCommandRunner.quoted(work.url.path)) -vf \(FFmpegCommandRunner.quoted(graph)) -an -c:v gif -pix_fmt pal8 -f gif\(FFmpegMetadataOptions.outputFlags(metadata)) \(FFmpegCommandRunner.quoted(output.path))",
                duration: duration, progress: progress, onEncodingStats: encodingStats
            )
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        return output
    }

    private func frames(_ work: Work, plan: GIFPlan) -> [String] {
        let width = max(1, Int(plan.dimensions.width.rounded()))
        let height = max(1, Int(plan.dimensions.height.rounded()))
        return work.filters(plan) + ["scale=\(width):\(height):flags=lanczos"]
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        return size?.int64Value ?? 0
    }
}
