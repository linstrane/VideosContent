import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct VideoScanner {
    private let ffprobeService = FFprobeService()
    private let metadataCache = VideoScannerCache()
    private let supportedVideoExtensions: Set<String> = [
        "3gp", "asf", "avi", "flv", "m2ts", "m4v", "mkv", "mov",
        "mp4", "mpeg", "mpg", "mts", "mxf", "ts", "webm", "wmv"
    ]
    private let maxConcurrentExtractions = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 8))

    private struct PendingFile: Sendable {
        let fileURL: URL
        let sizeBytes: Int
        let modificationDate: Date
    }

    func scan(folderURL: URL, useFFprobe: Bool, fileNameFilter: String? = nil) async throws -> [ScannedVideo] {
        var cache = metadataCache.load()
        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsPackageDescendants]
        )

        let normalizedFilter = fileNameFilter?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let activeFilter = normalizedFilter?.isEmpty == false ? normalizedFilter : nil
        var videos: [ScannedVideo] = []
        var pendingFiles: [PendingFile] = []
        var scannedPaths = Set<String>()

        while let fileURL = enumerator?.nextObject() as? URL {
            let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey])

            if values.isHidden == true || values.isDirectory == true {
                continue
            }

            guard isVideoFile(fileURL) else {
                continue
            }

            if let activeFilter,
               !fileURL.lastPathComponent.lowercased().contains(activeFilter) {
                continue
            }

            let sizeBytes = values.fileSize ?? 0
            let modificationDate = values.contentModificationDate ?? .distantPast
            scannedPaths.insert(fileURL.standardizedFileURL.path)

            if let cachedVideo = cache.video(
                for: fileURL,
                useFFprobe: useFFprobe,
                sizeBytes: sizeBytes,
                modificationDate: modificationDate
            ) {
                videos.append(cachedVideo)
                continue
            }

            pendingFiles.append(PendingFile(fileURL: fileURL, sizeBytes: sizeBytes, modificationDate: modificationDate))
        }

        if !pendingFiles.isEmpty {
            let extracted = await extractMetadata(for: pendingFiles, useFFprobe: useFFprobe)
            for (file, video) in extracted {
                cache.store(
                    video,
                    useFFprobe: useFFprobe,
                    sizeBytes: file.sizeBytes,
                    modificationDate: file.modificationDate
                )
                videos.append(video)
            }
        }

        if activeFilter == nil {
            cache.pruneEntries(in: folderURL, keepingPaths: scannedPaths)
        }
        metadataCache.save(cache)

        return videos
    }

    private func extractMetadata(
        for pendingFiles: [PendingFile],
        useFFprobe: Bool
    ) async -> [(PendingFile, ScannedVideo)] {
        await withTaskGroup(of: (PendingFile, ScannedVideo).self) { group in
            var iterator = pendingFiles.makeIterator()
            var results: [(PendingFile, ScannedVideo)] = []
            results.reserveCapacity(pendingFiles.count)

            func startNext() {
                guard let file = iterator.next() else { return }
                group.addTask {
                    (file, self.buildVideo(fileURL: file.fileURL, sizeBytes: file.sizeBytes, useFFprobe: useFFprobe))
                }
            }

            for _ in 0 ..< min(maxConcurrentExtractions, pendingFiles.count) {
                startNext()
            }

            while let result = await group.next() {
                results.append(result)
                startNext()
            }

            return results
        }
    }

    private func buildVideo(fileURL: URL, sizeBytes: Int, useFFprobe: Bool) -> ScannedVideo {
        if useFFprobe {
            do {
                if let ffprobeVideo = try buildVideoWithFFprobe(fileURL: fileURL, sizeBytes: sizeBytes) {
                    return ffprobeVideo
                }
            } catch {
                // Fall back to AVFoundation below instead of failing the whole scan.
            }
        }

        return buildVideoWithAVFoundation(fileURL: fileURL, sizeBytes: sizeBytes)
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

private struct VideoScannerCache {
    private let version = 1

    func load() -> Store {
        guard let data = try? Data(contentsOf: cacheURL),
              let store = try? JSONDecoder().decode(Store.self, from: data),
              store.version == version else {
            return Store(version: version, entries: [:])
        }

        return store
    }

    func save(_ store: Store) {
        let fileManager = FileManager.default
        let directoryURL = cacheURL.deletingLastPathComponent()

        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(store)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            // Cache failures should never block scanning.
        }
    }

    private var cacheURL: URL {
        let cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        return cacheDirectory
            .appendingPathComponent("VideosContent", isDirectory: true)
            .appendingPathComponent("VideoScannerCache.json")
    }

    struct Store: Codable {
        let version: Int
        var entries: [String: Entry]

        func key(for fileURL: URL, useFFprobe: Bool) -> String {
            "\(useFFprobe ? "ffprobe" : "avfoundation")|\(fileURL.standardizedFileURL.path)"
        }

        func video(
            for fileURL: URL,
            useFFprobe: Bool,
            sizeBytes: Int,
            modificationDate: Date
        ) -> ScannedVideo? {
            let entryKey = key(for: fileURL, useFFprobe: useFFprobe)
            guard let entry = entries[entryKey],
                  entry.path == fileURL.standardizedFileURL.path,
                  entry.sizeBytes == sizeBytes,
                  abs(entry.modificationTime - modificationDate.timeIntervalSince1970) < 0.001 else {
                return nil
            }

            return entry.scannedVideo(fileURL: fileURL)
        }

        mutating func store(
            _ video: ScannedVideo,
            useFFprobe: Bool,
            sizeBytes: Int,
            modificationDate: Date
        ) {
            let entryKey = key(for: video.fileURL, useFFprobe: useFFprobe)
            entries[entryKey] = Entry(
                path: video.fileURL.standardizedFileURL.path,
                name: video.name,
                folderPath: video.folderPath,
                sizeBytes: sizeBytes,
                modificationTime: modificationDate.timeIntervalSince1970,
                duration: video.duration,
                width: video.width,
                height: video.height,
                fps: video.fps,
                bitrate: video.bitrate
            )
        }

        mutating func pruneEntries(in folderURL: URL, keepingPaths scannedPaths: Set<String>) {
            let folderPath = folderURL.standardizedFileURL.path
            entries = entries.filter { _, entry in
                guard entry.path == folderPath || entry.path.hasPrefix(folderPath + "/") else {
                    return true
                }

                return scannedPaths.contains(entry.path)
            }
        }
    }

    struct Entry: Codable {
        let path: String
        let name: String
        let folderPath: String
        let sizeBytes: Int
        let modificationTime: TimeInterval
        let duration: Double
        let width: Int
        let height: Int
        let fps: Double
        let bitrate: Double

        func scannedVideo(fileURL: URL) -> ScannedVideo {
            ScannedVideo(
                fileURL: fileURL,
                name: name,
                folderPath: folderPath,
                duration: duration,
                width: width,
                height: height,
                sizeMB: Double(sizeBytes) / 1_000_000,
                fps: fps,
                bitrate: bitrate
            )
        }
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
            "-show_entries", "format=duration,bit_rate",
            "-of", "json",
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
        guard !data.isEmpty,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streams = json["streams"] as? [[String: Any]],
              let stream = streams.first else {
            return nil
        }

        let format = json["format"] as? [String: Any]

        return FFprobeMetadata(
            duration: parseDouble(stream["duration"]) ?? parseDouble(format?["duration"]) ?? 0,
            width: parseInt(stream["width"]) ?? 0,
            height: parseInt(stream["height"]) ?? 0,
            fps: parseFPS(stream["r_frame_rate"] as? String ?? ""),
            bitrate: parseDouble(stream["bit_rate"]) ?? parseDouble(format?["bit_rate"]) ?? 0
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

    private func parseDouble(_ value: Any?) -> Double? {
        if let value = value as? Double {
            return value
        }
        if let value = value as? Int {
            return Double(value)
        }
        if let value = value as? String {
            return Double(value)
        }
        return nil
    }

    private func parseInt(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }
        if let value = value as? Double {
            return Int(value)
        }
        if let value = value as? String {
            return Int(value)
        }
        return nil
    }
}
