# VideosContent

VideosContent is a macOS app for scanning folders of video files, previewing them, inspecting their metadata, finding similar videos, and converting them with `ffmpeg`.

## Features

- Scan a folder and list only supported video files.
- Preview the selected video inside the app.
- Inspect metadata such as path, duration, size, resolution, FPS, and bitrate.
- Sort by all visible columns.
- Delete videos by moving them to the macOS Trash.
- Detect likely duplicate videos.
- Detect clips that appear to be contained inside longer videos.
- Adjust similarity analysis strictness to reduce false positives.
- Convert videos with custom resolution, FPS, bitrate, and output path settings.
- Track live conversion progress with a percentage and progress bar.

## Release 2.1.0 Summary

Implemented a new video conversion workflow using `ffmpeg`. Videos can now be converted directly from the list through a per-row convert action, with a conversion sheet that allows changing resolution, FPS, bitrate, and output path. Conversions run in the background, keep the original file by default, refresh the list automatically when the new file is created inside the scanned folder, and show real-time progress with a percentage and progress bar.

Added video similarity analysis features to detect both likely duplicate videos and clips contained inside other videos. The app includes a `Detect Similar Videos` action, adjustable strictness control, and dedicated result panels for similar duplicates and contained clips. The detection logic uses denser frame sampling, stronger perceptual fingerprints, border trimming, and more skeptical matching to reduce false positives.

Improved the overall list and results UX by replacing the row-level `Convert` text with a cleaner icon action and reorganizing similarity results into a dedicated `Similar Videos Info` area next to the preview details, keeping the main video list easier to use.

## Requirements

- macOS
- `ffprobe` installed if you want metadata probing through FFprobe
- `ffmpeg` installed if you want video conversion

Typical install:

```bash
brew install ffmpeg
```

The app looks for `ffmpeg` and `ffprobe` in these locations:

- `/opt/homebrew/bin`
- `/usr/local/bin`
- `/usr/bin`
