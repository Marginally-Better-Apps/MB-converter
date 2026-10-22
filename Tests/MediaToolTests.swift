import AVFoundation
import Foundation
import Testing
@testable import Converter

/// Synthesizes clips with FFmpeg's built-in sources so tests need no binary fixtures.
enum MediaFixtures {
    static func video(seconds: Double = 2, withAudio: Bool = true, size: String = "320x240") async throws -> URL {
        let url = TestSupport.tempURL("mp4")
        let sources = withAudio
            ? "testsrc=size=\(size):rate=15:duration=\(seconds)[v];sine=frequency=440:sample_rate=44100:duration=\(seconds)[a]"
            : "testsrc=size=\(size):rate=15:duration=\(seconds)[v]"
        let maps = withAudio ? "-map \"[v]\" -map \"[a]\" -c:a aac" : "-map \"[v]\""
        try await FFmpegCommandRunner().run("-y -filter_complex \"\(sources)\" \(maps) -c:v mpeg4 -q:v 4 -pix_fmt yuv420p \(MediaToolkit.out(url))", duration: seconds, progress: { _ in })
        return url
    }

    static func audio(seconds: Double = 2, frequency: Int = 440) async throws -> URL {
        let url = TestSupport.tempURL("m4a")
        try await FFmpegCommandRunner().run("-y -filter_complex \"sine=frequency=\(frequency):sample_rate=44100:duration=\(seconds)[a]\" -map \"[a]\" -c:a aac \(MediaToolkit.out(url))", duration: seconds, progress: { _ in })
        return url
    }
}

struct MediaCommandTests {
    let input = URL(fileURLWithPath: "/tmp/in put's.mp4")
    let output = URL(fileURLWithPath: "/tmp/out.mp4")

    @Test func quotesPathsSafely() {
        let command = MediaToolkit.mute(input, output: output)
        #expect(command.arguments.contains("'/tmp/in put'\\''s.mp4'"))
        #expect(command.arguments.hasSuffix("-f mp4 '/tmp/out.mp4'"))
    }

    @Test func chainsAtempoOutsideSupportedRange() {
        #expect(MediaToolkit.atempoChain(1.5) == "atempo=1.5000")
        #expect(MediaToolkit.atempoChain(4) == "atempo=2.0,atempo=2.0000")
        #expect(MediaToolkit.atempoChain(0.25) == "atempo=0.5,atempo=0.5000")
    }

    @Test func fastTrimStreamCopies() {
        let command = MediaToolkit.trim(input, start: 1, end: 3.5, precise: false, hasVideo: true, output: output)
        #expect(command.arguments.contains("-c copy"))
        #expect(command.duration == 2.5)
        #expect(!command.reencodesVideo)
    }

    @Test func encoderPlaceholderResolves() {
        let command = MediaToolkit.reverse(input, hasVideo: true, hasAudio: false, output: output)
        #expect(command.resolved(encoder: .mpeg4, bitrateKbps: 2000).contains("-c:v mpeg4"))
        #expect(command.resolved(encoder: .hardwareH264, bitrateKbps: 2000).contains("h264_videotoolbox -b:v 2000k"))
    }

    @Test func audioEditFilters() {
        var edit = MediaToolkit.AudioEdit()
        #expect(edit.filter(duration: 10) == "anull")
        edit.volumeDB = -3
        edit.fadeOut = 2
        #expect(edit.filter(duration: 10) == "volume=-3.0dB,afade=t=out:st=8.00:d=2.00")
    }
}

