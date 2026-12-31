import CoreGraphics
import Photos
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Converter

/// Names, sizes and settings as people see them between importing a file and sharing the result.
@MainActor
final class ImportAndOutputTests: XCTestCase {
    private func video(name: String = "Beach Trip.mp4", bytes: Int64 = 20_000_000,
                       original: OriginalFileInfo? = nil) -> MediaFile {
        MediaFile(url: URL(fileURLWithPath: "/tmp/\(name)"), originalFilename: name, category: .video,
                  sizeOnDisk: bytes, dimensions: CGSize(width: 1920, height: 1080), duration: 12, fps: 30,
                  bitrate: 12_000_000, audioBitrate: 128_000, videoCodec: "avc1", audioCodec: "mp4a",
                  containerFormat: "mp4", original: original)
    }

    private func result(_ format: OutputFormat = .mp4_h264, bytes: Int64 = 5_000_000) -> ConversionResult {
        ConversionResult(id: UUID(), url: URL(fileURLWithPath: "/tmp/\(UUID()).\(format.fileExtension)"),
                         outputFormat: format, sizeOnDisk: bytes, dimensions: nil, duration: nil, fps: nil,
                         bitrate: nil, audioBitrate: nil, videoCodec: nil, audioCodec: nil)
    }

    // MARK: Cropping

    func testCropShapesFillTheFrameAndTurnWithIt() {
        let source = CGSize(width: 1920, height: 1080)
        let full = CropRegion.fullFrame(source: source)!
        for aspect in CropAspect.allCases {
            guard let ratio = aspect.ratio(for: source) else { continue }
            let crop = full.reshaped(to: ratio, in: source)
            XCTAssertEqual(crop.width / crop.height, ratio, accuracy: 0.002, aspect.label)
            XCTAssertTrue(crop.width == 1920 || crop.height == 1080, "\(aspect.label) should be as large as possible")
            XCTAssertEqual(crop.x * 2 + crop.width, 1920, accuracy: 1, "\(aspect.label) should stay centered")
            XCTAssertEqual(CropAspect.matching(crop, in: source), aspect == .landscape16x9 ? .original : aspect)
            // Turning the photo turns the shape, so the crop still matches its preset.
            let turned = crop.rotatedClockwise(in: source)
            XCTAssertEqual(turned.width / turned.height, aspect.rotated.ratio(for: CGSize(width: 1080, height: 1920))!,
                           accuracy: 0.002)
            XCTAssertEqual(aspect.rotated.rotated, aspect)
        }
        XCTAssertEqual(CropAspect.matching(nil, in: source), .freeform)
        XCTAssertEqual(CropAspect.matching(CropRegion(x: 0, y: 0, width: 700, height: 300), in: source), .freeform)
        // A crop near an edge moves only as far as it must.
        let corner = CropRegion(x: 1720, y: 0, width: 200, height: 200).reshaped(to: 1, in: source)
        XCTAssertEqual(corner, CropRegion(x: 840, y: 0, width: 1080, height: 1080))
    }

