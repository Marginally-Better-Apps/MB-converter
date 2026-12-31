import Foundation
import ImageIO
import UniformTypeIdentifiers

final class AnimatedImageConverter: Converter {
    private let runner = FFmpegCommandRunner()
    private let imageConverter = ImageConverter()

    func cancel() {
        runner.cancel()
        imageConverter.cancel()
    }

    func convert(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)? = nil
    ) async throws -> ConversionResult {
        try Task.checkCancellation()
        guard input.category == .animatedImage else {
            throw ConversionError.unsupportedConversion
        }

        switch config.outputFormat.category {
        case .video:
            return try await convertToVideo(input: input, config: config, progress: progress, encodingStats: encodingStats)
        case .image:
            return try await extractFirstFrame(input: input, config: config, progress: progress, encodingStats: encodingStats)
        case .audio, .animatedImage:
            throw ConversionError.unsupportedConversion
        }
    }

    private func convertToVideo(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> ConversionResult {
        guard let codec = Self.videoCodec(for: config.outputFormat) else {
            throw ConversionError.codecUnavailable(
                reason: CodecCapability.unsupportedReason(for: config.outputFormat) ?? "The selected video encoder is unavailable."
            )
        }

        guard let duration = input.duration, duration > 0 else {
            throw ConversionError.invalidInput("GIF duration is unavailable.")
        }

        let hevcTag = config.outputFormat.ffmpegHEVCContainerTagArg
        let inputPath = FFmpegCommandRunner.quoted(input.url.path)
        let outputMuxer = config.outputFormat.ffmpegOutputMuxerArg
        let metadata = FFmpegMetadataOptions.outputFlags(config.metadata)
        let onLog: (@Sendable (String) -> Void)? = encodingStats.map { encodingStats in
            { @Sendable line in
                if let stats = FFmpegLogStatsParser.parseProgressLine(line) { encodingStats(stats) }
            }
        }

        let encoded = try await VideoSizeFitter.encode(
            target: config.targetSizeBytes, duration: duration,
            plan: { budget, retry in
                Self.encodePlan(input: input, config: config, budget: budget ?? input.sizeOnDisk,
                                retry: retry, duration: duration)
            },
            onRetry: { encodingStats?(FFmpegEncodingDisplayStats(refittingBytes: $0)) },
            encode: { plan in
                let outputURL = TempStorage.url(for: config.outputFormat)
                var commandConfig = config
                commandConfig.targetDimensions = plan.targetDimensions
                commandConfig.targetFPS = plan.targetFPS
                let command = "-y -i \(inputPath)\(Self.videoFilters(config: commandConfig))\(Self.fpsArgument(input: input, config: commandConfig)) -c:v \(codec)\(hevcTag) -b:v \(plan.videoBitrateKbps)k -pix_fmt yuv420p -an\(outputMuxer)\(metadata) \(FFmpegCommandRunner.quoted(outputURL.path))"
                do {
                    progress(0)
                    try await runner.run(command, duration: duration, progress: progress,
                                         onLogLine: onLog, onEncodingStats: encodingStats)
                    progress(1)
                    return outputURL
                } catch {
                    try? FileManager.default.removeItem(at: outputURL)
                    throw error
                }
            }
        )
        do {
            let media = try await MediaInspector.inspect(url: encoded.url)
            return ConversionResult(
                url: encoded.url,
                outputFormat: config.outputFormat,
                sizeOnDisk: media.sizeOnDisk,
                dimensions: media.dimensions,
                duration: media.duration,
                fps: media.fps,
                bitrate: media.bitrate,
                videoCodec: media.videoCodec,
                audioCodec: media.audioCodec
            )
        } catch {
            try? FileManager.default.removeItem(at: encoded.url)
            throw error
        }
    }

    private static func encodePlan(
        input: MediaFile, config: ConversionConfig, budget: Int64, retry: VideoSizeFitter.Retry?, duration: Double
    ) -> VideoEncodePlan {
        var plan = VideoEncodePlan(targetDimensions: config.targetDimensions, targetFPS: config.targetFPS,
                                   audioBitrateKbps: 0, videoBitrateKbps: 0)
        var minimum = VideoSizeFitter.minimumVideoBitrateKbps
        if config.operationMode == .autoTarget {
            var budgetConfig = config
            budgetConfig.targetSizeBytes = budget
            let automatic = if let retry, retry.encoderAtLimit {
                AutoTargetPlanner.smallerVideoPlan(than: retry.previous, input: input, config: budgetConfig, includesAudio: false)
            } else {
                AutoTargetPlanner.videoPlan(input: input, config: budgetConfig, includesAudio: false)
            }
            plan.targetDimensions = automatic.targetDimensions
            plan.targetFPS = automatic.targetFPS
            if retry == nil { minimum = automatic.videoBitrateKbps }
        } else if retry == nil {
            minimum = BitrateCalculator.minimumVideoBitrateKbps(
                dimensions: config.targetDimensions ?? input.dimensions,
                fps: config.targetFPS ?? input.fps,
                outputFormat: config.outputFormat,
                sourceVideoBitrateBps: input.bitrate
            )
        }
        plan.videoBitrateKbps = BitrateCalculator.videoBitrateKbps(
            targetBytes: budget, durationSec: duration, audioBitrateKbps: 0, minimumVideoBitrateKbps: minimum
        )
        return plan
    }

    private func extractFirstFrame(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> ConversionResult {
        encodingStats?(FFmpegEncodingDisplayStats(processingBackend: "ImageIO · System managed"))
        guard let source = CGImageSourceCreateWithURL(input.url as CFURL, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConversionError.invalidInput("Couldn't read GIF frame.")
        }

        let intermediate = TempStorage.url(extension: "png")
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ConversionError.engineFailed("Couldn't create image destination.")
        }
        CGImageDestinationAddImage(destination, frame, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ConversionError.engineFailed("Couldn't encode GIF frame.")
        }
        try (data as Data).write(to: intermediate, options: .atomic)
        progress(0.25)

        do {
            let still = try await MediaInspector.inspect(url: intermediate)
            let result = try await imageConverter.convert(input: still, config: config, progress: {
                progress(0.25 + $0 * 0.75)
            }, encodingStats: encodingStats)
            try? FileManager.default.removeItem(at: intermediate)
            return result
        } catch {
            try? FileManager.default.removeItem(at: intermediate)
            throw error
        }
    }

    private static func videoCodec(for format: OutputFormat) -> String? {
        CodecCapability.encoderName(for: format)
    }

    private static func videoFilters(config: ConversionConfig) -> String {
        guard let target = config.targetDimensions else { return "" }
        let rawW = Int(target.width.rounded())
        let rawH = Int(target.height.rounded())
        guard let dims = VideoEncodeDimensions.even(width: rawW, height: rawH) else { return "" }
        return " -vf scale=\(dims.width):\(dims.height)"
    }

    private static func fpsArgument(input: MediaFile, config: ConversionConfig) -> String {
        guard let fps = config.targetFPS ?? input.fps else { return "" }
        return " -r \(fps)"
    }
}
