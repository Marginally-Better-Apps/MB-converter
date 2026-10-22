# MB Converter — developer documentation

Native **iOS / iPadOS** app with 100+ on-device tools for PDFs, documents, spreadsheets, images, video and audio. Built with **SwiftUI**, **PDFKit**, **Vision**, **Core Image**, **WebKit**, **FFmpegKit** (LGPL) and **ZIPFoundation**.

| | |
|---|---|
| Platforms | iOS 17+, iPadOS 17+ |
| UI | SwiftUI, system typography, light haptics |
| Media | FFmpegKit for video/audio/animated workflows; ImageIO for still images |
| State | `@Observable` view models |

## Features (technical summary)

- Import from **Photos**, **Files**, **URLs**, or the **clipboard** (images)
- Inspect metadata, pick output format, resolution, frame rate, and target size where applicable
- **Video / audio / animated** conversion via FFmpeg command-line flows wrapped in Swift
- **Still images** via `ImageConverter` (including target-size passes)
- Conversion **history** and share/save using the system share sheet (output stays in temp until the user saves)

## Architecture of the tools layer

```
Core/
├── Files/FileFormat.swift      Every format the tools understand + conversion targets
├── Documents/                  Hub-and-spoke document engine (like Pandoc)
│   ├── Model/                  RichDocument (headings, runs, lists, tables, images…) + export options
│   ├── Readers/                DOCX, ODT, RTF, TXT, Markdown, HTML, EPUB, PPTX, PDF → RichDocument
│   ├── Writers/                RichDocument → DOCX, ODT, RTF, TXT, Markdown, HTML, EPUB, PDF (WebKit)
│   └── Support/                ZIP packages and a tiny XML DOM
├── Spreadsheets/               Workbook model; XLSX, ODS, CSV/TSV, JSON, XML readers and writers
├── PDF/                        PDFKit structure ops, stamping/overlays, compression, OCR, image conversion
├── ImageTools/                 Core Image + Vision operations (pure CGImage → CGImage)
├── MediaTools/                 FFmpeg command builders (pure, unit tested) + execution with encoder fallback
└── Tools/
    ├── ToolModel.swift         ToolDefinition, declarative ToolOption, inputs, editor state, outputs
    ├── ConversionEngine.swift  Routes any source → target conversion
    ├── ToolCatalog.swift       The full catalog, search and suggestions
    └── Catalog/                Tool definitions by area (PDF, conversions, images, media, utilities)
```

Each tool is a `ToolDefinition`: accepted input formats, a list of declarative options (choice, toggle, slider, stepper, text, color, image), an optional visual editor (page organizer, PDF markup/signature, crop, media range) and an async `run` closure. `ToolView` renders any tool from that description, so adding a tool usually means adding one entry to a catalog file — no new UI.

Notes:

- WebKit renders Office files natively on iOS. “Keep original layout” PDF exports use that; “Use my settings” goes through `RichDocument` so page size, margins and typography apply.
- The bundled FFmpeg `min` build can't infer muxers from extensions and has no GIF/image-sequence muxers, so `MediaToolkit` always passes `-f` and builds GIFs and frame grabs with AVFoundation + ImageIO instead.
- Video re-encodes try `h264_videotoolbox` first and fall back to FFmpeg's built-in `mpeg4` encoder where VideoToolbox isn't available (for example, CI virtual machines).

## Tests

Swift Testing suites live in `Tests/` (fixtures in `Tests/Fixtures`). They cover every reader and writer with round trips, spreadsheet formats, PDF operations, image operations, FFmpeg command builders and real FFmpeg runs, plus an integration test that runs **every tool in the catalog** with its default options.

