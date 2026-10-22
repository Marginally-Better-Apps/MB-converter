import AVFoundation
import Foundation

/// Video and audio editing operations expressed as FFmpeg commands.
/// Command construction is pure (and unit-tested); `run` executes with an encoder fallback.
enum MediaToolkit {
    struct Probe: Sendable {
        var duration: Double
        var hasVideo: Bool
        var hasAudio: Bool
        var size: CGSize?
        var videoBitrateKbps: Int?
    }

    static func probe(_ url: URL) async throws -> Probe {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        var size: CGSize?
        var bitrate: Int?
        if let track = videoTracks.first {
            let natural = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            size = CGSize(width: abs(rect.width), height: abs(rect.height))
            if let rate = try? await track.load(.estimatedDataRate), rate > 0 { bitrate = Int(rate / 1000) }
        }
        if videoTracks.isEmpty, audioTracks.isEmpty {
            // AVFoundation can't open MKV/WebM etc.; fall back to the app's FFprobe-backed inspector.
            let media = try await MediaInspector.inspect(url: url)
            return Probe(
                duration: media.duration ?? 0,
                hasVideo: media.category == .video,
                hasAudio: media.audioCodec != nil || media.category == .audio,
                size: media.dimensions,
                videoBitrateKbps: media.bitrate.map { $0 / 1000 }
            )
        }
        return Probe(duration: duration.isFinite ? duration : 0, hasVideo: !videoTracks.isEmpty, hasAudio: !audioTracks.isEmpty, size: size, videoBitrateKbps: bitrate)
    }

    // MARK: - Encoding presets

    enum VideoEncoder: String, Sendable {
        case hardwareH264 = "h264_videotoolbox"
        /// Software MPEG-4 Part 2: always present in FFmpeg and playable everywhere.
        case mpeg4

        func arguments(bitrateKbps: Int) -> String {
            switch self {
            case .hardwareH264: "-c:v h264_videotoolbox -b:v \(bitrateKbps)k -pix_fmt yuv420p"
            case .mpeg4: "-c:v mpeg4 -q:v 3 -pix_fmt yuv420p"
            }
        }
    }

    static func videoBitrate(for probe: Probe) -> Int {
        if let source = probe.videoBitrateKbps, source > 0 { return min(max(source, 1_200), 16_000) }
        let pixels = (probe.size?.width ?? 1280) * (probe.size?.height ?? 720)
        return min(max(Int(pixels / 1_000 * 4), 1_500), 16_000)
    }

    static let audioArguments = "-c:a aac -b:a 160k"

    static func q(_ url: URL) -> String { FFmpegCommandRunner.quoted(url.path) }

