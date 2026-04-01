import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct VideoScanner {
    private let ffprobeService = FFprobeService()
    private let supportedVideoExtensions: Set<String> = [
        "3gp", "asf", "avi", "flv", "m2ts", "m4v", "mkv", "mov",
        "mp4", "mpeg", "mpg", "mts", "mxf", "ts", "webm", "wmv"
    ]

    func scan(folderURL: URL, useFFprobe: Bool) async throws -> [ScannedVideo] {
        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        )

        var videos: [ScannedVideo] = []

        while let fileURL = enumerator?.nextObject() as? URL {
            let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey, .isHiddenKey, .fileSizeKey])

            if values.isHidden == true || values.isDirectory == true {
                continue
            }

            guard isVideoFile(fileURL) else {
                continue
            }

            if useFFprobe, let video = try buildVideoWithFFprobe(fileURL: fileURL, sizeBytes: values.fileSize ?? 0) {
                videos.append(video)
            } else {
                videos.append(buildVideoWithAVFoundation(fileURL: fileURL, sizeBytes: values.fileSize ?? 0))
            }
        }

        return videos
    }

    private func isVideoFile(_ fileURL: URL) -> Bool {
        let fileExtension = fileURL.pathExtension.lowercased()

        if supportedVideoExtensions.contains(fileExtension) {
            return true
        }

        guard let type = UTType(filenameExtension: fileExtension) else {
            return false
        }

        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    private func buildVideoWithFFprobe(fileURL: URL, sizeBytes: Int) throws -> ScannedVideo? {
        guard let metadata = try ffprobeService.probe(fileURL: fileURL) else {
            return nil
        }

        return makeVideo(
            fileURL: fileURL,
            sizeBytes: sizeBytes,
            duration: metadata.duration,
            width: metadata.width,
            height: metadata.height,
            fps: metadata.fps,
            bitrate: metadata.bitrate
        )
    }

    private func buildVideoWithAVFoundation(fileURL: URL, sizeBytes: Int) -> ScannedVideo {
        let asset = AVURLAsset(url: fileURL)
        let track = asset.tracks(withMediaType: .video).first
        let transformedSize = track?.naturalSize.applying(track?.preferredTransform ?? .identity) ?? .zero
        let duration = asset.duration.seconds.isFinite ? asset.duration.seconds : 0

        return makeVideo(
            fileURL: fileURL,
            sizeBytes: sizeBytes,
            duration: duration,
            width: Int(abs(transformedSize.width)),
            height: Int(abs(transformedSize.height)),
            fps: Double(track?.nominalFrameRate ?? 0),
            bitrate: Double(track?.estimatedDataRate ?? 0)
        )
    }

    private func makeVideo(
        fileURL: URL,
        sizeBytes: Int,
        duration: Double,
        width: Int,
        height: Int,
        fps: Double,
        bitrate: Double
    ) -> ScannedVideo {
        ScannedVideo(
            fileURL: fileURL,
            name: fileURL.lastPathComponent,
            folderPath: fileURL.deletingLastPathComponent().path + "/",
            duration: duration,
            width: width,
            height: height,
            sizeMB: Double(sizeBytes) / 1_000_000,
            fps: fps,
            bitrate: bitrate
        )
    }
}

struct FFprobeMetadata {
    let duration: Double
    let width: Int
    let height: Int
    let fps: Double
    let bitrate: Double
}

struct FFprobeService {
    enum FFprobeError: LocalizedError {
        case missingBinary

        var errorDescription: String? {
            switch self {
            case .missingBinary:
                return "ffprobe was not found. Install ffmpeg or disable Use FFprobe."
            }
        }
    }

    func probe(fileURL: URL) throws -> FFprobeMetadata? {
        guard let executableURL = resolveFFprobeURL() else {
            throw FFprobeError.missingBinary
        }

        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.executableURL = executableURL
        process.arguments = [
            "-v", "error",
            "-select_streams", "v:0",
            "-show_entries", "stream=duration,width,height,bit_rate,r_frame_rate",
            "-of", "csv=p=0:s=,",
            fileURL.path
        ]
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            return nil
        }

        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !output.isEmpty else {
            return nil
        }

        let parts = output.components(separatedBy: ",")
        guard parts.count >= 5 else {
            return nil
        }

        return FFprobeMetadata(
            duration: Double(parts[3]) ?? 0,
            width: Int(parts[0]) ?? 0,
            height: Int(parts[1]) ?? 0,
            fps: parseFPS(parts[2]),
            bitrate: Double(parts[4]) ?? 0
        )
    }

    private func resolveFFprobeURL() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/ffprobe",
            "/usr/local/bin/ffprobe",
            "/usr/bin/ffprobe"
        ]

        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }

        return nil
    }

    private func parseFPS(_ string: String) -> Double {
        let parts = string.components(separatedBy: "/")

        guard parts.count == 2 else {
            return Double(string) ?? 0
        }

        let numerator = Double(parts[0].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let denominator = Double(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
        guard denominator != 0 else { return 0 }
        return numerator / denominator
    }
}
