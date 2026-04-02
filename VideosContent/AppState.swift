import AVKit
import Cocoa
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var folderURL: URL?
    @Published var useFFprobe = true
    @Published var sameDurationOnly = false
    @Published private(set) var allVideos: [ScannedVideo] = []
    @Published private(set) var displayedVideos: [ScannedVideo] = []
    @Published var sortOrder: [VideoSort] = [.nameForward]
    @Published var selectedVideoID: ScannedVideo.ID?
    @Published var pendingDeleteVideo: ScannedVideo?
    @Published var conversionDraft: VideoConversionDraft?
    @Published var conversionProgress: Double?
    @Published var duplicateMatches: [DuplicateMatch] = []
    @Published var containmentMatches: [ClipContainmentMatch] = []
    @Published var detectionStrictness = 0.75
    @Published var isDetectingSimilarVideos = false
    @Published var isConvertingVideo = false
    @Published var isLoading = false
    @Published var statusMessage = "Choose a folder to scan."
    let player = AVPlayer()

    private let scanner = VideoScanner()
    private let duplicateDetector = DuplicateDetector()
    private let conversionService = VideoConversionService()

    var selectedVideo: ScannedVideo? {
        displayedVideos.first(where: { $0.id == selectedVideoID })
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.prompt = "Open"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        folderURL = url
        Task {
            await refresh()
        }
    }

    func refresh() async {
        guard let folderURL else {
            statusMessage = "Choose a folder to scan."
            return
        }

        isLoading = true
        statusMessage = "Scanning \(folderURL.lastPathComponent)..."

        do {
            let videos = try await scanner.scan(folderURL: folderURL, useFFprobe: useFFprobe)
            allVideos = videos
            applyFiltersAndSorting()
            statusMessage = "Found \(displayedVideos.count) video file\(displayedVideos.count == 1 ? "" : "s")."
        } catch {
            allVideos = []
            displayedVideos = []
            selectedVideoID = nil
            player.replaceCurrentItem(with: nil)
            statusMessage = "Scan failed: \(error.localizedDescription)"
        }

        isLoading = false
    }

    func updateFFprobeUsage() {
        guard folderURL != nil else { return }
        Task {
            await refresh()
        }
    }

    func updateSameDurationFilter() {
        applyFiltersAndSorting()
    }

    func updateSortOrder(_ newOrder: [VideoSort]) {
        sortOrder = newOrder
        applyFiltersAndSorting()
    }

    func selectVideo(id: ScannedVideo.ID?) {
        selectedVideoID = id

        guard let selected = selectedVideo else {
            player.replaceCurrentItem(with: nil)
            return
        }

        let item = AVPlayerItem(url: selected.fileURL)
        player.replaceCurrentItem(with: item)
    }

    func confirmDelete(video: ScannedVideo) {
        pendingDeleteVideo = video
    }

    func cancelDelete() {
        pendingDeleteVideo = nil
    }

    func beginConversion(for video: ScannedVideo) {
        conversionDraft = VideoConversionDraft(video: video)
    }

    func cancelConversion() {
        guard !isConvertingVideo else {
            return
        }

        conversionDraft = nil
        conversionProgress = nil
    }

    func chooseConversionDestination() {
        guard var draft = conversionDraft else {
            return
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = URL(fileURLWithPath: draft.outputPath).lastPathComponent
        panel.directoryURL = URL(fileURLWithPath: draft.outputPath).deletingLastPathComponent()
        panel.allowedContentTypes = []

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        draft.outputPath = url.path
        conversionDraft = draft
    }

    func convertPendingVideo() async {
        guard let draft = conversionDraft else {
            return
        }

        let request: VideoConversionRequest
        do {
            request = try draft.makeRequest()
        } catch {
            statusMessage = "Conversion failed: \(error.localizedDescription)"
            return
        }

        isConvertingVideo = true
        conversionProgress = 0
        statusMessage = "Converting \(draft.sourceVideo.name)..."

        do {
            try await conversionService.convert(request) { [weak self] progress in
                Task { @MainActor in
                    guard let self else { return }
                    self.conversionProgress = progress
                    self.statusMessage = "Converting \(draft.sourceVideo.name)... \(Int(progress * 100))%"
                }
            }
            conversionDraft = nil
            isConvertingVideo = false
            conversionProgress = nil

            if let folderURL, request.outputURL.path.hasPrefix(folderURL.path) {
                await refresh()
            }

            statusMessage = "Converted \(draft.sourceVideo.name) to \(request.outputURL.lastPathComponent)."
        } catch {
            isConvertingVideo = false
            conversionProgress = nil
            statusMessage = "Conversion failed: \(error.localizedDescription)"
        }
    }

    func deletePendingVideo() {
        guard let video = pendingDeleteVideo else {
            return
        }

        do {
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: video.fileURL, resultingItemURL: &trashedURL)
            pendingDeleteVideo = nil

            allVideos.removeAll { $0.id == video.id }
            displayedVideos.removeAll { $0.id == video.id }

            if selectedVideoID == video.id {
                selectedVideoID = displayedVideos.first?.id
                if let selectedVideoID {
                    selectVideo(id: selectedVideoID)
                } else {
                    player.replaceCurrentItem(with: nil)
                }
            }

            statusMessage = "Moved \(video.name) to Trash."
        } catch {
            pendingDeleteVideo = nil
            statusMessage = "Failed to move \(video.name) to Trash: \(error.localizedDescription)"
        }
    }

    func detectSimilarVideos() async {
        guard allVideos.count > 1 else {
            duplicateMatches = []
            containmentMatches = []
            statusMessage = "Need at least two videos to compare."
            return
        }

        isDetectingSimilarVideos = true
        statusMessage = "Detecting similar videos..."

        let analysis = await duplicateDetector.detectSimilarVideos(
            in: allVideos,
            strictness: detectionStrictness
        )
        duplicateMatches = analysis.duplicates
        containmentMatches = analysis.containedClips
        isDetectingSimilarVideos = false

        if analysis.duplicates.isEmpty && analysis.containedClips.isEmpty {
            statusMessage = "No similar videos found."
        } else {
            statusMessage = "Found \(analysis.duplicates.count) likely duplicate pair\(analysis.duplicates.count == 1 ? "" : "s") and \(analysis.containedClips.count) contained clip match\(analysis.containedClips.count == 1 ? "" : "es")."
        }
    }

    private func applyFiltersAndSorting() {
        var videos = allVideos

        if sameDurationOnly {
            videos = filterSameDurationVideos(videos)
        }

        displayedVideos = VideoSort.sort(videos, using: sortOrder)

        if let selectedVideoID,
           displayedVideos.contains(where: { $0.id == selectedVideoID }) {
            return
        }

        selectedVideoID = displayedVideos.first?.id

        if selectedVideo != nil {
            selectVideo(id: selectedVideoID)
        } else {
            player.replaceCurrentItem(with: nil)
        }
    }

    private func filterSameDurationVideos(_ videos: [ScannedVideo]) -> [ScannedVideo] {
        let tolerance = 0.5
        var matches = Set<ScannedVideo.ID>()

        for current in videos {
            for candidate in videos where current.id != candidate.id {
                if abs(current.duration - candidate.duration) <= tolerance {
                    matches.insert(current.id)
                    matches.insert(candidate.id)
                }
            }
        }

        return videos.filter { matches.contains($0.id) }
    }
}

