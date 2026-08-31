import AVFoundation
import AppKit
import CryptoKit
import Foundation

actor ThumbnailStore {
    static let shared = ThumbnailStore()

    private let cacheDirectory: URL

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        cacheDirectory = base
            .appendingPathComponent("VideosContent", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
    }

    func thumbnailData(for video: ScannedVideo, maxPixelSize: CGFloat) async -> Data? {
        let fileURL = cacheFileURL(for: video)

        if let cached = try? Data(contentsOf: fileURL) {
            return cached
        }

        guard let data = generateThumbnailData(for: video, maxPixelSize: maxPixelSize) else {
            return nil
        }

        store(data, at: fileURL)
        return data
    }

    private func generateThumbnailData(for video: ScannedVideo, maxPixelSize: CGFloat) -> Data? {
        let asset = AVURLAsset(url: video.fileURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)

        let time: CMTime = video.duration > 1
            ? CMTime(seconds: min(video.duration * 0.1, 5), preferredTimescale: 600)
            : .zero

        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else {
            return nil
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    private func store(_ data: Data, at fileURL: URL) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Cache failures should never block thumbnail display.
        }
    }

    private func cacheFileURL(for video: ScannedVideo) -> URL {
        let key = "\(video.fileURL.standardizedFileURL.path)|\(video.sizeMB)"
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(hex).appendingPathExtension("jpg")
    }
}
