# Changelog

## 1.2 — 2026-12-31

- Open a photo, video, or audio file in MB Converter from the share sheet of Photos, Files, and other apps.
- Save results to Photos or Files with one button.
- Turn videos into GIFs that fit a size limit, and see GIFs play before you share them.
- Make a file fit for email, Discord, or WhatsApp.
- Crop to common shapes, such as square, 4:5, and 9:16.
- Meet target sizes more closely. Files that come out too big are converted again, and the result says so when a target can't be met.
- Cancel a link download.
- Read the clipboard only when you tap Clipboard, so iOS asks for permission only then.
- Fix a Converting screen with no way out after leaving the app while a failed or interrupted conversion was asking to retry.
- Fix Done on a History item discarding a separate conversion being edited on iPad.
- Say when an audio export will be re-encoded, such as WAV to M4A, instead of promising original quality.
- Show a larger preview on iPad in portrait, and make buttons and progress readable at large text sizes.

Repository build: **1.2 (4)**.

## 1.1 — 2026-09-28

- Export MP3, FLAC, Ogg/Vorbis, Opus, and WebM (VP9/Opus), and import AV1 video with the custom FFmpeg runtime.
- Trim audio, adjust volume and playback speed while preserving pitch, and select audio channels with matching preview and export behavior.
- Trim supported videos and use updated crop, rotation, playback, and output controls.
- Preview more media formats with fallback thumbnails and cancellable playback preparation.
- Improve clipboard and direct-link imports, including audio waveform thumbnails and cleanup after cancelled or failed imports.
- Continue conversions in the background when iOS permits, with progress, cancellation, expiration handling, and optional warning notifications.
- Improve WebP encoding and PNG dimension/size estimates, and preserve video color information with HDR-to-SDR conversion where needed.
- Refresh the import, editing, conversion, results, and history screens.
- Build FFmpeg from pinned sources, bundle third-party notices, and attach matching source/rebuild materials and checksums to automated IPA releases.

Repository build: **1.1 (3)**. Automated GitHub releases use the workflow run number as their build number. Device background execution and hardware codec availability depend on the OS and device.
