import Foundation

struct VideoConversionDraft: Identifiable {
    let id = UUID()
    let sourceVideo: ScannedVideo
    var widthText: String
    var heightText: String
    var fpsText: String
    var bitrateText: String
    var videoCodec: String?
    var outputPath: String

    init(video: ScannedVideo) {
        sourceVideo = video
        widthText = video.width > 0 ? String(video.width) : ""
        heightText = video.height > 0 ? String(video.height) : ""
        fpsText = video.fps > 0 ? String(format: "%.2f", video.fps) : ""
        bitrateText = video.bitrate > 0 ? String(Int(video.bitrate / 1000)) : ""
        videoCodec = nil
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
            videoCodec: videoCodec,
            sourceDuration: sourceVideo.duration
        )
    }

    mutating func applyFormatPreset(_ preset: VideoFormatPreset) {
        guard let fileExtension = preset.fileExtension else {
            return
        }

        outputPath = URL(fileURLWithPath: outputPath)
            .deletingPathExtension()
            .appendingPathExtension(fileExtension)
            .path
    }

    mutating func applyDimensionPreset(_ preset: VideoDimensionPreset) {
        widthText = preset.width.map(String.init) ?? ""
        heightText = preset.height.map(String.init) ?? ""
    }

    mutating func applyFPSPreset(_ preset: VideoFPSPreset) {
        fpsText = preset.fps.map { String(format: "%.2f", $0) } ?? ""
    }

    mutating func applyBitratePreset(_ preset: VideoBitratePreset) {
        bitrateText = preset.bitrateKbps.map(String.init) ?? ""
    }

    mutating func applyCodecPreset(_ preset: VideoCodecPreset) {
        videoCodec = preset.codecName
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
    let videoCodec: String?
    let sourceDuration: Double

    var scaleArgument: String? {
        guard width != nil || height != nil else {
            return nil
        }

        let widthArgument = width.map(String.init) ?? "-1"
        let heightArgument = height.map(String.init) ?? "-1"
        return "scale=\(widthArgument):\(heightArgument)"
    }

    func replacingOutputURL(_ outputURL: URL) -> VideoConversionRequest {
        VideoConversionRequest(
            inputURL: inputURL,
            outputURL: outputURL,
            width: width,
            height: height,
            fps: fps,
            bitrateKbps: bitrateKbps,
            videoCodec: videoCodec,
            sourceDuration: sourceDuration
        )
    }
}

struct BatchVideoConversionDraft: Identifiable {
    let id = UUID()
    let videos: [ScannedVideo]
    var outputDirectoryPath: String
    var outputFileExtension: String?
    var widthText = ""
    var heightText = ""
    var fpsText = ""
    var bitrateText = ""
    var videoCodec: String?

    init(videos: [ScannedVideo], defaultOutputDirectory: URL?) {
        self.videos = videos
        outputDirectoryPath = defaultOutputDirectory?.path ?? videos.first?.fileURL.deletingLastPathComponent().path ?? ""
        outputFileExtension = "mp4"
        videoCodec = nil
    }

    var videoCountText: String {
        "\(videos.count) video\(videos.count == 1 ? "" : "s")"
    }

    mutating func applyFormatPreset(_ preset: VideoFormatPreset) {
        outputFileExtension = preset.fileExtension
    }

    mutating func applyDimensionPreset(_ preset: VideoDimensionPreset) {
        widthText = preset.width.map(String.init) ?? ""
        heightText = preset.height.map(String.init) ?? ""
    }

    mutating func applyFPSPreset(_ preset: VideoFPSPreset) {
        fpsText = preset.fps.map { String(format: "%.2f", $0) } ?? ""
    }

    mutating func applyBitratePreset(_ preset: VideoBitratePreset) {
        bitrateText = preset.bitrateKbps.map(String.init) ?? ""
    }

    mutating func applyCodecPreset(_ preset: VideoCodecPreset) {
        videoCodec = preset.codecName
    }