```sh
xcodebuild test -project Converter.xcodeproj -scheme Converter -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

GitHub Actions (`.github/workflows/ci.yml`) runs the suite on every pull request and also compiles a Release build for devices.

### Debug deep links

Debug builds accept launch arguments for jumping straight to a screen, which is handy for screenshots and QA:

```sh
xcrun simctl launch booted com.marginallybetter.converter -MBRoute tool:pdf.merge -MBInputs /path/a.pdf,/path/b.pdf
xcrun simctl launch booted com.marginallybetter.converter -MBRoute tool:pdf.organize -MBInputs /path/a.pdf -MBEditor 1
```

Routes: `tab:<home|tools|history|settings>`, `category:<id>`, `tool:<tool id>`, `hub`, `media`, `result:<tool id>`.

## Requirements

- Xcode 16+ (the project uses synchronized folders and Swift Testing)
- iOS 17+ deployment target

## Build

1. Clone the repository.
2. Open `Converter.xcodeproj` in Xcode.
3. Select the **Converter** scheme and a simulator or device, then **Run**.

Command line (use a simulator that exists on your machine):

```sh
xcodebuild -scheme Converter -destination 'platform=iOS Simulator,name=iPhone 17' -quiet build
```

### Swift packages

Resolved via Swift Package Manager (see the project’s **Package Dependencies**):

| Package | Role |
|---------|------|
| [ffmpeg-kit-spm / `min.v5.1.2.6`](https://github.com/tylerjonesio/ffmpeg-kit-spm) | LGPL FFmpegKit bindings for FFmpeg 5.1.2. This app currently ships the `min` package, which does not include external codec libraries. |
| [libwebp-Xcode](https://github.com/SDWebImage/libwebp-Xcode) | WebP support where used by the pipeline. |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | Reading and writing ZIP containers (DOCX, XLSX, PPTX, ODT, ODS, EPUB, ZIP archives). MIT. |

If you ship a binary, include notices required by **LGPL** (and any other licenses of linked libraries) in your app’s legal / credits screen; this repo’s **MIT license applies to the app source here**, not to FFmpeg itself.

### FFmpeg runtime capability notes

`FFmpegRuntimeInfo` logs the package name, FFmpeg version, FFmpegKit version, build date, and external libraries at launch. `CodecCapability` is the app's source of truth for output filtering, import blocking, and conversion preflight checks.

| Direction | Available in the bundled min build |
|-----------|------------------------------------|
| Encode | H.264 / HEVC via VideoToolbox, AAC via AudioToolbox/native FFmpeg, PCM WAV, FLAC, ALAC, native Opus, GIF, MJPEG, PNG, TIFF, and still WebP through `libwebp-Xcode`. |
| Decode | Native FFmpeg decoders for common H.264, HEVC, VP8, VP9, MPEG-2, MP3, Vorbis, Opus, FLAC, and ALAC inputs. AV1 is not available in this bundle and is blocked at import. |

External encoders such as `libvpx`, `libmp3lame`, `libvorbis`, and `libopus` are not present in the min package, so formats that require those libraries are hidden from the output picker.

## Repository layout

```
├── App/                 App entry point
├── Assets.xcassets      App icon and assets
├── Core/
│   ├── Compatibility/   Format matrix (allowed conversions)
│   ├── Conversion/      Converters, FFmpeg runner, routing
│   ├── Inspection/      Metadata / probe helpers
│   ├── IO/              Import, temp storage, history
│   └── Models/          Shared types
├── DesignSystem/        Theme and reusable UI pieces
├── Features/            Screens (Home, Tools, tool runner + editors, file hub, media converter, history, settings)
├── Tests/               Swift Testing suites and fixtures
└── Converter.xcodeproj
```

## Demo asset

The screenshot used on the main README lives at [`demo.png`](demo.png) in this folder.

## License

This project’s **source code** is released under the [MIT License](../LICENSE).

Third-party libraries (FFmpeg via FFmpegKit, libwebp, Apple frameworks) remain under their respective licenses.

## Color theme (reference)

```
            Light       Dark
text        #050b0f     #f0f6fa
background  #eff6fb     #0B1622
primary     #003a5c     #a3ddff
secondary   #7fc7f0     #0f5680
accent      #3cb2f6     #081d2a
```

In dark mode, primary actions use `Theme.primary` (see `DesignSystem/Theme.swift`).