    /// The bundled minimal FFmpeg can't guess muxers from extensions, so outputs name them explicitly.
    static func muxer(for url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v", "m4a": "mp4"
        case "mov": "mov"
        case "gif": "gif"
        case "jpg", "jpeg", "png": "image2"
        case "wav": "wav"
        case "aac": "adts"
        case "flac": "flac"
        case "mkv": "matroska"
        default: nil
        }
    }

    static func out(_ url: URL) -> String {
        (muxer(for: url).map { "-f \($0) " } ?? "") + q(url)
    }

    static func seconds(_ value: Double) -> String { String(format: "%.3f", max(0, value)) }

    // MARK: - Command builders

    struct Command: Sendable {
        /// Arguments with an `{ENCODER}` placeholder where the video encoder goes.
        let arguments: String
        /// Expected output duration for progress reporting.
        let duration: Double?
        let reencodesVideo: Bool

        func resolved(encoder: VideoEncoder, bitrateKbps: Int) -> String {
            arguments.replacingOccurrences(of: "{ENCODER}", with: encoder.arguments(bitrateKbps: bitrateKbps))
        }
    }

    static func trim(_ input: URL, start: Double, end: Double, precise: Bool, hasVideo: Bool, output: URL) -> Command {
        let duration = max(0.05, end - start)
        if !precise {
            return Command(arguments: "-y -ss \(seconds(start)) -i \(q(input)) -t \(seconds(duration)) -map 0 -c copy -avoid_negative_ts make_zero \(out(output))", duration: duration, reencodesVideo: false)
        }
        let video = hasVideo ? "{ENCODER}" : "-vn"
        return Command(arguments: "-y -i \(q(input)) -ss \(seconds(start)) -t \(seconds(duration)) \(video) \(audioArguments) -movflags +faststart \(out(output))", duration: duration, reencodesVideo: hasVideo)
    }

    static func mute(_ input: URL, output: URL) -> Command {
        Command(arguments: "-y -i \(q(input)) -map 0:v -c:v copy -an \(out(output))", duration: nil, reencodesVideo: false)
    }

    enum Orientation: String, CaseIterable, Identifiable, Hashable, Sendable {
        case clockwise, counterClockwise, upsideDown, mirror, flipVertical

        var id: String { rawValue }
        var label: String {
            switch self {
            case .clockwise: "Rotate right"
            case .counterClockwise: "Rotate left"
            case .upsideDown: "Rotate 180°"
            case .mirror: "Flip horizontal"
            case .flipVertical: "Flip vertical"
            }
        }

        var filter: String {
            switch self {
            case .clockwise: "transpose=1"
            case .counterClockwise: "transpose=2"
            case .upsideDown: "transpose=1,transpose=1"
            case .mirror: "hflip"
            case .flipVertical: "vflip"
            }
        }
    }

    static func reorient(_ input: URL, _ orientation: Orientation, hasAudio: Bool, output: URL) -> Command {
        let audio = hasAudio ? "-c:a copy" : "-an"
        return Command(arguments: "-y -i \(q(input)) -vf \"\(orientation.filter)\" {ENCODER} \(audio) -metadata:s:v rotate=0 -movflags +faststart \(out(output))", duration: nil, reencodesVideo: true)
    }

    /// `atempo` accepts 0.5…2 per instance, so chain instances for larger changes.
    static func atempoChain(_ factor: Double) -> String {
        var remaining = factor
        var parts: [String] = []
        while remaining > 2 { parts.append("atempo=2.0"); remaining /= 2 }
        while remaining < 0.5 { parts.append("atempo=0.5"); remaining /= 0.5 }
        parts.append("atempo=\(String(format: "%.4f", remaining))")
        return parts.joined(separator: ",")
    }

    static func speed(_ input: URL, factor: Double, hasVideo: Bool, hasAudio: Bool, duration: Double, output: URL) -> Command {
        let newDuration = duration / factor
        if !hasVideo {
            return Command(arguments: "-y -i \(q(input)) -filter:a \"\(atempoChain(factor))\" -vn \(audioArguments) \(out(output))", duration: newDuration, reencodesVideo: false)
        }
        let video = "[0:v]setpts=PTS/\(String(format: "%.4f", factor))[v]"
        if hasAudio {
            return Command(arguments: "-y -i \(q(input)) -filter_complex \"\(video);[0:a]\(atempoChain(factor))[a]\" -map \"[v]\" -map \"[a]\" {ENCODER} \(audioArguments) -movflags +faststart \(out(output))", duration: newDuration, reencodesVideo: true)
        }
        return Command(arguments: "-y -i \(q(input)) -filter_complex \"\(video)\" -map \"[v]\" {ENCODER} -an -movflags +faststart \(out(output))", duration: newDuration, reencodesVideo: true)
    }

    static func reverse(_ input: URL, hasVideo: Bool, hasAudio: Bool, output: URL) -> Command {
        if !hasVideo {
            return Command(arguments: "-y -i \(q(input)) -af areverse -vn \(audioArguments) \(out(output))", duration: nil, reencodesVideo: false)
        }
        let audio = hasAudio ? "-af areverse \(audioArguments)" : "-an"
        return Command(arguments: "-y -i \(q(input)) -vf reverse {ENCODER} \(audio) -movflags +faststart \(out(output))", duration: nil, reencodesVideo: true)
    }

    static func loop(_ input: URL, times: Int, duration: Double, output: URL) -> Command {
        Command(arguments: "-y -stream_loop \(max(0, times - 1)) -i \(q(input)) -map 0 -c copy \(out(output))", duration: duration * Double(times), reencodesVideo: false)
    }

    static func replaceAudio(video: URL, audio: URL, loopAudio: Bool, output: URL) -> Command {
        let loop = loopAudio ? "-stream_loop -1 " : ""
        return Command(arguments: "-y -i \(q(video)) \(loop)-i \(q(audio)) -map 0:v:0 -map 1:a:0 -c:v copy \(audioArguments) -shortest -movflags +faststart \(out(output))", duration: nil, reencodesVideo: false)
    }

    /// Joins clips by normalizing size, frame rate and audio, filling silent gaps where a clip has no audio.
    static func concatenateVideos(_ inputs: [(url: URL, probe: Probe)], output: URL) -> Command {
        let base = inputs.first?.probe.size ?? CGSize(width: 1280, height: 720)
        let width = Int(base.width) / 2 * 2
        let height = Int(base.height) / 2 * 2
        var filters: [String] = []
        var labels = ""
        for (index, input) in inputs.enumerated() {
            filters.append("[\(index):v]scale=\(width):\(height):force_original_aspect_ratio=decrease,pad=\(width):\(height):(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p[v\(index)]")
            if input.probe.hasAudio {
                filters.append("[\(index):a]aresample=44100,aformat=channel_layouts=stereo[a\(index)]")
            } else {
                filters.append("anullsrc=r=44100:cl=stereo,atrim=duration=\(seconds(input.probe.duration))[a\(index)]")
            }
            labels += "[v\(index)][a\(index)]"
        }
        filters.append("\(labels)concat=n=\(inputs.count):v=1:a=1[v][a]")
        let inputArgs = inputs.map { "-i \(q($0.url))" }.joined(separator: " ")
        let total = inputs.map(\.probe.duration).reduce(0, +)
        return Command(arguments: "-y \(inputArgs) -filter_complex \"\(filters.joined(separator: ";"))\" -map \"[v]\" -map \"[a]\" {ENCODER} \(audioArguments) -movflags +faststart \(out(output))", duration: total, reencodesVideo: true)
    }

    static func concatenateAudio(_ inputs: [URL], totalDuration: Double, output: URL) -> Command {
        let inputArgs = inputs.map { "-i \(q($0))" }.joined(separator: " ")
        let chains = inputs.indices.map { "[\($0):a]aresample=44100,aformat=channel_layouts=stereo[a\($0)]" }.joined(separator: ";")
        let labels = inputs.indices.map { "[a\($0)]" }.joined()
        return Command(arguments: "-y \(inputArgs) -filter_complex \"\(chains);\(labels)concat=n=\(inputs.count):v=0:a=1[a]\" -map \"[a]\" \(audioArguments) \(out(output))", duration: totalDuration, reencodesVideo: false)
    }

    struct AudioEdit: Hashable, Sendable {
        var volumeDB: Double = 0
        var fadeIn: Double = 0
        var fadeOut: Double = 0
        var normalize = false

        var isIdentity: Bool { volumeDB == 0 && fadeIn == 0 && fadeOut == 0 && !normalize }

        func filter(duration: Double) -> String {
            var parts: [String] = []
            if normalize { parts.append("loudnorm=I=-16:TP=-1.5:LRA=11") }
            if volumeDB != 0 { parts.append("volume=\(String(format: "%.1f", volumeDB))dB") }
            if fadeIn > 0 { parts.append("afade=t=in:st=0:d=\(String(format: "%.2f", fadeIn))") }
            if fadeOut > 0 { parts.append("afade=t=out:st=\(String(format: "%.2f", max(0, duration - fadeOut))):d=\(String(format: "%.2f", fadeOut))") }
            return parts.isEmpty ? "anull" : parts.joined(separator: ",")
        }
    }

    static func editAudio(_ input: URL, edit: AudioEdit, hasVideo: Bool, duration: Double, output: URL) -> Command {
        let video = hasVideo ? "-c:v copy" : "-vn"
        return Command(arguments: "-y -i \(q(input)) -af \"\(edit.filter(duration: duration))\" \(video) \(audioArguments) \(out(output))", duration: duration, reencodesVideo: false)
    }

    // MARK: - Frames (native: the bundled FFmpeg has no GIF or image-sequence muxers)

    /// Returns a URL AVFoundation can decode, transcoding exotic containers (MKV, WebM…) first.
    static func decodableURL(_ input: URL) async throws -> URL {
        let tracks = (try? await AVURLAsset(url: input).loadTracks(withMediaType: .video)) ?? []
        if !tracks.isEmpty { return input }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("decode-\(UUID().uuidString).mp4")
        let command = Command(arguments: "-y -i \(q(input)) -an {ENCODER} \(out(output))", duration: nil, reencodesVideo: true)
        try await run(command, probe: nil)
        return output
    }

    static func frames(_ input: URL, times: [Double], maxSide: Int) async throws -> [CGImage] {
        let url = try await decodableURL(input)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        let tolerance = CMTime(seconds: 0.02, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var images: [CGImage] = []
        for time in times {
            try Task.checkCancellation()
            if let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image {
                images.append(image)
            }
        }
        guard !images.isEmpty else { throw ConversionError.engineFailed("No frames could be decoded from this video.") }
        return images
    }

    static func makeGIF(_ input: URL, start: Double, duration: Double, fps: Int, width: Int) async throws -> Data {
        let count = max(1, Int((duration * Double(fps)).rounded()))
        let times = (0 ..< count).map { start + Double($0) / Double(fps) }
        let frames = try await frames(input, times: times, maxSide: width)
        let sized = frames.map { frame -> CGImage in
            guard frame.width != width else { return frame }
            let height = Int((Double(frame.height) * Double(width) / Double(frame.width)).rounded())
            return ImageToolkit.resize(frame, to: CGSize(width: width, height: height)) ?? frame
        }
        return try ImageToolkit.animatedGIF(sized, frameDelay: 1 / Double(fps), maxSide: max(width, 1))
    }

    static func extractFrames(_ input: URL, everySeconds: Double, duration: Double, maxSide: Int = 4_096) async throws -> [CGImage] {
        let step = max(0.04, everySeconds)
        let times = stride(from: 0, to: max(duration, step / 2), by: step).map { $0 }
        return try await frames(input, times: Array(times.prefix(600)), maxSide: maxSide)
    }

    // MARK: - Execution

    /// Runs a command, retrying with the software encoder if the hardware encoder is unavailable.
    static func run(
        _ command: Command,
        probe: Probe?,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        let bitrate = probe.map(videoBitrate) ?? 4_000
        let runner = FFmpegCommandRunner()
        guard command.reencodesVideo else {
            try await runner.run(command.arguments, duration: command.duration, progress: progress)
            return
        }
        do {
            try await runner.run(command.resolved(encoder: .hardwareH264, bitrateKbps: bitrate), duration: command.duration, progress: progress)
        } catch ConversionError.cancelled {
            throw ConversionError.cancelled
        } catch {
            try await runner.run(command.resolved(encoder: .mpeg4, bitrateKbps: bitrate), duration: command.duration, progress: progress)
        }
    }

    /// Ensures an output exists and isn't empty after FFmpeg reports success.
    static func verifyOutput(_ url: URL) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size > 0 else { throw ConversionError.engineFailed("FFmpeg produced an empty file.") }
    }
}
