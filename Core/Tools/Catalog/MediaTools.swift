import Foundation
import UIKit

extension ToolCatalog {
    static let videoInputs: Set<FileFormat> = [.mp4, .mov, .m4v, .mkv, .webm, .avi]
    static let audioInputs: Set<FileFormat> = [.mp3, .m4a, .wav, .aac, .flac, .ogg, .opus]

    /// Stream-copy operations keep the source container when the bundled FFmpeg can write it.
    static func videoExtension(for input: ToolInputFile, copying: Bool) -> String {
        let ext = input.url.pathExtension.lowercased()
        if copying, ["mp4", "mov", "m4v", "mkv"].contains(ext) { return ext }
        return ext == "mov" ? "mov" : "mp4"
    }

    @MainActor
    static func runMedia(_ context: ToolContext, suffix: String, ext: (ToolInputFile, MediaToolkit.Probe) -> String, build: (ToolInputFile, MediaToolkit.Probe, URL) throws -> MediaToolkit.Command) async throws -> ToolOutput {
        var urls: [URL] = []
        for (index, input) in context.inputs.enumerated() {
            let probe = try await MediaToolkit.probe(input.url)
            let url = context.outputURL("\(input.baseName)-\(suffix)", ext(input, probe))
            let command = try build(input, probe, url)
            let count = Double(context.inputs.count)
            let progress = context.progress
            try await MediaToolkit.run(command, probe: probe) { fraction in
                progress.report((Double(index) + fraction) / count)
            }
            try MediaToolkit.verifyOutput(url)
            urls.append(url)
        }
        let before = context.inputs.map(\.byteCount).reduce(0, +)
        let after = urls.compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int64 }.reduce(0, +)
        return ToolOutput(files: urls, summary: "\(before.formattedBytes) → \(after.formattedBytes)")
    }

    static func mediaConverter(_ id: ToolID, _ title: String, summary: String, symbol: String, category: ToolCategory, inputs: Set<FileFormat>, keywords: [String], featured: Bool = false) -> ToolDefinition {
        ToolDefinition(
            id: id, title: title, summary: summary, symbol: symbol, category: category,
            input: .one(inputs, noun: category == .audio ? "audio file" : (category == .images ? "image" : "video")),
            keywords: keywords, isFeatured: featured, opensMediaConverter: true, actionTitle: "Continue"
        ) { _ in
            throw DocumentError.invalidOption("This tool opens the converter screen.")
        }
    }

    static let videoTools: [ToolDefinition] = [
        mediaConverter("video.compress", "Compress Video", summary: "Hit a target size for messages and email", symbol: "arrow.down.right.and.arrow.up.left", category: .video, inputs: videoInputs, keywords: ["reduce", "shrink", "smaller", "discord", "whatsapp", "8mb", "25mb"], featured: true),
        mediaConverter("video.convert", "Convert Video", summary: "MP4, MOV and HEVC from almost anything", symbol: "arrow.triangle.2.circlepath", category: .video, inputs: videoInputs, keywords: ["mov to mp4", "mkv to mp4", "webm to mp4", "avi to mp4", "mp4 to mov", "hevc", "h264"]),
        mediaConverter("video.extractaudio", "Extract Audio", summary: "Save a video's soundtrack as M4A, WAV or AAC", symbol: "waveform.badge.plus", category: .video, inputs: videoInputs, keywords: ["mp4 to mp3", "video to audio", "mov to mp3", "mp4 to wav", "soundtrack"]),

        ToolDefinition(
            id: "video.trim", title: "Trim Video", summary: "Cut the start and end of a clip",
            symbol: "timeline.selection", category: .video, input: .one(videoInputs, noun: "video"),
            options: [.toggle("precise", "Frame-accurate cut", default: false, footnote: "Off is instant and lossless but snaps to the nearest keyframe. On re-encodes for exact cuts.")],
            editor: .mediaRange, keywords: ["cut", "clip", "shorten", "crop length"], isFeatured: true, actionTitle: "Trim"
        ) { context in
            let precise = context.options.bool("precise")
            return try await runMedia(context, suffix: "trimmed", ext: { input, _ in videoExtension(for: input, copying: !precise) }) { input, probe, url in
                let range = context.editor.range ?? (0, probe.duration)
                guard range.end - range.start > 0.05 else { throw DocumentError.invalidOption("Choose a longer range.") }
                return MediaToolkit.trim(input.url, start: range.start, end: range.end, precise: precise || !["mp4", "mov", "m4v", "mkv"].contains(input.url.pathExtension.lowercased()), hasVideo: true, output: url)
            }
        },

        ToolDefinition(
            id: "video.gif", title: "Video to GIF", summary: "Turn a moment into a shareable GIF",
            symbol: "sparkles.rectangle.stack", category: .video, input: .one(videoInputs, noun: "video"),
            options: [
                .choice("fps", "Frame rate", [ToolChoice("8", "8 fps"), ToolChoice("12", "12 fps"), ToolChoice("15", "15 fps"), ToolChoice("24", "24 fps")], default: "12", segmented: true),
                .choice("width", "Width", [ToolChoice("320", "320"), ToolChoice("480", "480"), ToolChoice("640", "640"), ToolChoice("800", "800")], default: "480", segmented: true)
            ],
            editor: .mediaRange, keywords: ["mp4 to gif", "mov to gif", "animated", "convert to gif"], isFeatured: true, actionTitle: "Make GIF"
        ) { context in
            let input = try context.first
            let probe = try await MediaToolkit.probe(input.url)
            var range = context.editor.range ?? (0, min(probe.duration, 5))
            if range.end - range.start > 30 { range.end = range.start + 30 }
            let data = try await MediaToolkit.makeGIF(input.url, start: range.start, duration: range.end - range.start, fps: context.options.int("fps"), width: context.options.int("width"))
            return ToolOutput(files: [try ToolHelpers.write(data, input.baseName, "gif", context)], summary: Int64(data.count).formattedBytes)
        },

        ToolDefinition(
            id: "video.mute", title: "Mute Video", summary: "Remove the audio track instantly",
            symbol: "speaker.slash", category: .video, input: .many(videoInputs, noun: "videos"),
            keywords: ["remove audio", "silent", "no sound"], actionTitle: "Mute"
        ) { context in
            try await runMedia(context, suffix: "muted", ext: { input, _ in videoExtension(for: input, copying: true) }) { input, _, url in
                MediaToolkit.mute(input.url, output: url)
            }
        },

        ToolDefinition(
            id: "video.rotate", title: "Rotate & Flip Video", summary: "Fix sideways or mirrored footage",
            symbol: "rotate.right", category: .video, input: .one(videoInputs, noun: "video"),
            options: [.choice("orientation", "Change", MediaToolkit.Orientation.allCases.map { ToolChoice($0.rawValue, $0.label) })],
            keywords: ["turn", "sideways", "mirror", "flip"], actionTitle: "Apply"
        ) { context in
            let orientation = context.options.choice("orientation", as: MediaToolkit.Orientation.self, default: .clockwise)
            return try await runMedia(context, suffix: "rotated", ext: { input, _ in videoExtension(for: input, copying: false) }) { input, probe, url in
                MediaToolkit.reorient(input.url, orientation, hasAudio: probe.hasAudio, output: url)
            }
        },

        ToolDefinition(
            id: "video.speed", title: "Change Speed", summary: "Slow motion or time-lapse, pitch preserved",
            symbol: "gauge.with.dots.needle.67percent", category: .video, input: .one(videoInputs.union(audioInputs), noun: "video or audio"),
            options: [.choice("factor", "Speed", [ToolChoice("0.25", "0.25×"), ToolChoice("0.5", "0.5×"), ToolChoice("0.75", "0.75×"), ToolChoice("1.25", "1.25×"), ToolChoice("1.5", "1.5×"), ToolChoice("2", "2×"), ToolChoice("4", "4×")], default: "2")],
            keywords: ["slow motion", "fast forward", "timelapse", "speed up", "slow down"], actionTitle: "Apply"
        ) { context in
            let factor = context.options.double("factor")
            return try await runMedia(context, suffix: "\(context.options.string("factor"))x", ext: { input, probe in probe.hasVideo ? videoExtension(for: input, copying: false) : "m4a" }) { input, probe, url in
                MediaToolkit.speed(input.url, factor: factor, hasVideo: probe.hasVideo, hasAudio: probe.hasAudio, duration: probe.duration, output: url)
            }
        },

        ToolDefinition(
            id: "video.reverse", title: "Reverse Video", summary: "Play a clip backwards",
            symbol: "backward", category: .video, input: .one(videoInputs.union(audioInputs), noun: "video or audio"),
            keywords: ["backwards", "rewind"], actionTitle: "Reverse"
        ) { context in
            try await runMedia(context, suffix: "reversed", ext: { input, probe in probe.hasVideo ? videoExtension(for: input, copying: false) : "m4a" }) { input, probe, url in
                guard probe.duration <= 120 else { throw DocumentError.invalidOption("Reversing is limited to clips under 2 minutes. Trim it first.") }
                return MediaToolkit.reverse(input.url, hasVideo: probe.hasVideo, hasAudio: probe.hasAudio, output: url)
            }
        },

        ToolDefinition(
            id: "video.loop", title: "Loop Video", summary: "Repeat a clip several times",
            symbol: "repeat", category: .video, input: .one(videoInputs, noun: "video"),
            options: [.stepper("times", "Play", range: 2 ... 20, default: 3, suffix: " times")],
            keywords: ["repeat", "boomerang"], actionTitle: "Loop"
        ) { context in
            let times = context.options.int("times")
            return try await runMedia(context, suffix: "loop", ext: { input, _ in videoExtension(for: input, copying: true) }) { input, probe, url in
                MediaToolkit.loop(input.url, times: times, duration: probe.duration, output: url)
            }
        },

        ToolDefinition(
            id: "video.merge", title: "Merge Videos", summary: "Join clips into one video",
            symbol: "film.stack", category: .video, input: .many(videoInputs, noun: "videos", min: 2, max: 20),
            keywords: ["join", "combine", "concatenate", "stitch"], actionTitle: "Merge"
        ) { context in
            var inputs: [(url: URL, probe: MediaToolkit.Probe)] = []
            for input in context.inputs { inputs.append((input.url, try await MediaToolkit.probe(input.url))) }
            let url = context.outputURL("Merged", "mp4")
            let progress = context.progress
            try await MediaToolkit.run(MediaToolkit.concatenateVideos(inputs, output: url), probe: inputs.first?.probe) { progress.report($0) }
            try MediaToolkit.verifyOutput(url)
            return ToolOutput(files: [url], summary: "\(inputs.count) clips · \(MetadataFormatter.durationText(inputs.map(\.probe.duration).reduce(0, +)))")
        },

        ToolDefinition(
            id: "video.addaudio", title: "Add Music to Video", summary: "Replace a video's soundtrack",
            symbol: "music.note.tv", category: .video, input: .many(videoInputs.union(audioInputs), noun: "one video and one audio file", min: 2, max: 2),
            options: [.toggle("loop", "Loop audio to fill the video", default: true)],
            keywords: ["soundtrack", "background music", "replace audio", "dub"], actionTitle: "Combine"
        ) { context in
            guard let video = context.inputs.first(where: { $0.format.family == .video }),
                  let audio = context.inputs.first(where: { $0.format.family == .audio }) else {
                throw DocumentError.invalidOption("Add one video and one audio file.")
            }
            let url = context.outputURL("\(video.baseName)-with-audio", "mp4")
            try await MediaToolkit.run(MediaToolkit.replaceAudio(video: video.url, audio: audio.url, loopAudio: context.options.bool("loop"), output: url), probe: nil)
            try MediaToolkit.verifyOutput(url)
            return ToolOutput(files: [url])
        },

        ToolDefinition(
            id: "video.frames", title: "Video to Images", summary: "Grab frames at a regular interval",
            symbol: "photo.on.rectangle.angled", category: .video, input: .one(videoInputs, noun: "video"),
            options: [
                .choice("every", "One frame every", [ToolChoice("0.5", "½ s"), ToolChoice("1", "1 s"), ToolChoice("2", "2 s"), ToolChoice("5", "5 s"), ToolChoice("10", "10 s")], default: "1", segmented: true),
                .choice("saveAs", "Save as", [ToolChoice("jpeg", "JPEG"), ToolChoice("png", "PNG"), ToolChoice("heic", "HEIC")], segmented: true)
            ],
            keywords: ["screenshots", "stills", "thumbnails", "extract frames"], actionTitle: "Extract"
        ) { context in
            let input = try context.first
            let probe = try await MediaToolkit.probe(input.url)
            let frames = try await MediaToolkit.extractFrames(input.url, everySeconds: context.options.double("every"), duration: probe.duration)
            let format = ImageToolkit.OutputFormat(rawValue: context.options.string("saveAs")) ?? .jpeg
            let urls = try frames.enumerated().map { index, frame in
                try ToolHelpers.write(try ImageToolkit.encode(frame, as: format, quality: 0.9), "\(input.baseName)-\(String(format: "%03d", index + 1))", format.fileExtension, context)
            }
            return ToolOutput(files: urls, summary: "\(urls.count) frames")
        }
    ]

    static let audioTools: [ToolDefinition] = [
        mediaConverter("audio.convert", "Convert Audio", summary: "M4A, WAV, AAC and more, with bitrate control", symbol: "arrow.triangle.2.circlepath", category: .audio, inputs: audioInputs, keywords: ["mp3 to m4a", "wav to m4a", "flac", "ogg", "opus", "m4a to wav"], featured: false),

        ToolDefinition(
            id: "audio.trim", title: "Trim Audio", summary: "Cut songs, voice memos and podcasts",
            symbol: "timeline.selection", category: .audio, input: .one(audioInputs, noun: "audio file"),
            editor: .mediaRange, keywords: ["cut", "ringtone", "clip", "shorten"], isFeatured: false, actionTitle: "Trim"
        ) { context in
            try await runMedia(context, suffix: "trimmed", ext: { _, _ in "m4a" }) { input, probe, url in
                let range = context.editor.range ?? (0, probe.duration)
                return MediaToolkit.trim(input.url, start: range.start, end: range.end, precise: true, hasVideo: false, output: url)
            }
        },

        ToolDefinition(
            id: "audio.adjust", title: "Volume & Fades", summary: "Boost, normalize and fade in or out",
            symbol: "speaker.wave.3", category: .audio, input: .many(audioInputs.union(videoInputs), noun: "audio or video"),
            options: [
                .slider("volume", "Volume", range: -20 ... 20, step: 0.5, default: 0, format: { String(format: "%+.1f dB", $0) }),
                .toggle("normalize", "Normalize loudness", footnote: "Evens out levels to a broadcast-friendly −16 LUFS."),
                .slider("fadeIn", "Fade in", range: 0 ... 10, step: 0.5, default: 0, section: "Fades", format: { String(format: "%.1f s", $0) }),
                .slider("fadeOut", "Fade out", range: 0 ... 10, step: 0.5, default: 0, section: "Fades", format: { String(format: "%.1f s", $0) })
            ],
            keywords: ["louder", "quieter", "boost", "normalize", "fade in", "fade out", "gain"], actionTitle: "Apply"
        ) { context in
            let edit = MediaToolkit.AudioEdit(volumeDB: context.options.double("volume"), fadeIn: context.options.double("fadeIn"), fadeOut: context.options.double("fadeOut"), normalize: context.options.bool("normalize"))
            guard !edit.isIdentity else { throw DocumentError.invalidOption("Change the volume, add a fade or turn on normalize.") }
            return try await runMedia(context, suffix: "adjusted", ext: { input, probe in probe.hasVideo ? videoExtension(for: input, copying: true) : "m4a" }) { input, probe, url in
                MediaToolkit.editAudio(input.url, edit: edit, hasVideo: probe.hasVideo, duration: probe.duration, output: url)
            }
        },

        ToolDefinition(
            id: "audio.merge", title: "Join Audio", summary: "Combine tracks back to back",
            symbol: "music.note.list", category: .audio, input: .many(audioInputs, noun: "audio files", min: 2, max: 30),
            keywords: ["merge", "combine", "concatenate", "mix"], actionTitle: "Join"
        ) { context in
            var duration = 0.0
            for input in context.inputs { duration += try await MediaToolkit.probe(input.url).duration }
            let url = context.outputURL("Joined", "m4a")
            let progress = context.progress
            try await MediaToolkit.run(MediaToolkit.concatenateAudio(context.inputs.map(\.url), totalDuration: duration, output: url), probe: nil) { progress.report($0) }
            try MediaToolkit.verifyOutput(url)
            return ToolOutput(files: [url], summary: MetadataFormatter.durationText(duration))
        }
    ]
}