enum VideoSort: Hashable {
    case nameForward
    case nameReverse
    case durationForward
    case durationReverse
    case sizeForward
    case sizeReverse
    case resolutionForward
    case resolutionReverse
    case pathForward
    case pathReverse
    case fpsForward
    case fpsReverse
    case bitrateForward
    case bitrateReverse

    var title: String {
        switch self {
        case .nameForward: return "Name A-Z"
        case .nameReverse: return "Name Z-A"
        case .durationForward: return "Duration Short-Long"
        case .durationReverse: return "Duration Long-Short"
        case .sizeForward: return "Size Small-Large"
        case .sizeReverse: return "Size Large-Small"
        case .resolutionForward: return "Resolution Low-High"
        case .resolutionReverse: return "Resolution High-Low"
        case .pathForward: return "Path A-Z"
        case .pathReverse: return "Path Z-A"
        case .fpsForward: return "FPS Low-High"
        case .fpsReverse: return "FPS High-Low"
        case .bitrateForward: return "Bitrate Low-High"
        case .bitrateReverse: return "Bitrate High-Low"
        }
    }

    static func sort(_ videos: [ScannedVideo], using order: [VideoSort]) -> [ScannedVideo] {
        let criterion = order.first ?? .nameForward

        return videos.sorted { lhs, rhs in
            switch criterion {
            case .nameForward:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .nameReverse:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedDescending
            case .durationForward:
                return lhs.duration < rhs.duration
            case .durationReverse:
                return lhs.duration > rhs.duration
            case .sizeForward:
                return lhs.sizeMB < rhs.sizeMB
            case .sizeReverse:
                return lhs.sizeMB > rhs.sizeMB
            case .resolutionForward:
                return lhs.pixelCount < rhs.pixelCount
            case .resolutionReverse:
                return lhs.pixelCount > rhs.pixelCount
            case .pathForward:
                return lhs.folderPath.localizedCaseInsensitiveCompare(rhs.folderPath) == .orderedAscending
            case .pathReverse:
                return lhs.folderPath.localizedCaseInsensitiveCompare(rhs.folderPath) == .orderedDescending
            case .fpsForward:
                return lhs.fps < rhs.fps
            case .fpsReverse:
                return lhs.fps > rhs.fps
            case .bitrateForward:
                return lhs.bitrate < rhs.bitrate
            case .bitrateReverse:
                return lhs.bitrate > rhs.bitrate
            }
        }
    }
}
struct VideoConversionDraft: Identifiable {
    let id = UUID()
    let sourceVideo: ScannedVideo
    var widthText: String
    var heightText: String
    var fpsText: String
    var bitrateText: String
    var outputPath: String

