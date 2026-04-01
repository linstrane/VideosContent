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
    @Published var isLoading = false
    @Published var statusMessage = "Choose a folder to scan."
    let player = AVPlayer()

    private let scanner = VideoScanner()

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
