import Foundation

final class VideoConverter: Converter {
    private let runner = FFmpegCommandRunner()
    private let imageConverter = ImageConverter()
    private let audioConverter = AudioConverter()

    func cancel() {
        runner.cancel()
        imageConverter.cancel()
        audioConverter.cancel()
    }

    func convert(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)? = nil
    ) async throws -> ConversionResult {
        try Task.checkCancellation()
        guard input.category == .video else {
            throw ConversionError.unsupportedConversion
        }

        switch config.outputFormat.category {
        case .video:
            return try await convertVideo(input: input, config: config, progress: progress, encodingStats: encodingStats)
        case .audio:
            return try await audioConverter.convert(input: input, config: config, progress: progress, encodingStats: encodingStats)
        case .image:
            return try await extractFrame(input: input, config: config, progress: progress, encodingStats: encodingStats)
        case .animatedImage:
            throw ConversionError.unsupportedConversion
        }
    }

    private func convertVideo(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> ConversionResult {
        guard let videoCodec = Self.videoCodec(for: config.outputFormat) else {
            throw ConversionError.codecUnavailable(
                reason: CodecCapability.unsupportedReason(for: config.outputFormat) ?? "The selected video encoder is unavailable."
            )
        }

        guard config.videoSpeed.isFinite, AudioExportParameters.videoSpeedRange.contains(config.videoSpeed) else {
            throw ConversionError.invalidInput("Choose a video speed between 0.5× and 2×.")
        }
        // Planning, bitrate and progress use the output timeline after the speed change.
        let duration = input.duration.flatMap { $0 > 0 ? $0 / config.videoSpeed : nil }
        let canStreamCopy = config.canAttemptStreamCopy(from: input)

        if let issue = CodecCapability.decodeIssue(videoCodec: input.videoCodec), !canStreamCopy {
            throw ConversionError.codecUnavailable(
                reason: "\(issue.codecLabel) video cannot be decoded by the current FFmpeg runtime. \(issue.reason)"
            )
        }

        if canStreamCopy {
            do {
                return try await remuxVideo(
                    input: input,
                    config: config,
                    duration: duration,
                    progress: progress,
                    encodingStats: encodingStats
                )
            } catch {
                if Self.isCancellation(error) {
                    throw error
                }
                // If stream-copy fails despite compatible-looking metadata, fall back to the normal encode path.
            }
        }

        let targetBytes = config.targetSizeBytes ?? input.sizeOnDisk
        let hasAudio = input.audioCodec != nil
        let audioFilterArgument: String
        if hasAudio {
            var sourceChannels = 2
            var sourceSampleRate = 44_100
            let shiftsPitch = config.videoSpeed != 1 && !config.audioEdits.preservePitch
            if config.audioEdits.channels == .right || shiftsPitch {
                let probe = await Task.detached(priority: .userInitiated) {
                    FFmpegMediaProbe.probe(at: input.url)
                }.value
                try Task.checkCancellation()
                let audioStream = probe?.streams.first(where: { $0.codecType == "audio" })
                if config.audioEdits.channels == .right {
                    guard let channels = audioStream?.channels else {
                        throw ConversionError.invalidInput("The source audio channels could not be read.")
                    }
                    sourceChannels = channels
                }
                if shiftsPitch {
                    guard let sampleRate = audioStream?.sampleRate, sampleRate > 0 else {
                        throw ConversionError.invalidInput("The source audio sample rate could not be read.")
                    }
                    sourceSampleRate = sampleRate
                }
            }
            if let filter = AudioExportParameters.videoTrackFilter(config.audioEdits,
                                                                  sourceChannels: sourceChannels,
                                                                  speed: config.videoSpeed,
                                                                  sourceSampleRate: sourceSampleRate) {
                audioFilterArgument = " -af \(FFmpegCommandRunner.quoted(filter))"
            } else {
                audioFilterArgument = ""
            }
        } else {
            audioFilterArgument = ""
        }
        let hevcTag = config.outputFormat.ffmpegHEVCContainerTagArg
        let audioCodec = config.outputFormat == .webm ? "libopus" : "aac"
        if hasAudio, !FFmpegRuntimeInfo.hasEncoder(audioCodec) {
            throw ConversionError.codecUnavailable(
                reason: "\(config.outputFormat.displayName) output requires the \(audioCodec) audio encoder in the bundled FFmpeg runtime."
            )
        }
        let inputPath = FFmpegCommandRunner.quoted(input.url.path)
        let fastStart = config.outputFormat == .webm ? "" : " -movflags +faststart"
        let outputMuxer = config.outputFormat.ffmpegOutputMuxerArg
        let metadata = FFmpegMetadataOptions.outputFlags(config.metadata)

        func encode(_ plan: VideoEncodePlan) async throws -> URL {
            let outputURL = TempStorage.url(for: config.outputFormat)
            var commandConfig = config
            commandConfig.targetDimensions = plan.targetDimensions
            commandConfig.targetFPS = plan.targetFPS
            let filters = Self.videoFilters(input: input, config: commandConfig, includesSpeed: true)
            let fps = Self.fpsArgument(input: input, config: commandConfig)
            let source = "-y -mb-acceleration auto -i \(inputPath)\(filters)\(fps) -c:v \(videoCodec)\(hevcTag) -b:v \(plan.videoBitrateKbps)k"
            let audioArguments = hasAudio ? " -c:a \(audioCodec) -b:a \(plan.audioBitrateKbps)k\(audioFilterArgument)" : " -an"
            let output = "\(audioArguments)\(outputMuxer)\(fastStart)\(metadata) \(FFmpegCommandRunner.quoted(outputURL.path))"
            do {
                progress(0)
                if config.usesTwoPassVideoEncoding {
                    try await runTwoPasses(source: source, output: output, format: config.outputFormat, duration: duration,
                                           progress: progress, encodingStats: encodingStats)
                } else {
                    try await runner.run(source + output, duration: duration, progress: progress,
                                         onLogLine: Self.logStatsHandler(for: encodingStats),
                                         onEncodingStats: encodingStats)
                }
                progress(1)
                return outputURL
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                throw error
            }
        }

        let encoded = try await VideoSizeFitter.encode(
            // At 100% the user asked for original quality, not for a limit.
            target: config.prefersRemuxWhenPossible ? nil : config.targetSizeBytes,
            duration: duration,
            plan: { budget, retry in
                Self.encodePlan(input: input, config: config, budget: budget ?? targetBytes, retry: retry,
                                duration: duration, hasAudio: hasAudio)
            },
            onRetry: { encodingStats?(FFmpegEncodingDisplayStats(refittingBytes: $0)) },
            encode: encode
        )
        do {
            return try await result(for: encoded.url, format: config.outputFormat,
                                    audioEncodeKbps: hasAudio ? encoded.plan.audioBitrateKbps : nil)
        } catch {
            try? FileManager.default.removeItem(at: encoded.url)
            throw error
        }
    }

    private func runTwoPasses(
        source: String,
        output: String,
        format: OutputFormat,
        duration: TimeInterval?,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws {
        let passLog = TempStorage.url(extension: "log")
        let discard = TempStorage.url(extension: format.fileExtension)
        defer {
            try? FileManager.default.removeItem(at: discard)
            cleanupPassLogs(passLog)
        }
        let logPath = FFmpegCommandRunner.quoted(passLog.path)
        let analyzed = FFmpegPassProgressEstimate()
        let analysisStats: @Sendable (FFmpegEncodingDisplayStats) -> Void = { stats in
            analyzed.record(stats)
            encodingStats?(stats)
        }
        try await runner.run(
            "\(source) -pass 1 -passlogfile \(logPath) -an\(format.ffmpegFirstPassMuxerArg) \(FFmpegCommandRunner.quoted(discard.path))",
            duration: duration,
            progress: { progress($0 * 0.45) },
            onLogLine: Self.logStatsHandler(for: analysisStats),
            onEncodingStats: analysisStats
        )
        // The first pass reveals the length of streams that don't report one.
        let knownDuration = duration ?? analyzed.duration
        if duration == nil, knownDuration != nil { progress(0.45) }
        try? FileManager.default.removeItem(at: discard)
        try await runner.run(
            "\(source) -pass 2 -passlogfile \(logPath)\(output)",
            duration: knownDuration,
            progress: { progress(0.45 + $0 * 0.55) },
            onLogLine: Self.logStatsHandler(for: encodingStats),
            onEncodingStats: encodingStats
        )
    }

    /// Settings that should produce about `budget` bytes. A retry may go below the usual quality floor.
    private static func encodePlan(
        input: MediaFile,
        config: ConversionConfig,
        budget: Int64,
        retry: VideoSizeFitter.Retry?,
        duration: Double?,
        hasAudio: Bool
    ) -> VideoEncodePlan {
        let sourceVideoBitrateBps = BitrateCalculator.sourceVideoBitrateBps(
            totalBitrateBps: input.bitrate,
            audioBitrateBps: input.audioBitrate
        )
        var plan = VideoEncodePlan(targetDimensions: config.targetDimensions, targetFPS: config.targetFPS,
                                   audioBitrateKbps: 0, videoBitrateKbps: 0)
        if config.operationMode == .autoTarget {
            var budgetConfig = config
            budgetConfig.targetSizeBytes = budget
            let planningInput = planningInput(input: input, config: config)
            let automatic = if let retry, retry.encoderAtLimit {
                AutoTargetPlanner.smallerVideoPlan(than: retry.previous, input: planningInput,
                                                   config: budgetConfig, includesAudio: hasAudio)
            } else {
                AutoTargetPlanner.videoPlan(input: planningInput, config: budgetConfig, includesAudio: hasAudio)
            }
            plan = VideoEncodePlan(targetDimensions: automatic.targetDimensions, targetFPS: automatic.targetFPS,
                                   audioBitrateKbps: automatic.audioBitrateKbps,
                                   videoBitrateKbps: automatic.videoBitrateKbps)
        } else {
            if hasAudio {
                let suggested = duration.map {
                    BitrateCalculator.suggestedAudioBitrate(for: config.targetSizeBytes ?? input.sizeOnDisk, durationSec: $0)
                } ?? 128
                let requested = BitrateCalculator.capAudioEncodeKbps(
                    requested: config.preferredAudioBitrateKbps ?? suggested,
                    sourceBps: input.audioBitrate
                )
                plan.audioBitrateKbps = config.outputFormat == .webm ? min(requested, 128) : requested
            }
            let minimum = BitrateCalculator.minimumVideoBitrateKbps(
                dimensions: effectiveVideoDimensions(input: input, config: config),
                fps: config.targetFPS ?? input.fps,
                outputFormat: config.outputFormat,
                sourceVideoBitrateBps: sourceVideoBitrateBps
            )
            if let duration {
                plan.videoBitrateKbps = BitrateCalculator.videoBitrateKbps(
                    targetBytes: budget,
                    durationSec: duration,
                    audioBitrateKbps: plan.audioBitrateKbps,
                    minimumVideoBitrateKbps: minimum
                )
            }
        }
        guard let duration else {
            // Raw/elementary streams (e.g. .m2v) may not report a length, so bytes can't be planned.
            var planned = config
            planned.targetDimensions = plan.targetDimensions
            planned.targetFPS = plan.targetFPS
            plan.videoBitrateKbps = BitrateCalculator.qualityDrivenVideoBitrateKbps(
                quality: config.videoQuality ?? 0.72,
                dimensions: effectiveVideoDimensions(input: input, config: planned),
                fps: planned.targetFPS ?? input.fps,
                outputFormat: config.outputFormat,
                sourceVideoBitrateBps: sourceVideoBitrateBps
            )
            return plan
        }
        if retry != nil {
            plan.videoBitrateKbps = BitrateCalculator.videoBitrateKbps(
                targetBytes: budget,
                durationSec: duration,
                audioBitrateKbps: plan.audioBitrateKbps,
                minimumVideoBitrateKbps: VideoSizeFitter.minimumVideoBitrateKbps
            )
        }
        return plan
    }

    private static func logStatsHandler(
        for handler: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) -> (@Sendable (String) -> Void)? {
        guard let handler else { return nil }
        return { @Sendable line in
            if let stats = FFmpegLogStatsParser.parseProgressLine(line) {
                handler(stats)
            }
        }
    }

    private func remuxVideo(
        input: MediaFile,
        config: ConversionConfig,
        duration: TimeInterval?,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> ConversionResult {
        let outputURL = TempStorage.url(for: config.outputFormat)
        let inputPath = FFmpegCommandRunner.quoted(input.url.path)
        let outputPath = FFmpegCommandRunner.quoted(outputURL.path)
        let outputMuxer = config.outputFormat.ffmpegOutputMuxerArg
        let fastStart = config.outputFormat == .webm ? "" : " -movflags +faststart"
        let hevcTag = config.outputFormat.ffmpegHEVCContainerTagArg
        let meta = FFmpegMetadataOptions.outputFlags(config.metadata)
        let command = "-y -i \(inputPath) -map 0:v:0 -map 0:a:0? -c copy\(hevcTag)\(outputMuxer)\(fastStart)\(meta) \(outputPath)"
        do {
            progress(0)
            try await runner.run(
                command,
                duration: duration,
                progress: progress,
                onEncodingStats: encodingStats
            )
            progress(1)
            return try await result(for: outputURL, format: config.outputFormat)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    private func extractFrame(
        input: MediaFile,
        config: ConversionConfig,
        progress: @escaping @Sendable (Double) -> Void,
        encodingStats: (@Sendable (FFmpegEncodingDisplayStats) -> Void)?
    ) async throws -> ConversionResult {
        let needsImageTuning = config.targetSizeBytes != nil && config.outputFormat.supportsTargetSize
        let outputURL = needsImageTuning ? TempStorage.url(extension: "png") : TempStorage.url(for: config.outputFormat)
        let time = config.frameTimeForExtraction ?? 0
        let extractionFormat: OutputFormat = needsImageTuning ? .png : config.outputFormat
        let outputMuxer = extractionFormat.ffmpegOutputMuxerArg
        let imageCodecArg: String = {
            switch extractionFormat {
            case .jpg:
                return " -c:v mjpeg"
            case .png:
                return " -c:v png"
            default:
                return ""
            }
        }()
        let meta = FFmpegMetadataOptions.outputFlags(config.metadata)
        let filters = Self.videoFilters(input: input, config: config)
        let command = "-y -ss \(time) -i \(FFmpegCommandRunner.quoted(input.url.path))\(filters) -frames:v 1\(imageCodecArg)\(outputMuxer)\(meta) \(FFmpegCommandRunner.quoted(outputURL.path))"

        do {
            try await runner.run(command, duration: input.duration, progress: { progress($0 * 0.5) }, onEncodingStats: encodingStats)
            if needsImageTuning {
                let still = try await MediaInspector.inspect(url: outputURL)
                var imageConfig = config
                imageConfig.cropRegion = nil
                imageConfig.mediaRotation = .none
                imageConfig.isMirrored = false
                imageConfig.targetDimensions = nil
                let result = try await imageConverter.convert(input: still, config: imageConfig, progress: { progress(0.5 + $0 * 0.5) }, encodingStats: encodingStats)
                try? FileManager.default.removeItem(at: outputURL)
                return result
            }
            progress(1)
            return try await result(for: outputURL, format: config.outputFormat)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    private func result(
        for url: URL,
        format: OutputFormat,
        audioEncodeKbps: Int? = nil
    ) async throws -> ConversionResult {
        let media = try await MediaInspector.inspect(url: url)
        let outAudioBps: Int? = (format.category == .video)
            ? (audioEncodeKbps.map { $0 * 1000 } ?? media.audioBitrate)
            : nil
        return ConversionResult(
            url: url,
            outputFormat: format,
            sizeOnDisk: media.sizeOnDisk,
            dimensions: media.dimensions,
            duration: media.duration,
            fps: media.fps,
            bitrate: media.bitrate,
            audioBitrate: outAudioBps,
            videoCodec: media.videoCodec,
            audioCodec: media.audioCodec
        )
    }

    private func cleanupPassLogs(_ url: URL) {
        let paths = [
            url.path,
            "\(url.path)-0.log",
            "\(url.path)-0.log.mbtree"
        ]
        for path in paths {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if case ConversionError.cancelled = error {
            return true
        }
        return error is CancellationError
    }

    private static func videoCodec(for format: OutputFormat) -> String? {
        CodecCapability.encoderName(for: format)
    }

    private static func videoFilters(input: MediaFile, config: ConversionConfig,
                                     includesSpeed: Bool = false) -> String {
        let filters = frameFilters(input: input, config: config, includesSpeed: includesSpeed)
        return filters.isEmpty ? "" : " -vf \(filters.joined(separator: ","))"
    }

    /// Rotation, mirroring, cropping, scaling and speed, in the order they were edited.
    static func frameFilters(input: MediaFile, config: ConversionConfig, includesSpeed: Bool) -> [String] {
        var filters: [String] = []

        switch config.mediaRotation {
        case .none:
            break
        case .clockwise90:
            filters.append("transpose=clock")
        case .clockwise180:
            filters.append(contentsOf: ["hflip", "vflip"])
        case .clockwise270:
            filters.append("transpose=cclock")
        }

        if config.isMirrored {
            filters.append("hflip")
        }

        if let crop = config.cropRegion,
           let source = input.dimensions.map({ config.mediaRotation.applied(to: $0) }),
           let cropFilter = cropFilter(sourceDimensions: source, crop: crop) {
            filters.append(cropFilter)
        }

        if let target = config.targetDimensions {
            let rawW = Int(target.width.rounded())
            let rawH = Int(target.height.rounded())
            if let dims = VideoEncodeDimensions.even(width: rawW, height: rawH) {
                filters.append("scale=\(dims.width):\(dims.height)")
            }
        }

        if includesSpeed, config.videoSpeed != 1 {
            filters.append("setpts=PTS/\(AudioExportParameters.number(config.videoSpeed))")
            // Retimed frames would otherwise change the frame rate (2x of 30 fps is 60 fps).
            // Keep the source or selected rate by dropping or repeating frames.
            if let outputFPS = [config.targetFPS, input.fps].compactMap({ $0 }).filter({ $0 > 0 }).min() {
                filters.append("fps=\(AudioExportParameters.number(outputFPS))")
            }
        }

        return filters
    }

    private static func cropFilter(sourceDimensions source: CGSize, crop: CropRegion) -> String? {
        guard let clamped = crop.clamped(to: source),
              !clamped.isEffectivelyFullFrame(for: source)
        else { return nil }

        let sourceWidth = Int(source.width.rounded())
        let sourceHeight = Int(source.height.rounded())
        guard sourceWidth > 1, sourceHeight > 1 else { return nil }

        var width = max(2, Int(clamped.width.rounded()))
        var height = max(2, Int(clamped.height.rounded()))
        width -= width % 2
        height -= height % 2
        width = min(width, sourceWidth - sourceWidth % 2)
        height = min(height, sourceHeight - sourceHeight % 2)

        var x = max(0, Int(clamped.x.rounded()))
        var y = max(0, Int(clamped.y.rounded()))
        x = min(x, max(0, sourceWidth - width))
        y = min(y, max(0, sourceHeight - height))
        x -= x % 2
        y -= y % 2

        return "crop=\(width):\(height):\(x):\(y)"
    }

    private static func effectiveVideoDimensions(input: MediaFile, config: ConversionConfig) -> CGSize? {
        guard let source = input.dimensions else { return config.targetDimensions }
        let rotatedSource = config.mediaRotation.applied(to: source)
        return config.targetDimensions
            ?? config.cropRegion?.clamped(to: rotatedSource)?.dimensions
            ?? rotatedSource
    }

    /// The source as the encoder will see it: cropped, turned and at its new speed.
    static func planningInput(input: MediaFile, config: ConversionConfig) -> MediaFile {
        guard let source = input.dimensions else { return input }
        let rotatedSource = config.mediaRotation.applied(to: source)
        let dimensions: CGSize
        if let crop = config.cropRegion?.clamped(to: rotatedSource),
           !crop.isEffectivelyFullFrame(for: rotatedSource) {
            dimensions = crop.dimensions
        } else {
            dimensions = rotatedSource
        }

        guard dimensions != input.dimensions || config.videoSpeed != 1 else { return input }

        return MediaFile(
            id: input.id,
            url: input.url,
            originalFilename: input.originalFilename,
            category: input.category,
            sizeOnDisk: input.sizeOnDisk,
            dimensions: dimensions,
            duration: input.duration.map { $0 / config.videoSpeed },
            fps: input.fps,
            bitrate: input.bitrate,
            audioBitrate: input.audioBitrate,
            videoCodec: input.videoCodec,
            audioCodec: input.audioCodec,
            containerFormat: input.containerFormat
        )
    }

    private static func fpsArgument(input: MediaFile, config: ConversionConfig) -> String {
        guard let target = config.targetFPS,
              let source = input.fps,
              target < source else { return "" }
        return " -r \(target)"
    }

}

private final class FFmpegPassProgressEstimate: @unchecked Sendable {
    private let lock = NSLock()
    private var maximumTimeMilliseconds: Int64 = 0

    var duration: TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard maximumTimeMilliseconds > 0 else { return nil }
        return Double(maximumTimeMilliseconds) / 1000.0
    }

    func record(_ stats: FFmpegEncodingDisplayStats) {
        guard let timeMilliseconds = stats.timeMilliseconds, timeMilliseconds > 0 else { return }
        lock.lock()
        maximumTimeMilliseconds = max(maximumTimeMilliseconds, timeMilliseconds)
        lock.unlock()
    }
}