    init(video: ScannedVideo) {
        sourceVideo = video
        widthText = video.width > 0 ? String(video.width) : ""
        heightText = video.height > 0 ? String(video.height) : ""
        fpsText = video.fps > 0 ? String(format: "%.2f", video.fps) : ""
        bitrateText = video.bitrate > 0 ? String(Int(video.bitrate / 1000)) : ""
        outputPath = Self.makeDefaultOutputURL(for: video).path
    }

    func makeRequest() throws -> VideoConversionRequest {
        let trimmedOutputPath = outputPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputPath.isEmpty else {
            throw VideoConversionService.ConversionError.invalidOutputPath
        }

        return VideoConversionRequest(
            inputURL: sourceVideo.fileURL,
            outputURL: URL(fileURLWithPath: trimmedOutputPath),
            width: parsePositiveInt(widthText),
            height: parsePositiveInt(heightText),
            fps: parsePositiveDouble(fpsText),
            bitrateKbps: parsePositiveInt(bitrateText),
            sourceDuration: sourceVideo.duration
        )
    }

    private func parsePositiveInt(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed), value > 0 else {
            return nil
        }

        return value
    }

    private func parsePositiveDouble(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed), value > 0 else {
            return nil
        }

        return value
    }

    private static func makeDefaultOutputURL(for video: ScannedVideo) -> URL {
        let folderURL = video.fileURL.deletingLastPathComponent()
        let baseName = video.fileURL.deletingPathExtension().lastPathComponent
        let pathExtension = video.fileURL.pathExtension

        var index = 1
        while true {
            let suffix = index == 1 ? "_converted" : "_converted_\(index)"
            let candidate = folderURL
                .appendingPathComponent(baseName + suffix)
                .appendingPathExtension(pathExtension)

            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }

            index += 1
        }
    }
}

struct VideoConversionRequest {
    let inputURL: URL
    let outputURL: URL
    let width: Int?
    let height: Int?
    let fps: Double?
    let bitrateKbps: Int?
    let sourceDuration: Double

    var scaleArgument: String? {
        guard width != nil || height != nil else {
            return nil
        }

        let widthArgument = width.map(String.init) ?? "-1"
        let heightArgument = height.map(String.init) ?? "-1"
        return "scale=\(widthArgument):\(heightArgument)"
    }
}