    func makeRequests() throws -> [VideoConversionRequest] {
        let trimmedOutputDirectoryPath = outputDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputDirectoryPath.isEmpty else {
            throw VideoConversionService.ConversionError.invalidOutputPath
        }

        let outputDirectoryURL = URL(fileURLWithPath: trimmedOutputDirectoryPath)
        guard FileManager.default.fileExists(atPath: outputDirectoryURL.path) else {
            throw VideoConversionService.ConversionError.outputDirectoryMissing
        }

        var reservedPaths = Set<String>()
        return videos.map { video in
            VideoConversionRequest(
                inputURL: video.fileURL,
                outputURL: Self.makeOutputURL(
                    for: video,
                    outputDirectoryURL: outputDirectoryURL,
                    outputFileExtension: outputFileExtension,
                    reservedPaths: &reservedPaths
                ),
                width: parsePositiveInt(widthText),
                height: parsePositiveInt(heightText),
                fps: parsePositiveDouble(fpsText),
                bitrateKbps: parsePositiveInt(bitrateText),
                videoCodec: videoCodec,
                sourceDuration: video.duration
            )
        }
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

    private static func makeOutputURL(
        for video: ScannedVideo,
        outputDirectoryURL: URL,
        outputFileExtension: String?,
        reservedPaths: inout Set<String>
    ) -> URL {
        let baseName = video.fileURL.deletingPathExtension().lastPathComponent
        let fileExtension = outputFileExtension ?? video.fileURL.pathExtension
        var index = 1

        while true {
            let suffix = index == 1 ? "_converted" : "_converted_\(index)"
            var candidate = outputDirectoryURL.appendingPathComponent(baseName + suffix)

            if !fileExtension.isEmpty {
                candidate = candidate.appendingPathExtension(fileExtension)
            }

            let standardizedPath = candidate.standardizedFileURL.path
            if !FileManager.default.fileExists(atPath: standardizedPath),
               !reservedPaths.contains(standardizedPath) {
                reservedPaths.insert(standardizedPath)
                return candidate
            }

            index += 1
        }
    }
}

enum BatchConversionItemStatus: String {
    case pending = "Pending"
    case running = "Running"
    case succeeded = "Done"
    case failed = "Failed"
    case stopped = "Stopped"
}

struct BatchConversionQueueItem: Identifiable, Equatable {
    let id: ScannedVideo.ID
    let name: String
    let outputPath: String
    var progress: Double
    var status: BatchConversionItemStatus
    var message: String
}

struct VideoConversionLog: Equatable {
    var phase = "Ready"
    var command = ""
    var output = ""
    var outputPath = ""
    var temporaryOutputPath = ""
    var errorMessage = ""

    var hasDetails: Bool {
        !command.isEmpty ||
            !output.isEmpty ||
            !outputPath.isEmpty ||
            !temporaryOutputPath.isEmpty ||
            !errorMessage.isEmpty
    }

    mutating func appendOutput(_ chunk: String) {
        output.append(chunk)

        let maximumLogLength = 60_000
        if output.count > maximumLogLength {
            output = String(output.suffix(maximumLogLength))
        }
    }
}

enum VideoConversionLogEvent: Sendable {
    case phase(String)
    case command(String)
    case output(String)
    case outputPath(String)
    case temporaryOutputPath(String)
    case error(String)
}

struct VideoFormatPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let fileExtension: String?

    static let presets: [VideoFormatPreset] = [
        VideoFormatPreset(id: "source", title: "Keep Source", fileExtension: nil),
        VideoFormatPreset(id: "mp4", title: "MP4", fileExtension: "mp4"),
        VideoFormatPreset(id: "mov", title: "MOV", fileExtension: "mov"),
        VideoFormatPreset(id: "mkv", title: "MKV", fileExtension: "mkv"),
        VideoFormatPreset(id: "webm", title: "WebM", fileExtension: "webm")
    ]
}

struct VideoDimensionPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let width: Int?
    let height: Int?

    static let presets: [VideoDimensionPreset] = [
        VideoDimensionPreset(id: "source", title: "Keep Source", width: nil, height: nil),
        VideoDimensionPreset(id: "2160p", title: "3840 x 2160", width: 3840, height: 2160),
        VideoDimensionPreset(id: "1440p", title: "2560 x 1440", width: 2560, height: 1440),
        VideoDimensionPreset(id: "1080p", title: "1920 x 1080", width: 1920, height: 1080),
        VideoDimensionPreset(id: "720p", title: "1280 x 720", width: 1280, height: 720),
        VideoDimensionPreset(id: "480p", title: "854 x 480", width: 854, height: 480)
    ]
}