@Suite(.serialized)
struct MediaToolRunTests {
    @Test func trimsVideo() async throws {
        let source = try await MediaFixtures.video(seconds: 3)
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.trim(source, start: 0.5, end: 1.5, precise: true, hasVideo: true, output: output), probe: nil)
        let probe = try await MediaToolkit.probe(output)
        #expect(abs(probe.duration - 1.0) < 0.3)
        #expect(probe.hasAudio)
    }

    @Test func mutesVideo() async throws {
        let source = try await MediaFixtures.video()
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.mute(source, output: output), probe: nil)
        let probe = try await MediaToolkit.probe(output)
        #expect(probe.hasVideo && !probe.hasAudio)
    }

    @Test func makesGIF() async throws {
        let source = try await MediaFixtures.video(seconds: 2)
        let data = try await MediaToolkit.makeGIF(source, start: 0, duration: 1, fps: 10, width: 160)
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(image) >= 8)
        #expect((CGImageSourceCreateImageAtIndex(image, 0, nil)?.width) == 160)
    }

    @Test func rotatesVideo() async throws {
        let source = try await MediaFixtures.video()
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.reorient(source, .clockwise, hasAudio: true, output: output), probe: try await MediaToolkit.probe(source))
        let size = try #require(try await MediaToolkit.probe(output).size)
        #expect(size.width == 240 && size.height == 320)
    }

    @Test func changesSpeed() async throws {
        let source = try await MediaFixtures.video(seconds: 2)
        let probe = try await MediaToolkit.probe(source)
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.speed(source, factor: 2, hasVideo: true, hasAudio: true, duration: probe.duration, output: output), probe: probe)
        #expect(abs(try await MediaToolkit.probe(output).duration - 1.0) < 0.3)
    }

    @Test func reversesAndLoops() async throws {
        let source = try await MediaFixtures.video(seconds: 1)
        let reversed = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.reverse(source, hasVideo: true, hasAudio: true, output: reversed), probe: nil)
        try MediaToolkit.verifyOutput(reversed)
        let looped = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.loop(source, times: 3, duration: 1, output: looped), probe: nil)
        #expect(abs(try await MediaToolkit.probe(looped).duration - 3) < 0.4)
    }

    @Test func mergesClipsWithAndWithoutAudio() async throws {
        let first = try await MediaFixtures.video(seconds: 1, withAudio: true)
        let second = try await MediaFixtures.video(seconds: 1, withAudio: false, size: "160x120")
        let inputs = [(first, try await MediaToolkit.probe(first)), (second, try await MediaToolkit.probe(second))]
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.concatenateVideos(inputs.map { (url: $0.0, probe: $0.1) }, output: output), probe: inputs[0].1)
        let probe = try await MediaToolkit.probe(output)
        #expect(abs(probe.duration - 2) < 0.4)
        #expect(probe.size == CGSize(width: 320, height: 240))
        #expect(probe.hasAudio)
    }

    @Test func extractsFrames() async throws {
        let source = try await MediaFixtures.video(seconds: 2)
        let frames = try await MediaToolkit.extractFrames(source, everySeconds: 0.5, duration: 2)
        #expect(frames.count == 4)
        #expect(frames[0].width == 320)
    }

    @Test func editsAndJoinsAudio() async throws {
        let first = try await MediaFixtures.audio(seconds: 1)
        let second = try await MediaFixtures.audio(seconds: 1, frequency: 660)
        let joined = TestSupport.tempURL("m4a")
        try await MediaToolkit.run(MediaToolkit.concatenateAudio([first, second], totalDuration: 2, output: joined), probe: nil)
        #expect(abs(try await MediaToolkit.probe(joined).duration - 2) < 0.3)
        let faded = TestSupport.tempURL("m4a")
        let edit = MediaToolkit.AudioEdit(volumeDB: -6, fadeIn: 0.3, fadeOut: 0.3, normalize: false)
        try await MediaToolkit.run(MediaToolkit.editAudio(joined, edit: edit, hasVideo: false, duration: 2, output: faded), probe: nil)
        try MediaToolkit.verifyOutput(faded)
    }

    @Test func replacesSoundtrack() async throws {
        let video = try await MediaFixtures.video(seconds: 2, withAudio: false)
        let audio = try await MediaFixtures.audio(seconds: 1)
        let output = TestSupport.tempURL("mp4")
        try await MediaToolkit.run(MediaToolkit.replaceAudio(video: video, audio: audio, loopAudio: true, output: output), probe: nil)
        let probe = try await MediaToolkit.probe(output)
        #expect(probe.hasAudio && probe.hasVideo)
    }
}