struct VideoConversionService {
    enum ConversionError: LocalizedError {
        case missingBinary
        case invalidOutputPath
        case sameInputAndOutput
        case outputDirectoryMissing
        case commandFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingBinary:
                return "ffmpeg was not found. Install ffmpeg to convert videos."
            case .invalidOutputPath:
                return "Choose an output file path."
            case .sameInputAndOutput:
                return "Output path must be different from the source video."
            case .outputDirectoryMissing:
                return "The selected output folder does not exist."
            case .commandFailed(let message):
                return message
            }
        }
    }

    func convert(
        _ request: VideoConversionRequest,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let executableURL = resolveFFmpegURL() else {
            throw ConversionError.missingBinary
        }

        guard request.inputURL.standardizedFileURL != request.outputURL.standardizedFileURL else {
            throw ConversionError.sameInputAndOutput
        }

        let outputDirectory = request.outputURL.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: outputDirectory.path) else {
            throw ConversionError.outputDirectoryMissing
        }

        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.executableURL = executableURL
        process.arguments = makeArguments(for: request)
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        try await run(
            process: process,
            outputPipe: outputPipe,
            errorPipe: errorPipe,
            duration: request.sourceDuration,
            progressHandler: progressHandler
        )
    }

    private func makeArguments(for request: VideoConversionRequest) -> [String] {
        var arguments = [
            "-hide_banner",
            "-nostats",
            "-progress", "pipe:1",
            "-y",
            "-i", request.inputURL.path
        ]

        if let scaleArgument = request.scaleArgument {
            arguments += ["-vf", scaleArgument]
        }

        if let fps = request.fps {
            arguments += ["-r", String(format: "%.3f", fps)]
        }

        if let bitrateKbps = request.bitrateKbps {
            arguments += ["-b:v", "\(bitrateKbps)k"]
        }

        arguments += [
            "-c:a", "copy",
            request.outputURL.path
        ]

        return arguments
    }

    private func run(
        process: Process,
        outputPipe: Pipe,
        errorPipe: Pipe,
        duration: Double,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let durationMicroseconds = max(duration, 0.001) * 1_000_000
            let progressParser = FFmpegProgressParser(durationMicroseconds: durationMicroseconds)

            outputPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    return
                }

                for progress in progressParser.consume(data: data) {
                    progressHandler(progress)
                }
            }

            process.terminationHandler = { process in
                outputPipe.fileHandleForReading.readabilityHandler = nil
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let errorOutput = String(data: errorData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if process.terminationStatus == 0 {
                    continuation.resume(returning: ())
                } else {
                    let message = errorOutput?.isEmpty == false
                        ? errorOutput!
                        : "ffmpeg exited with status \(process.terminationStatus)."
                    continuation.resume(throwing: ConversionError.commandFailed(message))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func resolveFFmpegURL() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]

        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }

        return nil
    }
}

private final class FFmpegProgressParser {
    private let durationMicroseconds: Double
    private var bufferedOutput = ""
    init(durationMicroseconds: Double) {
        self.durationMicroseconds = durationMicroseconds
    }

    func consume(data: Data) -> [Double] {
        guard let chunk = String(data: data, encoding: .utf8) else {
            return []
        }

        bufferedOutput.append(chunk)
        let lines = bufferedOutput.components(separatedBy: .newlines)
        bufferedOutput = lines.last ?? ""

        return lines.dropLast().compactMap(parseProgress(from:))
    }

    private func parseProgress(from line: String) -> Double? {
        if line == "progress=end" {
            return 1
        }

        if line.hasPrefix("out_time_us="),
           let value = Double(line.dropFirst("out_time_us=".count)) {
            return max(0, min(1, value / durationMicroseconds))
        }

        if line.hasPrefix("out_time_ms="),
           let value = Double(line.dropFirst("out_time_ms=".count)) {
            let microseconds = value > durationMicroseconds * 10 ? value / 1000 : value
            return max(0, min(1, microseconds / durationMicroseconds))
        }

        return nil
    }
}