struct VideoFPSPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let fps: Double?

    static let presets: [VideoFPSPreset] = [
        VideoFPSPreset(id: "source", title: "Keep Source", fps: nil),
        VideoFPSPreset(id: "24", title: "24 FPS", fps: 24),
        VideoFPSPreset(id: "30", title: "30 FPS", fps: 30),
        VideoFPSPreset(id: "60", title: "60 FPS", fps: 60)
    ]
}

struct VideoBitratePreset: Identifiable, Hashable {
    let id: String
    let title: String
    let bitrateKbps: Int?

    static let presets: [VideoBitratePreset] = [
        VideoBitratePreset(id: "source", title: "Keep Source", bitrateKbps: nil),
        VideoBitratePreset(id: "1000", title: "1 Mbps", bitrateKbps: 1000),
        VideoBitratePreset(id: "2500", title: "2.5 Mbps", bitrateKbps: 2500),
        VideoBitratePreset(id: "5000", title: "5 Mbps", bitrateKbps: 5000),
        VideoBitratePreset(id: "10000", title: "10 Mbps", bitrateKbps: 10000),
        VideoBitratePreset(id: "20000", title: "20 Mbps", bitrateKbps: 20000)
    ]
}

struct VideoCodecPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let codecName: String?

    static let presets: [VideoCodecPreset] = [
        VideoCodecPreset(id: "auto", title: "Automatic", codecName: nil),
        VideoCodecPreset(id: "h264", title: "H.264 (libx264)", codecName: "libx264"),
        VideoCodecPreset(id: "h265", title: "H.265 (libx265)", codecName: "libx265"),
        VideoCodecPreset(id: "prores", title: "ProRes 422 (prores_ks)", codecName: "prores_ks"),
        VideoCodecPreset(id: "vp9", title: "VP9 (libvpx-vp9)", codecName: "libvpx-vp9"),
        VideoCodecPreset(id: "av1", title: "AV1 (libaom-av1)", codecName: "libaom-av1")
    ]
}

final class VideoConversionController {
    private(set) var process: Process?
    private(set) var isPaused = false

    func attach(_ process: Process) {
        self.process = process
        isPaused = false
    }

    func clear() {
        process = nil
        isPaused = false
    }

    func togglePause() -> Bool {
        guard let process else {
            return false
        }

        if isPaused {
            let didResume = process.resume()
            if didResume {
                isPaused = false
            }
            return didResume
        }

        let didSuspend = process.suspend()
        if didSuspend {
            isPaused = true
        }
        return didSuspend
    }

    func terminate() {
        process?.terminate()
    }
}