    func testLockedCropKeepsItsShapeInsideTheMedia() {
        let source = CGSize(width: 1000, height: 600)
        for (anchorX, anchorY) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1), (0.5, 0), (0.5, 1), (0, 0.5), (1, 0.5)] {
            for ratio in [1.0, 0.5625, 16.0 / 9] {
                for size in [4.0, 150, 590] {
                    let dragged = CropRegion(x: 205, y: 5, width: size, height: size)
                    let crop = dragged.constrained(to: ratio, anchorX: anchorX, anchorY: anchorY, in: source, minimumSize: 8)
                    XCTAssertEqual(crop.width / crop.height, ratio, accuracy: 0.0001)
                    XCTAssertGreaterThanOrEqual(min(crop.x, crop.y), -0.0001)
                    XCTAssertLessThanOrEqual(crop.x + crop.width, 1000.0001)
                    XCTAssertLessThanOrEqual(crop.y + crop.height, 600.0001)
                    // The side opposite the handle must not drift under the finger.
                    XCTAssertEqual(crop.x + crop.width * anchorX, 205 + size * anchorX, accuracy: 0.0001)
                    XCTAssertEqual(crop.y + crop.height * anchorY, 5 + size * anchorY, accuracy: 0.0001)
                }
            }
        }
    }

    func testRoundingACropNeverLeavesTheMedia() {
        let crop = CropRegion(x: 50.5, y: 10.5, width: 49.5, height: 89.5).clamped(to: CGSize(width: 100, height: 100))!
        XCTAssertLessThanOrEqual(crop.x + crop.width, 100)
        XCTAssertLessThanOrEqual(crop.y + crop.height, 100)
    }

    // MARK: Size presets

    func testDestinationsAreOfferedOnlyWhenTheFileIsTooBigForThem() {
        func destinations(_ bytes: Int64, _ format: OutputFormat = .mp4_h264) -> [SizeDestination] {
            let model = OutputConfigViewModel(input: video(bytes: bytes))
            model.selectedFormat = format
            return model.targetSizeDestinations
        }
        XCTAssertEqual(destinations(10_000_000), [], "Already fits everywhere")
        XCTAssertEqual(destinations(18_000_000), [.email])
        XCTAssertEqual(destinations(100_000_000), [.email, .discord, .whatsApp])
        XCTAssertEqual(destinations(100_000_000, .wav), [], "Lossless audio has no size target")

        let model = OutputConfigViewModel(input: video(bytes: 100_000_000))
        model.applyTargetSize(megabytes: SizeDestination.email.megabytes)
        XCTAssertEqual(Double(model.targetSizeBytes), 14_000_000, accuracy: 1)
        // Encoded as base64 with line breaks, the attachment still fits a 20 MB message.
        XCTAssertLessThan(Double(SizeDestination.email.megabytes) * 4 / 3 * 78 / 76, 20)
    }

    func testDestinationSizeIsExactAndOfferedOnlyOnce() {
        let model = OutputConfigViewModel(input: video(bytes: 20_001_000))
        XCTAssertTrue(model.targetSizeDestinations.contains(.discord))
        XCTAssertFalse(model.suggestedTargetSizesMB.contains(20))
        model.applyTargetSize(megabytes: 20)
        XCTAssertEqual(model.makeConfig().targetSizeBytes, 20_000_000)
        XCTAssertFalse(model.makeConfig().prefersRemuxWhenPossible)
        XCTAssertFalse(model.shouldShowRemuxBadgeOnTargetSize)
    }

    func testAudioPresetAtTheSliderMaximumStillHasALimit() {
        let clip = MediaFile(url: URL(fileURLWithPath: "/tmp/Clip.wav"), originalFilename: "Clip.wav",
                             category: .audio, sizeOnDisk: 4_400_000, duration: 1_000_000 / 40_800.0,
                             bitrate: 1_411_200, audioCodec: "lpcm", containerFormat: "wav")
        let model = OutputConfigViewModel(input: clip)
        model.selectedFormat = .mp3
        XCTAssertEqual(model.targetSizeSliderReferenceBytes, 1_000_000)
        XCTAssertTrue(model.makeConfig().prefersRemuxWhenPossible)
        model.applyTargetSize(megabytes: 1)
        XCTAssertEqual(model.makeConfig().targetSizeBytes, 1_000_000)
        XCTAssertFalse(model.makeConfig().prefersRemuxWhenPossible)
        model.targetFraction = 1
        XCTAssertTrue(model.makeConfig().prefersRemuxWhenPossible)
    }

    func testMissedLimitIsVisibleEvenWhenSizesRoundToTheSameText() {
        for format in [OutputFormat.mp3, .mp4_h264, .jpg, .gif] {
            var config = ConversionConfig(outputFormat: format, targetSizeBytes: 1_000_000)
            func note(_ bytes: Int64) -> String? {
                ResultViewModel(input: video(), config: config, result: result(format, bytes: bytes)).missedTargetNote
            }
            XCTAssertNil(note(1_000_000))
            XCTAssertTrue(note(1_000_001)?.contains("1 byte") == true)
            XCTAssertNotNil(note(1_001_004))
            config.prefersRemuxWhenPossible = true
            XCTAssertNil(note(1_100_000))
        }
    }

    func testM4AStreamCopyUsesOnlySupportedCodecs() {
        for codec in ["lpcm", "sowt", "twos", "pcm_s16le", "alac", "mp4a", "aac"] {
            let input = MediaFile(url: URL(fileURLWithPath: "/tmp/Clip.wav"), originalFilename: "Clip.wav",
                                  category: .audio, sizeOnDisk: 8_996_478, duration: 51, bitrate: 1_411_200,
                                  audioCodec: codec, containerFormat: "wav")
            let model = OutputConfigViewModel(input: input)
            model.selectedFormat = .m4a
            let compatible = ["alac", "mp4a", "aac"].contains(codec)
            XCTAssertEqual(model.shouldShowRemuxBadgeOnTargetSize, compatible, codec)
            XCTAssertEqual(model.makeConfig().canAttemptStreamCopy(from: input), compatible, codec)
            if !compatible { XCTAssertTrue(model.estimatedLabel.contains("AAC (lossy)")) }
            model.targetFraction = 0.5
            XCTAssertFalse(model.shouldShowRemuxBadgeOnTargetSize)
        }
    }

    func testMirrorAndHDRDisableIncompatibleVideoStreamCopy() {
        let model = OutputConfigViewModel(input: video())
        XCTAssertTrue(model.shouldShowRemuxBadgeOnTargetSize)
        model.isMirrored = true
        XCTAssertFalse(model.shouldShowRemuxBadgeOnTargetSize)
        let hdr = MediaFile(url: model.input.url, originalFilename: "HDR.mp4", category: .video,
                            sizeOnDisk: 20_000_000, dimensions: model.input.dimensions, duration: 12, fps: 30,
                            videoCodec: "avc1", videoColor: VideoColorInfo(transfer: "smpte2084"),
                            audioCodec: "mp4a", containerFormat: "mp4")
        let hdrModel = OutputConfigViewModel(input: hdr)
        hdrModel.selectedFormat = .mp4_h264
        XCTAssertFalse(hdrModel.shouldShowRemuxBadgeOnTargetSize)
        XCTAssertFalse(hdrModel.makeConfig().canAttemptStreamCopy(from: hdr))
    }

    // MARK: GIF

    func testGIFStartsAtASendableSizeAndLeavesTheVideoTargetAlone() throws {
        let model = OutputConfigViewModel(input: video())
        XCTAssertTrue(model.formats.contains(.gif))
        model.targetFraction = 0.5
        model.selectedFormat = .gif
        XCTAssertEqual(Double(model.targetSizeBytes), 10_000_000, accuracy: 1)
        XCTAssertTrue(model.isAutoTargetMode)
        XCTAssertFalse(model.shouldShowVideoOutputAudio)
        XCTAssertEqual(model.suggestedTargetSizesMB, [8, 10])
        XCTAssertEqual(model.targetSizeDestinations, [.email, .discord])
        XCTAssertFalse(model.resolutionOptions.contains { $0.id == "original" }, "1080p is past the GIF limit")
        XCTAssertTrue(model.resolutionOptions.contains { $0.id == model.selectedResolutionID })
        XCTAssertTrue(model.fpsOptions.contains { $0.value == model.selectedFPS })
        XCTAssertEqual(model.makeConfig().targetSizeBytes, model.targetSizeBytes)

        model.selectedFormat = .mp4_h264
        XCTAssertEqual(model.targetFraction, 0.5)
        XCTAssertNil(model.selectedFPS)
    }

    func testManualGIFKeepsItsSettingsAndHasNoLimitUntilOneIsChosen() throws {
        let model = OutputConfigViewModel(input: video())
        model.operationMode = .manual
        model.selectedFormat = .gif
        XCTAssertEqual(model.selectedResolutionID, "480p")
        XCTAssertEqual(model.selectedFPS, 15)
        XCTAssertNil(model.makeConfig().targetSizeBytes)
        model.targetFraction = 0.5
        XCTAssertEqual(model.makeConfig().targetSizeBytes, model.targetSizeSliderReferenceBytes / 2)
        XCTAssertEqual(model.selectedResolutionID, "480p")
        model.selectResolution(try XCTUnwrap(model.resolutionOptions.first { $0.id == "custom" }))
        model.updateCustomWidth("5000")
        XCTAssertEqual(model.customWidthText, "1280")
        XCTAssertEqual(model.customHeightText, "720")
    }

    func testVideoSpeedAppliesToGIFs() {
        let model = OutputConfigViewModel(input: video())
        model.videoSpeed = 2
        model.selectedFormat = .gif
        XCTAssertEqual(model.makeConfig().videoSpeed, 2)
        XCTAssertEqual(model.videoOutputDuration, 6)
    }

    // MARK: Saving

    func testOnlyFormatsPhotosCanShowAreOfferedForPhotos() {
        for format in OutputFormat.allCases {
            let type = format.photoLibraryResourceType
            switch format.category {
            case .audio: XCTAssertNil(type)
            case .video: XCTAssertEqual(type, format == .webm ? nil : .video)
            case .image, .animatedImage: XCTAssertEqual(type, .photo)
            }
        }
    }

    // MARK: Filenames

    func testImportsKeepTheirNames() throws {
        for name in ["Beach Trip.mp4", "Interview take 1.5.mp3", "IMG_0001.HEIC", "Été à Paris — 日本.mov"] {
            let url = ImportStorage.url(originalName: name, fallbackExtension: "dat", kind: "Photo")
            XCTAssertEqual(url.lastPathComponent, name)
            ImportStorage.remove(url)
        }
        // Two files with the same name can be imported side by side.
        let first = ImportStorage.url(originalName: "clip.mov", fallbackExtension: "mov")
        let second = ImportStorage.url(originalName: "clip.mov", fallbackExtension: "mov")
        XCTAssertNotEqual(first, second)
        ImportStorage.remove(first)
        ImportStorage.remove(second)
    }

    func testMachineGeneratedNamesBecomeReadableOnlyForPickers() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let generated = "53F93C5D-47C6-44FB-8CCD-A4333FFC709E.heic"
        XCTAssertTrue(ImportStorage.baseName(for: generated, kind: "Photo", now: date).hasPrefix("Photo 2023-11-1"))
        XCTAssertTrue(ImportStorage.baseName(for: nil, kind: "Clipboard", now: date).hasPrefix("Clipboard 2023-11-1"))
        // A file the user picked by this name keeps it.
        XCTAssertEqual(ImportStorage.baseName(for: generated, kind: nil), "53F93C5D-47C6-44FB-8CCD-A4333FFC709E")
    }

    func testUnsafeNamesAreCleaned() {
        XCTAssertEqual(ImportStorage.baseName(for: "a/b:c.png", kind: nil), "a-b-c")
        XCTAssertEqual(ImportStorage.baseName(for: "50%done.png", kind: nil), "50-done", "FFmpeg would read %d as a sequence")
        XCTAssertEqual(ImportStorage.baseName(for: "50% off.png", kind: nil), "50% off")
        let long = ImportStorage.baseName(for: String(repeating: "日", count: 300) + ".png", kind: nil)
        XCTAssertLessThanOrEqual(long.utf8.count, 200)
        XCTAssertFalse(long.isEmpty)
    }

    func testRemovingAnImportRemovesItsFolderAndNothingElse() throws {
        let manager = FileManager.default
        let url = ImportStorage.url(originalName: "clip.mov", fallbackExtension: "mov")
        try Data([1]).write(to: url)
        ImportStorage.remove(url)
        XCTAssertFalse(manager.fileExists(atPath: url.deletingLastPathComponent().path))

        // Files outside import storage never take their folder with them.
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let outside = folder.appendingPathComponent("clip.mov")
        try Data([1]).write(to: outside)
        ImportStorage.remove(outside)
        XCTAssertFalse(manager.fileExists(atPath: outside.path))
        XCTAssertTrue(manager.fileExists(atPath: folder.path))
    }

    func testFilesPickerOffersEverySupportedExtension() throws {
        for ext in FormatMatrix.supportedVideoFilenameExtensions + FormatMatrix.supportedAudioFilenameExtensions {
            let type = try XCTUnwrap(UTType(filenameExtension: ext), ext)
            XCTAssertTrue(FormatMatrix.importContentTypes.contains { type.conforms(to: $0) }, "\(ext) would be greyed out")
        }
    }

    // MARK: Share extension

    /// The share sheet offers the app by type, so each supported extension needs one that counts as media.
    func testEverySupportedExtensionIsMediaToTheShareSheet() throws {
        for ext in FormatMatrix.supportedVideoFilenameExtensions + FormatMatrix.supportedAudioFilenameExtensions {
            let type = try XCTUnwrap(UTType(filenameExtension: ext), ext)
            XCTAssertTrue(type.conforms(to: .audiovisualContent), "\(ext) is \(type.identifier)")
        }
    }

    func testSharedFileIsImportedOnceUnderItsOwnName() async throws {
        let inbox = temporaryInbox()
        defer { inbox.clear() }
        let model = HomeViewModel()
        let nothing = await model.importSharedFile(from: inbox)
        XCTAssertNil(nothing)
        XCTAssertNil(model.errorMessage, "An empty inbox is not an error")

        try share("First.png", image: 8, to: inbox)
        try share("Garden Party.png", image: 16, to: inbox)
        XCTAssertEqual(inbox.pendingFile?.lastPathComponent, "Garden Party.png", "The latest file replaces an earlier one")

        let imported = await model.importSharedFile(from: inbox)
        let media = try XCTUnwrap(imported)
        defer { ImportStorage.remove(media.url) }
        XCTAssertEqual(media.originalFilename, "Garden Party.png")
        XCTAssertEqual(media.dimensions, CGSize(width: 16, height: 16))
        XCTAssertNil(inbox.pendingFile)
    }

    func testUnusableSharedFileIsReportedAndNotOfferedAgain() async throws {
        let inbox = temporaryInbox()
        defer { inbox.clear() }
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: source) }
        try Data("not an image".utf8).write(to: source)
        try inbox.store(source)

        let model = HomeViewModel()
        let media = await model.importSharedFile(from: inbox)
        XCTAssertNil(media)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(inbox.pendingFile)
    }

    /// AltStore registers the App Group under the user's own team, and only the profile says so.
    func testAppGroupFollowsTheProvisioningProfile() throws {
        func profile(_ groups: [String]?) throws -> Data {
            var entitlements: [String: Any] = ["get-task-allow": true]
            entitlements["com.apple.security.application-groups"] = groups
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["Entitlements": entitlements], format: .xml, options: 0)
            // Profiles wrap the property list in binary signature data.
            return Data([0x30, 0x82, 0xFF]) + plist + Data([0x00, 0xA0, 0xFF])
        }
        let original = "group.com.marginallybetter.converter"
        let renamed = original + ".ABCDE12345"
        XCTAssertEqual(SharedImportInbox.groupIdentifier(inProfile: nil), original, "App Store copies have no profile")
        XCTAssertEqual(SharedImportInbox.groupIdentifier(inProfile: try profile([original])), original)
        XCTAssertEqual(SharedImportInbox.groupIdentifier(inProfile: try profile(["group.other", renamed])), renamed)
        XCTAssertEqual(SharedImportInbox.groupIdentifier(inProfile: try profile(nil)), original)
        XCTAssertEqual(SharedImportInbox.groupIdentifier(inProfile: Data("damaged".utf8)), original)
    }

    private func temporaryInbox() -> SharedImportInbox {
        SharedImportInbox(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("Inbox-\(UUID())/Shared Import", isDirectory: true))
    }

    private func share(_ name: String, image side: CGFloat, to inbox: SharedImportInbox) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData {
            UIColor.red.setFill()
            $0.fill($0.format.bounds)
        }
        let source = folder.appendingPathComponent(name)
        try image.write(to: source)
        try inbox.store(source)
    }

    // MARK: Result

    func testRenameKeepsTextAfterADot() {
        let model = ResultViewModel(input: video(), config: ConversionConfig(outputFormat: .mp4_h264), result: result())
        XCTAssertEqual(model.exportFilename, "Beach Trip.mp4")
        for (typed, expected) in [("Trip v2.5", "Trip v2.5.mp4"), ("Trip.MP4", "Trip.mp4"), ("Trip.final", "Trip.final.mp4"),
                                  ("  Trip  ", "Trip.mp4"), ("a/b", "a-b.mp4")] {
            model.applyFilenameEdit(typed)
            XCTAssertEqual(model.exportFilename, expected)
        }
        model.applyFilenameEdit("   ")
        XCTAssertEqual(model.exportFilename, "a-b.mp4")
    }

    func testSizeComparisonUsesTheUsersOwnFileAfterATrim() {
        let trimmed = video(bytes: 10_300_000, original: OriginalFileInfo(sizeOnDisk: 20_600_000, containerFormat: "mp4"))
        let comparison = ResultViewModel(input: trimmed, config: ConversionConfig(outputFormat: .mp4_h264),
                                         result: result(bytes: 10_300_400)).sizeComparison
        XCTAssertEqual(comparison.change, "49% smaller")
        XCTAssertEqual(comparison.direction, .smaller)

        let same = ResultViewModel(input: video(bytes: 10_300_000), config: ConversionConfig(outputFormat: .mp4_h264),
                                   result: result(bytes: 10_300_400)).sizeComparison
        XCTAssertEqual(same.change, "Same size")
        XCTAssertEqual(same.direction, .unchanged)
    }

    func testRenameReachesHistory() throws {
        let wasEnabled = ConversionHistoryUserDefaults.isEnabled
        ConversionHistoryUserDefaults.isEnabled = false
        let store = ConversionHistoryStore.shared
        store.refreshForCurrentSettings()
        defer {
            ConversionHistoryUserDefaults.isEnabled = wasEnabled
            store.refreshForCurrentSettings()
        }
        let output = result(.mp3)
        try Data([1]).write(to: output.url)
        defer { try? FileManager.default.removeItem(at: output.url) }
        store.record(input: video(), config: ConversionConfig(outputFormat: .mp3), result: output)
        let entry = try XCTUnwrap(store.entries.first { $0.result.id == output.id })
        defer { store.removeEntry(id: entry.id) }
        XCTAssertEqual(entry.outputFilename, "Beach Trip.mp3")
        store.rename(resultID: output.id, to: "Waves 1.5")
        XCTAssertEqual(store.entry(withId: entry.id)?.outputFilename, "Waves 1.5.mp3")
        XCTAssertEqual(store.outputBaseName(forResult: output.id), "Waves 1.5")
    }

    // MARK: Settings

    func testFormatSwitchesRestoreDefaultsAndKeepLockedChoices() throws {
        let model = OutputConfigViewModel(input: video())
        XCTAssertTrue(model.isAutoTargetMode)
        model.selectedFormat = .wav
        XCTAssertFalse(model.isAutoTargetMode)
        model.selectedFormat = .webm
        XCTAssertTrue(model.isAutoTargetMode, "A lossless format must not switch later formats to manual mode")
        XCTAssertFalse(model.usesTwoPassVideoEncoding, "Two-pass is opt-in")

        let option = try XCTUnwrap(model.resolutionOptions.first { $0.id == "720p" })
        model.selectResolution(option)
        model.selectedFPS = 24
        XCTAssertTrue(model.isResolutionLocked && model.isFPSLocked)
        model.selectedFormat = .mp4_hevc
        XCTAssertEqual(model.selectedResolutionID, "720p")
        XCTAssertEqual(model.selectedFPS, 24)
        // Audio has neither, and a hidden lock must not hold back later video output.
        model.selectedFormat = .mp3
        XCTAssertNil(model.makeConfig().targetFPS)
        XCTAssertNil(model.makeConfig().targetDimensions)
        model.selectedFormat = .mp4_h264
        XCTAssertEqual(model.selectedResolutionID, "original")
        XCTAssertFalse(model.isResolutionLocked || model.isFPSLocked)
    }

    func testLeavingOnlyWarnsWhenThereIsSomethingToLose() {
        let model = OutputConfigViewModel(input: video())
        XCTAssertFalse(model.hasUserChanges)
        model.removeAllMetadata = true
        XCTAssertFalse(model.hasUserChanges, "This choice is remembered for the next file")
        model.refreshAfterCropChange()
        XCTAssertFalse(model.hasUserChanges, "Closing the editor without a change is not an edit")
        model.targetFraction = 0.5
        XCTAssertTrue(model.hasUserChanges)
        model.targetFraction = 1
        XCTAssertFalse(model.hasUserChanges)
        model.selectedFormat = .webm
        XCTAssertTrue(model.hasUserChanges)
    }

    func testUnchangedOutputExplainsItself() async {
        let model = OutputConfigViewModel(input: video())
        XCTAssertNil(model.unchangedOutputMessage, "Nothing to explain while the file is still being read")
        await model.loadDiscoveredMetadataIfNeeded()
        XCTAssertFalse(model.canConvert)
        XCTAssertEqual(model.unchangedOutputMessage,
                       "Already MP4 (H.264). Choose another format, a smaller size, or edit it first.")
        model.targetFraction = 0.5
        XCTAssertTrue(model.canConvert)
        XCTAssertNil(model.unchangedOutputMessage)
    }

    // MARK: Text

    func testDurationsSizesAndCodecsReadTheSameEverywhere() {
        XCTAssertEqual([0, 9, 75, 3_600, 3_725].map(MetadataFormatter.durationText), ["0:00", "0:09", "1:15", "1:00:00", "1:02:05"])
        XCTAssertEqual(MetadataFormatter.dimensionsText(CGSize(width: 1920, height: 1080)), "1920 × 1080")
        XCTAssertTrue(MetadataFormatter.bytes(1_500_000_000).hasSuffix("GB"))
        let probed = MediaFile(url: URL(fileURLWithPath: "/tmp/a.mkv"), originalFilename: "a.mkv", category: .video,
                               sizeOnDisk: 1, videoCodec: "h264", containerFormat: "mkv")
        XCTAssertEqual(MetadataFormatter.summaryRows(for: probed).first?.value, "MKV [H.264]")
        let trimmed = MediaFile(url: URL(fileURLWithPath: "/tmp/a.mov"), originalFilename: "a.mp4", category: .video,
                                sizeOnDisk: 1, videoCodec: "avc1", containerFormat: "mov",
                                original: OriginalFileInfo(sizeOnDisk: 2, containerFormat: "mp4"))
        XCTAssertEqual(MetadataFormatter.summaryRows(for: trimmed).first?.value, "MP4 [H.264]")
    }

    func testRemainingTimeWaitsForAUsefulPace() {
        XCTAssertNil(ProcessingViewModel.remainingText(progress: 0.01, elapsed: 10))
        XCTAssertNil(ProcessingViewModel.remainingText(progress: 0.5, elapsed: 1))
        XCTAssertNil(ProcessingViewModel.remainingText(progress: 0.99, elapsed: 60))
        XCTAssertEqual(ProcessingViewModel.remainingText(progress: 0.9, elapsed: 20), "A few sec left")
        XCTAssertEqual(ProcessingViewModel.remainingText(progress: 0.5, elapsed: 18), "20 sec left")
        XCTAssertEqual(ProcessingViewModel.remainingText(progress: 0.5, elapsed: 90), "2 min left")
        XCTAssertEqual(ProcessingViewModel.remainingText(progress: 0.1, elapsed: 1_000), "Over 1 hr left")
    }
}
