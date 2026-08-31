import AVKit
import Cocoa
import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var folderURL: URL?
    @Published var useFFprobe = true
    @Published var sameDurationOnly = false
    @Published var searchText = ""
    @Published private(set) var allVideos: [ScannedVideo] = []
    @Published private(set) var displayedVideos: [ScannedVideo] = []
    @Published var sortOrder: [VideoSort] = [.nameForward]
    @Published var selectedVideoID: ScannedVideo.ID?
    @Published var selectedBatchVideoIDs = Set<ScannedVideo.ID>()
    @Published var pendingDeleteVideo: ScannedVideo?
    @Published var conversionDraft: VideoConversionDraft?
    @Published var conversionProgress: Double?
    @Published var conversionLog = VideoConversionLog()
    @Published var batchConversionDraft: BatchVideoConversionDraft?
    @Published var batchConversionItems: [BatchConversionQueueItem] = []
    @Published var batchConversionProgress: Double?
    @Published var batchConversionLog = VideoConversionLog()
    @Published var renameDraft: VideoRenameDraft?
    @Published var duplicateMatches: [DuplicateMatch] = []
    @Published var containmentMatches: [ClipContainmentMatch] = []
    @Published var detectionStrictness = 0.75
    @Published var isDetectingSimilarVideos = false
    @Published var isConvertingVideo = false
    @Published var isBatchConverting = false
    @Published var isConversionPaused = false
    @Published var isLoading = false
    @Published var statusMessage = "Choose a folder to scan."

    let player = AVPlayer()

    private let scanner = VideoScanner()
    private let duplicateDetector = DuplicateDetector()
    private let conversionService = VideoConversionService()
    private let conversionController = VideoConversionController()
    private var conversionWasStopped = false
    private var batchConversionWasStopped = false

    var selectedVideo: ScannedVideo? {
        displayedVideos.first(where: { $0.id == selectedVideoID })
    }

    var selectedBatchVideos: [ScannedVideo] {
        displayedVideos.filter { selectedBatchVideoIDs.contains($0.id) }
    }

    var selectedBatchVideoCount: Int {
        selectedBatchVideos.count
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
            let previousSelectionURL = selectedVideo?.fileURL
            let videos = try await scanner.scan(folderURL: folderURL, useFFprobe: useFFprobe)
            allVideos = videos
            applyFiltersAndSorting(preferredSelectionURL: previousSelectionURL)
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

    func updateSearchText(_ newSearchText: String) {
        searchText = newSearchText
        applyFiltersAndSorting()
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

    func openVideoExternally(_ video: ScannedVideo) {
        NSWorkspace.shared.open(video.fileURL)
    }

    func confirmDelete(video: ScannedVideo) {
        pendingDeleteVideo = video
    }

    func cancelDelete() {
        pendingDeleteVideo = nil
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
            selectedBatchVideoIDs.remove(video.id)
            duplicateMatches.removeAll { $0.first.id == video.id || $0.second.id == video.id }
            containmentMatches.removeAll { $0.clip.id == video.id || $0.container.id == video.id }
            applyFiltersAndSorting()

            statusMessage = "Moved \(video.name) to Trash."
        } catch {
            pendingDeleteVideo = nil
            statusMessage = "Failed to move \(video.name) to Trash: \(error.localizedDescription)"
        }
    }

    func beginRename(for video: ScannedVideo) {
        renameDraft = VideoRenameDraft(video: video)
    }

    func cancelRename() {
        renameDraft = nil
    }

    func renamePendingVideo() async {
        guard let draft = renameDraft else {
            return
        }

        do {
            let destinationURL = try draft.destinationURL()
            try FileManager.default.moveItem(at: draft.sourceVideo.fileURL, to: destinationURL)
            renameDraft = nil

            if let folderURL, isDescendant(destinationURL, of: folderURL) {
                await refresh(preferredSelectionURL: destinationURL)
            } else {
                await refresh()
            }

            statusMessage = "Renamed \(draft.sourceVideo.name) to \(destinationURL.lastPathComponent)."
        } catch {
            statusMessage = "Rename failed: \(error.localizedDescription)"
        }
    }

    func beginConversion(for video: ScannedVideo) {
        guard !isConvertingVideo && !isBatchConverting else {
            statusMessage = "Finish the current conversion before starting another."
            return
        }

        let draft = VideoConversionDraft(video: video)
        conversionDraft = draft
        conversionProgress = nil
        conversionLog = VideoConversionLog(
            phase: "Ready",
            outputPath: draft.outputPath
        )
        isConversionPaused = false
        conversionWasStopped = false
    }

    func toggleBatchSelection(for video: ScannedVideo) {
        guard !isConvertingVideo && !isBatchConverting else {
            return
        }

        if selectedBatchVideoIDs.contains(video.id) {
            selectedBatchVideoIDs.remove(video.id)
        } else {
            selectedBatchVideoIDs.insert(video.id)
        }
    }

    func selectAllDisplayedVideosForBatch() {
        guard !isConvertingVideo && !isBatchConverting else {
            return
        }

        selectedBatchVideoIDs.formUnion(displayedVideos.map(\.id))
    }

    func clearBatchSelection() {
        guard !isConvertingVideo && !isBatchConverting else {
            return
        }

        selectedBatchVideoIDs.removeAll()
    }

    func beginBatchConversion() {
        guard !isConvertingVideo && !isBatchConverting else {
            statusMessage = "Finish the current conversion before starting another."
            return
        }

        let videos = selectedBatchVideos
        guard !videos.isEmpty else {
            statusMessage = "Select videos to batch convert."
            return
        }

        let defaultOutputDirectory = folderURL ?? videos.first?.fileURL.deletingLastPathComponent()
        batchConversionDraft = BatchVideoConversionDraft(
            videos: videos,
            defaultOutputDirectory: defaultOutputDirectory
        )
        batchConversionItems = []
        batchConversionProgress = nil
        batchConversionLog = VideoConversionLog(
            phase: "Ready",
            outputPath: defaultOutputDirectory?.path ?? ""
        )
        batchConversionWasStopped = false
        isConversionPaused = false
    }

    func cancelBatchConversion() {
        guard !isBatchConverting else {
            return
        }

        batchConversionDraft = nil
        batchConversionItems = []
        batchConversionProgress = nil
        batchConversionLog = VideoConversionLog()
        batchConversionWasStopped = false
        isConversionPaused = false
    }

    func chooseBatchConversionOutputDirectory() {
        guard var draft = batchConversionDraft else {
            return
        }

        let panel = NSOpenPanel()
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: draft.outputDirectoryPath)

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        draft.outputDirectoryPath = url.path
        batchConversionDraft = draft
        batchConversionLog.outputPath = url.path
    }

    func cancelConversion() {
        guard !isConvertingVideo else {
            return
        }

        conversionDraft = nil
        conversionProgress = nil
        conversionLog = VideoConversionLog()
        isConversionPaused = false
        conversionWasStopped = false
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
        conversionLog.outputPath = url.path
    }

    func convertPendingVideo() async {
        guard let draft = conversionDraft, !isConvertingVideo, !isBatchConverting else {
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
        isConversionPaused = false
        conversionWasStopped = false
        conversionProgress = 0
        conversionLog = VideoConversionLog(phase: "Preparing", outputPath: request.outputURL.path)
        statusMessage = "Converting \(draft.sourceVideo.name)..."

        do {
            try await conversionService.convert(
                request,
                controller: conversionController,
                logHandler: { [weak self] event in
                    Task { @MainActor in
                        self?.applyConversionLogEvent(event)
                    }
                },
                progressHandler: { [weak self] progress in
                    Task { @MainActor in
                        guard let self else { return }
                        self.conversionProgress = progress
                        self.statusMessage = "Converting \(draft.sourceVideo.name)... \(Int(progress * 100))%"
                    }
                }
            )

            conversionDraft = nil
            isConvertingVideo = false
            isConversionPaused = false
            conversionProgress = nil

            if let folderURL, isDescendant(request.outputURL, of: folderURL) {
                await refresh(preferredSelectionURL: request.outputURL)
            }

            statusMessage = "Converted \(draft.sourceVideo.name) to \(request.outputURL.lastPathComponent)."
        } catch {
            isConvertingVideo = false
            isConversionPaused = false
            conversionProgress = nil

            if conversionWasStopped {
                statusMessage = "Conversion stopped."
                conversionLog.phase = "Stopped"
            } else {
                statusMessage = "Conversion failed: \(error.localizedDescription)"
                conversionLog.phase = "Failed"
                conversionLog.errorMessage = error.localizedDescription
            }
        }
    }

    func convertBatchPendingVideos() async {
        guard let draft = batchConversionDraft, !isBatchConverting else {
            return
        }

        let requests: [VideoConversionRequest]
        do {
            requests = try draft.makeRequests()
        } catch {
            batchConversionLog.phase = "Failed"
            batchConversionLog.errorMessage = error.localizedDescription
            statusMessage = "Batch conversion failed: \(error.localizedDescription)"
            return
        }

        guard !requests.isEmpty else {
            statusMessage = "Select videos to batch convert."
            return
        }

        isBatchConverting = true
        isConversionPaused = false
        batchConversionWasStopped = false
        batchConversionProgress = 0
        batchConversionItems = zip(draft.videos, requests).map { video, request in
            BatchConversionQueueItem(
                id: video.id,
                name: video.name,
                outputPath: request.outputURL.path,
                progress: 0,
                status: .pending,
                message: ""
            )
        }

        var succeededCount = 0
        var failedCount = 0

        for index in requests.indices {
            if batchConversionWasStopped {
                break
            }

            let video = draft.videos[index]
            let request = requests[index]
            updateBatchConversionItem(
                at: index,
                progress: 0,
                status: .running,
                message: request.outputURL.lastPathComponent
            )
            batchConversionLog = VideoConversionLog(phase: "Preparing", outputPath: request.outputURL.path)
            statusMessage = "Converting \(index + 1) of \(requests.count): \(video.name)..."

            do {
                try await conversionService.convert(
                    request,
                    controller: conversionController,
                    logHandler: { [weak self] event in
                        Task { @MainActor in
                            self?.applyBatchConversionLogEvent(event)
                        }
                    },
                    progressHandler: { [weak self] progress in
                        Task { @MainActor in
                            guard let self else { return }
                            self.updateBatchConversionItem(at: index, progress: progress)
                            self.batchConversionProgress = (Double(index) + progress) / Double(requests.count)
                            self.statusMessage = "Converting \(index + 1) of \(requests.count): \(video.name)... \(Int(progress * 100))%"
                        }
                    }
                )

                succeededCount += 1
                updateBatchConversionItem(
                    at: index,
                    progress: 1,
                    status: .succeeded,
                    message: request.outputURL.lastPathComponent
                )
            } catch {
                if batchConversionWasStopped {
                    updateBatchConversionItem(
                        at: index,
                        progress: batchConversionItemProgress(at: index),
                        status: .stopped,
                        message: "Stopped."
                    )
                    break
                }

                failedCount += 1
                updateBatchConversionItem(
                    at: index,
                    progress: batchConversionItemProgress(at: index),
                    status: .failed,
                    message: error.localizedDescription
                )
                batchConversionLog.phase = "Failed"
                batchConversionLog.errorMessage = error.localizedDescription
            }

            batchConversionProgress = Double(index + 1) / Double(requests.count)
        }

        if batchConversionWasStopped {
            for index in batchConversionItems.indices where batchConversionItems[index].status == .pending {
                updateBatchConversionItem(at: index, status: .stopped, message: "Not started.")
            }
        } else {
            batchConversionProgress = 1
        }

        isBatchConverting = false
        isConversionPaused = false

        if let folderURL {
            let outputDirectoryURL = URL(fileURLWithPath: draft.outputDirectoryPath)
            if isDescendant(outputDirectoryURL, of: folderURL) {
                await refresh()
            }
        }

        if batchConversionWasStopped {
            statusMessage = "Batch conversion stopped. \(succeededCount) finished, \(failedCount) failed."
            batchConversionLog.phase = "Stopped"
        } else {
            statusMessage = "Batch conversion finished: \(succeededCount) converted, \(failedCount) failed."
            if failedCount == 0 {
                batchConversionLog.phase = "Done"
            }
        }
    }

    func toggleConversionPause() async {
        guard isConvertingVideo else {
            return
        }

        guard conversionController.togglePause() else {
            statusMessage = "Unable to change conversion pause state."
            return
        }

        isConversionPaused = conversionController.isPaused
        statusMessage = isConversionPaused ? "Conversion paused." : "Conversion resumed."
    }

    func stopConversion() async {
        guard isConvertingVideo else {
            return
        }

        conversionWasStopped = true
        conversionLog.phase = "Stopping"
        conversionController.terminate()
        statusMessage = "Stopping conversion..."
    }

    func toggleBatchConversionPause() async {
        guard isBatchConverting else {
            return
        }

        guard conversionController.togglePause() else {
            statusMessage = "Unable to change batch conversion pause state."
            return
        }

        isConversionPaused = conversionController.isPaused
        statusMessage = isConversionPaused ? "Batch conversion paused." : "Batch conversion resumed."
    }

    func stopBatchConversion() async {
        guard isBatchConverting else {
            return
        }

        batchConversionWasStopped = true
        batchConversionLog.phase = "Stopping"
        conversionController.terminate()
        statusMessage = "Stopping batch conversion..."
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

        updateSimilarityStatus(analysis)
    }

    func detectVideoAgainstAll(_ video: ScannedVideo) async {
        guard allVideos.count > 1 else {
            duplicateMatches = []
            containmentMatches = []
            statusMessage = "Need at least two videos to compare."
            return
        }

        isDetectingSimilarVideos = true
        statusMessage = "Comparing \(video.name)..."

        let analysis = await duplicateDetector.detectSimilarVideos(
            for: video,
            in: allVideos,
            strictness: detectionStrictness
        )
        duplicateMatches = analysis.duplicates
        containmentMatches = analysis.containedClips
        isDetectingSimilarVideos = false

        updateSimilarityStatus(analysis)
    }

    private func refresh(preferredSelectionURL: URL?) async {
        let previousSelectionURL = selectedVideo?.fileURL
        await refresh()

        if let preferredSelectionURL {
            selectVideo(with: preferredSelectionURL)
        } else if let previousSelectionURL {
            selectVideo(with: previousSelectionURL)
        }
    }

    private func applyFiltersAndSorting(preferredSelectionURL: URL? = nil) {
        var videos = allVideos

        let normalizedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedSearch.isEmpty {
            videos = videos.filter { $0.name.lowercased().contains(normalizedSearch) }
        }

        if sameDurationOnly {
            videos = filterSameDurationVideos(videos)
        }

        displayedVideos = VideoSort.sort(videos, using: sortOrder)
        selectedBatchVideoIDs = selectedBatchVideoIDs.intersection(Set(allVideos.map(\.id)))

        if let preferredSelectionURL,
           let preferred = displayedVideos.first(where: { $0.fileURL == preferredSelectionURL }) {
            selectVideo(id: preferred.id)
            return
        }

        if let selectedVideoID,
           displayedVideos.contains(where: { $0.id == selectedVideoID }) {
            return
        }

        selectVideo(id: displayedVideos.first?.id)
    }

    private func selectVideo(with fileURL: URL) {
        guard let video = displayedVideos.first(where: { $0.fileURL == fileURL }) else {
            return
        }

        selectVideo(id: video.id)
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

    private func updateSimilarityStatus(_ analysis: SimilarVideoAnalysis) {
        if analysis.duplicates.isEmpty && analysis.containedClips.isEmpty {
            statusMessage = "No similar videos found."
        } else {
            statusMessage = "Found \(analysis.duplicates.count) likely duplicate pair\(analysis.duplicates.count == 1 ? "" : "s") and \(analysis.containedClips.count) contained clip match\(analysis.containedClips.count == 1 ? "" : "es")."
        }
    }

    private func applyConversionLogEvent(_ event: VideoConversionLogEvent) {
        switch event {
        case .phase(let phase):
            conversionLog.phase = phase
        case .command(let command):
            conversionLog.command = command
        case .output(let output):
            conversionLog.appendOutput(output)
        case .outputPath(let outputPath):
            conversionLog.outputPath = outputPath
        case .temporaryOutputPath(let temporaryOutputPath):
            conversionLog.temporaryOutputPath = temporaryOutputPath
        case .error(let errorMessage):
            conversionLog.errorMessage = errorMessage
        }
    }

    private func applyBatchConversionLogEvent(_ event: VideoConversionLogEvent) {
        switch event {
        case .phase(let phase):
            batchConversionLog.phase = phase
        case .command(let command):
            batchConversionLog.command = command
        case .output(let output):
            batchConversionLog.appendOutput(output)
        case .outputPath(let outputPath):
            batchConversionLog.outputPath = outputPath
        case .temporaryOutputPath(let temporaryOutputPath):
            batchConversionLog.temporaryOutputPath = temporaryOutputPath
        case .error(let errorMessage):
            batchConversionLog.errorMessage = errorMessage
        }
    }

    private func updateBatchConversionItem(
        at index: Int,
        progress: Double? = nil,
        status: BatchConversionItemStatus? = nil,
        message: String? = nil
    ) {
        guard batchConversionItems.indices.contains(index) else {
            return
        }

        if let progress {
            batchConversionItems[index].progress = progress
        }
        if let status {
            batchConversionItems[index].status = status
        }
        if let message {
            batchConversionItems[index].message = message
        }
    }

    private func batchConversionItemProgress(at index: Int) -> Double {
        guard batchConversionItems.indices.contains(index) else {
            return 0
        }

        return batchConversionItems[index].progress
    }

    private func isDescendant(_ childURL: URL, of parentURL: URL) -> Bool {
        let parentPath = parentURL.standardizedFileURL.path
        let childPath = childURL.standardizedFileURL.path

        return childPath == parentPath || childPath.hasPrefix(parentPath + "/")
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
    case formatForward
    case formatReverse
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
        case .formatForward: return "Format A-Z"
        case .formatReverse: return "Format Z-A"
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
            case .formatForward:
                return lhs.formatText.localizedCaseInsensitiveCompare(rhs.formatText) == .orderedAscending
            case .formatReverse:
                return lhs.formatText.localizedCaseInsensitiveCompare(rhs.formatText) == .orderedDescending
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

struct VideoRenameDraft: Identifiable {
    enum RenameError: LocalizedError {
        case emptyName
        case destinationExists

        var errorDescription: String? {
            switch self {
            case .emptyName:
                return "Enter a file name."
            case .destinationExists:
                return "A file with that name already exists."
            }
        }
    }

    let id = UUID()
    let sourceVideo: ScannedVideo
    var newName: String

    init(video: ScannedVideo) {
        sourceVideo = video
        newName = video.name
    }

    func destinationURL() throws -> URL {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw RenameError.emptyName
        }

        var destinationName = URL(fileURLWithPath: trimmedName).lastPathComponent
        if URL(fileURLWithPath: destinationName).pathExtension.isEmpty,
           !sourceVideo.fileURL.pathExtension.isEmpty {
            destinationName += ".\(sourceVideo.fileURL.pathExtension)"
        }

        let destinationURL = sourceVideo.fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(destinationName)

        if destinationURL.standardizedFileURL == sourceVideo.fileURL.standardizedFileURL {
            return destinationURL
        }

        guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw RenameError.destinationExists
        }

        return destinationURL
    }
}
