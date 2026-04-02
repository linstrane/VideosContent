import Foundation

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
            bitrateKbps: parsePositiveInt(bitrateText)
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

    func convert(_ request: VideoConversionRequest) async throws {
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
        let errorPipe = Pipe()

        process.executableURL = executableURL
        process.arguments = makeArguments(for: request)
        process.standardOutput = Pipe()
        process.standardError = errorPipe

        try await run(process: process, errorPipe: errorPipe)
    }

    private func makeArguments(for request: VideoConversionRequest) -> [String] {
        var arguments = [
            "-hide_banner",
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

    private func run(process: Process, errorPipe: Pipe) async throws {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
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