struct VideoConversionService {
    enum ConversionError: LocalizedError {
        case missingBinary
        case invalidOutputPath
        case sameInputAndOutput
        case outputDirectoryMissing
        case missingOutputExtension
        case cannotWriteOutput(String)
        case invalidConvertedFile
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
            case .missingOutputExtension:
                return "Choose an output path with a video file extension."
            case .cannotWriteOutput(let message):
                return message
            case .invalidConvertedFile:
                return "ffmpeg finished, but the converted file does not contain a playable video stream."
            case .commandFailed(let message):
                return message
            }
        }
    }

    func convert(
        _ request: VideoConversionRequest,
        controller: VideoConversionController,
        logHandler: @escaping @Sendable (VideoConversionLogEvent) -> Void = { _ in },
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws {
        logHandler(.phase("Preparing"))
        logHandler(.outputPath(request.outputURL.path))

        guard let executableURL = resolveFFmpegURL() else {
            logHandler(.error(ConversionError.missingBinary.localizedDescription))
            throw ConversionError.missingBinary
        }

        guard request.inputURL.standardizedFileURL != request.outputURL.standardizedFileURL else {
            logHandler(.error(ConversionError.sameInputAndOutput.localizedDescription))
            throw ConversionError.sameInputAndOutput
        }

        let outputDirectory = request.outputURL.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: outputDirectory.path) else {
            logHandler(.error(ConversionError.outputDirectoryMissing.localizedDescription))
            throw ConversionError.outputDirectoryMissing
        }
        guard !request.outputURL.pathExtension.isEmpty else {
            logHandler(.error(ConversionError.missingOutputExtension.localizedDescription))
            throw ConversionError.missingOutputExtension
        }

        let accessedInput = request.inputURL.startAccessingSecurityScopedResource()
        let accessedOutputDirectory = outputDirectory.startAccessingSecurityScopedResource()
        defer {
            if accessedOutputDirectory {
                outputDirectory.stopAccessingSecurityScopedResource()
            }
            if accessedInput {
                request.inputURL.stopAccessingSecurityScopedResource()
            }
        }

        let temporaryOutputURL = try makeTemporaryOutputURL(for: request.outputURL)
        logHandler(.temporaryOutputPath(temporaryOutputURL.path))
        let ffmpegRequest = request.replacingOutputURL(temporaryOutputURL)
        defer {
            try? FileManager.default.removeItem(at: temporaryOutputURL)
        }

        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.executableURL = executableURL
        let arguments = makeArguments(for: ffmpegRequest)
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        controller.attach(process)

        logHandler(.command(formatCommand(executablePath: executableURL.path, arguments: arguments)))
        logHandler(.phase("Running ffmpeg"))

        try await run(
            process: process,
            outputPipe: outputPipe,
            errorPipe: errorPipe,
            controller: controller,
            duration: request.sourceDuration,
            logHandler: logHandler,
            progressHandler: progressHandler
        )
        logHandler(.phase("Finalizing output"))
        try validateConvertedFile(at: temporaryOutputURL)
        logHandler(.phase("Saving output"))
        try installConvertedFile(from: temporaryOutputURL, to: request.outputURL)
        logHandler(.phase("Done"))
    }

    private func makeArguments(for request: VideoConversionRequest) -> [String] {
        var arguments = [
            "-hide_banner",
            "-nostats",
            "-progress", "pipe:1",
            "-y",
            "-i", request.inputURL.path
        ]

        arguments += [
            "-map", "0:v:0",
            "-map", "0:a?",
            "-sn",
            "-dn"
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

        let videoCodec = request.videoCodec ?? defaultVideoCodec(for: request.outputURL)
        arguments += ["-c:v", videoCodec]

        if videoCodec == "libx264" {
            arguments += ["-pix_fmt", "yuv420p"]
        }

        if videoCodec == "libx265", isISOBaseMediaContainer(request.outputURL) {
            arguments += ["-tag:v", "hvc1"]
        }

        arguments += defaultAudioArguments(for: request.outputURL)
        arguments += containerArguments(for: request.outputURL)
        arguments.append(request.outputURL.path)

        return arguments
    }

    private func run(
        process: Process,
        outputPipe: Pipe,
        errorPipe: Pipe,
        controller: VideoConversionController,
        duration: Double,
        logHandler: @escaping @Sendable (VideoConversionLogEvent) -> Void,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let durationMicroseconds = duration > 0 ? duration * 1_000_000 : nil
            let progressParser = FFmpegProgressParser(durationMicroseconds: durationMicroseconds)
            let errorOutput = FFmpegOutputBuffer()

            outputPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    return
                }

                for progress in progressParser.consume(data: data) {
                    progressHandler(progress)
                }
            }

            errorPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty,
                      let chunk = String(data: data, encoding: .utf8) else {
                    return
                }

                errorOutput.append(chunk)
                logHandler(.output(chunk))
            }

            process.terminationHandler = { process in
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil
                controller.clear()

                let trimmedErrorOutput = errorOutput.snapshot().trimmingCharacters(in: .whitespacesAndNewlines)

                if process.terminationStatus == 0 {
                    progressHandler(1)
                    continuation.resume(returning: ())
                } else {
                    let message = !trimmedErrorOutput.isEmpty
                        ? summarizeFFmpegError(trimmedErrorOutput)
                        : "ffmpeg exited with status \(process.terminationStatus)."
                    logHandler(.error(message))
                    continuation.resume(throwing: ConversionError.commandFailed(message))
                }
            }

            do {
                try process.run()
            } catch {
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil
                controller.clear()
                logHandler(.error(error.localizedDescription))
                continuation.resume(throwing: error)
            }
        }
    }

    private func makeTemporaryOutputURL(for outputURL: URL) throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideosContentConversions", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        return directoryURL
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(outputURL.pathExtension)
    }

    private func installConvertedFile(from temporaryOutputURL: URL, to outputURL: URL) throws {
        let fileManager = FileManager.default

        do {
            if fileManager.fileExists(atPath: outputURL.path) {
                try fileManager.removeItem(at: outputURL)
            }
            try fileManager.moveItem(at: temporaryOutputURL, to: outputURL)
        } catch {
            throw ConversionError.cannotWriteOutput(
                "Could not save the converted file to \(outputURL.deletingLastPathComponent().path). Choose another output folder or allow access to this folder in macOS Privacy settings."
            )
        }
    }

    private func validateConvertedFile(at url: URL) throws {
        let resourceValues = try url.resourceValues(forKeys: [.fileSizeKey])
        guard (resourceValues.fileSize ?? 0) > 4096 else {
            throw ConversionError.invalidConvertedFile
        }
    }

    private func defaultVideoCodec(for outputURL: URL) -> String {
        switch outputURL.pathExtension.lowercased() {
        case "webm":
            return "libvpx-vp9"
        default:
            return "libx264"
        }
    }

    private func defaultAudioArguments(for outputURL: URL) -> [String] {
        switch outputURL.pathExtension.lowercased() {
        case "webm":
            return ["-c:a", "libopus", "-b:a", "160k"]
        case "mp4", "m4v", "mov":
            return ["-c:a", "aac", "-b:a", "192k"]
        default:
            return ["-c:a", "copy"]
        }
    }

    private func containerArguments(for outputURL: URL) -> [String] {
        switch outputURL.pathExtension.lowercased() {
        case "mp4", "m4v", "mov":
            return ["-movflags", "+faststart"]
        default:
            return []
        }
    }

    private func isISOBaseMediaContainer(_ url: URL) -> Bool {
        ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
    }

    private func summarizeFFmpegError(_ output: String) -> String {
        if output.localizedCaseInsensitiveContains("permission denied") {
            return "ffmpeg could not access one of the selected files or folders. Choose the output location again, or allow this app access to the folder in macOS Privacy settings."
        }

        let lines = output
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .suffix(6)

        return lines.joined(separator: "\n")
    }

    private func formatCommand(executablePath: String, arguments: [String]) -> String {
        ([executablePath] + arguments)
            .map(quoteShellArgument)
            .joined(separator: " ")
    }

    private func quoteShellArgument(_ argument: String) -> String {
        let safeCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+-=/:.,")
        if argument.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return argument
        }

        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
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
    private let durationMicroseconds: Double?
    private var bufferedOutput = ""

    init(durationMicroseconds: Double?) {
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

        guard let durationMicroseconds, durationMicroseconds > 1_000_000 else {
            return nil
        }

        if line.hasPrefix("out_time_us="),
           let value = Double(line.dropFirst("out_time_us=".count)) {
            return clampProgress(elapsedMicroseconds: value)
        }

        if line.hasPrefix("out_time_ms="),
           let value = Double(line.dropFirst("out_time_ms=".count)) {
            let microseconds = value > durationMicroseconds * 10 ? value / 1000 : value
            return clampProgress(elapsedMicroseconds: microseconds)
        }

        if line.hasPrefix("out_time=") {
            let ts = String(line.dropFirst("out_time=".count))
            if let micros = parseTimestampToMicros(ts) {
                return clampProgress(elapsedMicroseconds: micros)
            }
        }

        return nil
    }

    private func clampProgress(elapsedMicroseconds: Double) -> Double {
        guard let durationMicroseconds else {
            return 0
        }

        let denom = max(durationMicroseconds, 1_000_000)
        let ratio = max(0, min(0.999, elapsedMicroseconds / denom))
        return ratio > 0 ? max(ratio, 0.001) : 0
    }

    private func parseTimestampToMicros(_ ts: String) -> Double? {
        let parts = ts.split(separator: ":")
        guard parts.count >= 2 else { return nil }

        var hours = 0.0
        var minutes = 0.0
        var seconds = 0.0

        if parts.count == 3, let parsedHours = Double(parts[0]) {
            hours = parsedHours
        }
        if let parsedMinutes = Double(parts[parts.count - 2]) {
            minutes = parsedMinutes
        }
        if let parsedSeconds = Double(parts[parts.count - 1]) {
            seconds = parsedSeconds
        }

        return ((hours * 3600) + (minutes * 60) + seconds) * 1_000_000
    }
}

private final class FFmpegOutputBuffer {
    private let lock = NSLock()
    private var output = ""

    func append(_ chunk: String) {
        lock.lock()
        output.append(chunk)
        lock.unlock()
    }

    func snapshot() -> String {
        lock.lock()
        let value = output
        lock.unlock()
        return value
    }
}
