import Foundation

struct ScannedVideo: Identifiable, Hashable {
    let id = UUID()
    let fileURL: URL
    let name: String
    let folderPath: String
    let duration: Double
    let width: Int
    let height: Int
    let sizeMB: Double
    let fps: Double
    let bitrate: Double

    var formatText: String {
        let fileExtension = fileURL.pathExtension
        return fileExtension.isEmpty ? "Unknown" : fileExtension.uppercased()
    }

    var resolutionText: String {
        guard width > 0, height > 0 else {
            return "Unknown"
        }

        return "\(width) x \(height)"
    }

    var durationText: String {
        let hours = Int(duration) / 3600
        let minutes = Int(duration) / 60 % 60
        let seconds = Int(duration) % 60
        return String(format: "%02i:%02i:%02i", hours, minutes, seconds)
    }

    var fpsText: String {
        guard fps > 0 else { return "0.00" }
        return String(format: "%.2f", fps)
    }

    var bitrateText: String {
        guard bitrate > 0 else { return "0" }
        return String(format: "%.0f", bitrate / 1000)
    }

    var sizeText: String {
        String(format: "%.1f", sizeMB)
    }

    var pixelCount: Int {
        width * height
    }
}
