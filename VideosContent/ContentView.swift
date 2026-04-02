import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @State private var columnWidths = ColumnWidths()
    @State private var activeResizeColumn: SortColumn?
    @State private var resizeStartWidth: CGFloat?
    @State private var listHasFocus = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            videosPane
            Divider()
            previewPane
        }
        .frame(minWidth: 1200, minHeight: 760)
        .alert(item: Binding(
            get: { appState.pendingDeleteVideo },
            set: { newValue in
                if newValue == nil {
                    appState.cancelDelete()
                }
            }
        )) { video in
            Alert(
                title: Text("Delete Video?"),
                message: Text("Move \(video.name) to the Trash?"),
                primaryButton: .destructive(Text("Delete")) {
                    appState.deletePendingVideo()
                },
                secondaryButton: .cancel {
                    appState.cancelDelete()
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { appState.conversionDraft != nil },
            set: { newValue in
                if !newValue {
                    appState.cancelConversion()
                }
            }
        )) {
            if let draft = appState.conversionDraft {
                VideoConversionSheet(
                    draft: Binding(
                        get: { appState.conversionDraft ?? draft },
                        set: { appState.conversionDraft = $0 }
                    ),
                    isConverting: appState.isConvertingVideo,
                    progress: appState.conversionProgress,
                    onChooseOutput: {
                        appState.chooseConversionDestination()
                    },
                    onCancel: {
                        appState.cancelConversion()
                    },
                    onConvert: {
                        Task {
                            await appState.convertPendingVideo()
                        }
                    }
                )
            }
        }
    }

    private var toolbar: some View {
        HStack(alignment: .top, spacing: 20) {
            HStack(spacing: 14) {
                Button("Folder...") {
                    appState.chooseFolder()
                }

                Button("Detect Similar Videos") {
                    Task {
                        await appState.detectSimilarVideos()
                    }
                }
                .disabled(appState.allVideos.count < 2 || appState.isLoading || appState.isDetectingSimilarVideos)

                Button("Refresh") {
                    Task {
                        await appState.refresh()
                    }
                }
                .disabled(appState.folderURL == nil || appState.isLoading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 18) {
                Toggle("Same Duration", isOn: Binding(
                    get: { appState.sameDurationOnly },
                    set: { newValue in
                        appState.sameDurationOnly = newValue
                        appState.updateSameDurationFilter()
                    }
                ))
                .fixedSize()

                Toggle("Use FFprobe", isOn: Binding(
                    get: { appState.useFFprobe },
                    set: { newValue in
                        appState.useFFprobe = newValue
                        appState.updateFFprobeUsage()
                    }
                ))
                .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 12) {
                Text("Strictness")
                    .foregroundColor(.secondary)

                Slider(value: $appState.detectionStrictness, in: 0 ... 1)
                    .frame(width: 140)

                Text(strictnessLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 10) {
                Text("Sort")
                    .foregroundColor(.secondary)

                Picker("Sort", selection: Binding(
                    get: { appState.sortOrder.first ?? .nameForward },
                    set: { appState.updateSortOrder([$0]) }
                )) {
                    Text(VideoSort.nameForward.title).tag(VideoSort.nameForward)
                    Text(VideoSort.nameReverse.title).tag(VideoSort.nameReverse)
                    Text(VideoSort.durationForward.title).tag(VideoSort.durationForward)
                    Text(VideoSort.durationReverse.title).tag(VideoSort.durationReverse)
                    Text(VideoSort.sizeForward.title).tag(VideoSort.sizeForward)
                    Text(VideoSort.sizeReverse.title).tag(VideoSort.sizeReverse)
                    Text(VideoSort.resolutionForward.title).tag(VideoSort.resolutionForward)
                    Text(VideoSort.resolutionReverse.title).tag(VideoSort.resolutionReverse)
                    Text(VideoSort.pathForward.title).tag(VideoSort.pathForward)
                    Text(VideoSort.pathReverse.title).tag(VideoSort.pathReverse)
                    Text(VideoSort.fpsForward.title).tag(VideoSort.fpsForward)
                    Text(VideoSort.fpsReverse.title).tag(VideoSort.fpsReverse)
                    Text(VideoSort.bitrateForward.title).tag(VideoSort.bitrateForward)
                    Text(VideoSort.bitrateReverse.title).tag(VideoSort.bitrateReverse)
                }
                .frame(width: 220)
            }
            .frame(maxWidth: .infinity, alignment: .center)

            VStack(alignment: .trailing, spacing: 2) {
                Text(appState.folderURL?.path ?? "No folder selected")
                    .font(.callout)
                    .lineLimit(1)
                Text(appState.statusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
    }

    private var duplicateMatchesPane: some View {
        Group {
            if !appState.duplicateMatches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Similar Duplicates")
                            .font(.headline)

                        ForEach(appState.duplicateMatches) { match in
                            HStack(spacing: 10) {
                                Text(match.scoreText)
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .frame(width: 48, alignment: .leading)
                                Text(match.first.name)
                                    .lineLimit(1)
                                Text("vs")
                                    .foregroundColor(.secondary)
                                Text(match.second.name)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .frame(maxHeight: 120)
            }
        }
    }

    private var strictnessLabel: String {
        String(format: "%.0f%%", appState.detectionStrictness * 100)
    }

    private var containmentMatchesPane: some View {
        Group {
            if !appState.containmentMatches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Contained Clips")
                            .font(.headline)

                        ForEach(appState.containmentMatches) { match in
                            HStack(spacing: 10) {
                                Text(match.scoreText)
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .frame(width: 48, alignment: .leading)
                                Text(match.clip.name)
                                    .lineLimit(1)
                                Text("in")
                                    .foregroundColor(.secondary)
                                Text(match.container.name)
                                    .lineLimit(1)
                                Text("@ \(match.startTimeText)")
                                    .foregroundColor(.secondary)
                            }
                            .font(.caption)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .frame(maxHeight: 140)
            }
        }
    }

    private var videosPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Videos")
                .font(.headline)

            headerRow

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 6) {
                        if appState.displayedVideos.isEmpty && !appState.isLoading {
                            Text("Choose a folder to load video metadata.")
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 24)
                        }

                        ForEach(appState.displayedVideos) { video in
                        VideoRow(
                            video: video,
                            columnWidths: columnWidths,
                            isSelected: appState.selectedVideoID == video.id,
                            onSelect: {
                                appState.selectVideo(id: video.id)
                                listHasFocus = true
                            },
                            onConvert: {
                                appState.beginConversion(for: video)
                            },
                            onDelete: {
                                appState.confirmDelete(video: video)
                            }
                        )
                            .id(video.id)
                        }
                    }
                }
                .focusable()
                .onAppear {
                    listHasFocus = true
                }
                .onMoveCommand { direction in
                    handleMoveCommand(direction, proxy: proxy)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .layoutPriority(1)
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            headerButton("File Name", alignment: .leading, column: .name)
            headerButton("Path", alignment: .leading, column: .path)
            headerButton("Duration", alignment: .leading, column: .duration)
            headerButton("Size", alignment: .trailing, column: .size)
            headerButton("Resolution", alignment: .leading, column: .resolution)
            headerButton("FPS", alignment: .trailing, column: .fps)
            headerButton("Bitrate", alignment: .trailing, column: .bitrate)
            headerLabel("Convert", width: columnWidths.convert)
            headerLabel("Delete", width: columnWidths.delete)
        }
        .font(.caption)
        .foregroundColor(.secondary)
    }

    private func headerButton(_ text: String, alignment: Alignment, column: SortColumn) -> some View {
        Button(action: {
            appState.updateSortOrder([nextSort(for: column)])
        }) {
            HStack(spacing: 4) {
                if alignment == .trailing {
                    Spacer(minLength: 0)
                }

                Text(text)

                if let indicator = sortIndicator(for: column) {
                    Text(indicator)
                }

                if alignment == .leading {
                    Spacer(minLength: 0)
                }
            }
            .padding(.trailing, 8)
            .frame(width: columnWidths.width(for: column), alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .overlay(resizeHandle(for: column), alignment: .trailing)
    }

    private func headerLabel(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .frame(width: width, alignment: .center)
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Preview")
                .font(.headline)
                .padding(.top, 10)

            HStack(alignment: .top, spacing: 24) {
                PlayerView(player: appState.player)
                    .frame(width: 520, height: 300)
                    .background(Color.black.opacity(0.85))
                    .cornerRadius(12)

                metadataPane

                similarVideosInfoPane
            }

            Spacer()
        }
        .padding(16)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metadataView(_ video: ScannedVideo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            metadataRow("File", value: video.name)
            metadataRow("Folder", value: video.folderPath)
            metadataRow("Duration", value: video.durationText)
            metadataRow("Resolution", value: video.resolutionText)
            metadataRow("FPS", value: video.fpsText)
            metadataRow("Bitrate", value: "\(video.bitrateText) kb/s")
            metadataRow("Size", value: "\(video.sizeText) MB")
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)
            Text(value)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var metadataPane: some View {
        Group {
            if let video = appState.selectedVideo {
                metadataView(video)
            } else {
                Text("Select a video to preview it.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: 360, alignment: .topLeading)
    }

    private var similarVideosInfoPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Similar Videos Info")
                .font(.headline)

            if appState.duplicateMatches.isEmpty && appState.containmentMatches.isEmpty {
                Text("No similarity analysis results yet.")
                    .foregroundColor(.secondary)
            } else {
                duplicateMatchesPane
                containmentMatchesPane
            }
        }
        .frame(minWidth: 360, maxWidth: .infinity, alignment: .topLeading)
    }

    private func resizeHandle(for column: SortColumn) -> some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.25))
            .frame(width: 4)
            .padding(.vertical, -6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if activeResizeColumn != column {
                            activeResizeColumn = column
                            resizeStartWidth = columnWidths.width(for: column)
                        }

                        guard let startWidth = resizeStartWidth else {
                            return
                        }

                        columnWidths.setWidth(
                            max(minimumWidth(for: column), startWidth + value.translation.width),
                            for: column
                        )
                    }
                    .onEnded { _ in
                        activeResizeColumn = nil
                        resizeStartWidth = nil
                    }
            )
    }

    private func minimumWidth(for column: SortColumn) -> CGFloat {
        switch column {
        case .name:
            return 180
        case .path:
            return 220
        case .duration:
            return 90
        case .size:
            return 70
        case .resolution:
            return 100
        case .fps:
            return 70
        case .bitrate:
            return 80
        }
    }

    private func nextSort(for column: SortColumn) -> VideoSort {
        let current = appState.sortOrder.first

        switch column {
        case .name:
            return current == .nameForward ? .nameReverse : .nameForward
        case .path:
            return current == .pathForward ? .pathReverse : .pathForward
        case .duration:
            return current == .durationForward ? .durationReverse : .durationForward
        case .size:
            return current == .sizeForward ? .sizeReverse : .sizeForward
        case .resolution:
            return current == .resolutionForward ? .resolutionReverse : .resolutionForward
        case .fps:
            return current == .fpsForward ? .fpsReverse : .fpsForward
        case .bitrate:
            return current == .bitrateForward ? .bitrateReverse : .bitrateForward
        }
    }

    private func sortIndicator(for column: SortColumn) -> String? {
        switch (column, appState.sortOrder.first) {
        case (.name, .nameForward), (.path, .pathForward), (.duration, .durationForward),
            (.size, .sizeForward), (.resolution, .resolutionForward), (.fps, .fpsForward),
            (.bitrate, .bitrateForward):
            return "▲"
        case (.name, .nameReverse), (.path, .pathReverse), (.duration, .durationReverse),
            (.size, .sizeReverse), (.resolution, .resolutionReverse), (.fps, .fpsReverse),
            (.bitrate, .bitrateReverse):
            return "▼"
        default:
            return nil
        }
    }

    private func handleMoveCommand(_ direction: MoveCommandDirection, proxy: ScrollViewProxy) {
        guard !appState.displayedVideos.isEmpty else {
            return
        }

        let currentIndex = appState.displayedVideos.firstIndex { $0.id == appState.selectedVideoID } ?? 0
        let nextIndex: Int

        switch direction {
        case .up:
            nextIndex = max(0, currentIndex - 1)
        case .down:
            nextIndex = min(appState.displayedVideos.count - 1, currentIndex + 1)
        default:
            return
        }

        let nextVideo = appState.displayedVideos[nextIndex]
        appState.selectVideo(id: nextVideo.id)

        withAnimation {
            proxy.scrollTo(nextVideo.id, anchor: .center)
        }
    }
}

private enum SortColumn {
    case name
    case path
    case duration
    case size
    case resolution
    case fps
    case bitrate
}

private struct VideoRow: View {
    let video: ScannedVideo
    let columnWidths: ColumnWidths
    let isSelected: Bool
    let onSelect: () -> Void
    let onConvert: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                HStack(spacing: 8) {
                    cell(video.name, width: columnWidths.fileName, alignment: .leading)
                    cell(video.folderPath, width: columnWidths.path, alignment: .leading)
                    cell(video.durationText, width: columnWidths.duration, alignment: .leading)
                    cell(video.sizeText, width: columnWidths.size, alignment: .trailing)
                    cell(video.resolutionText, width: columnWidths.resolution, alignment: .leading)
                    cell(video.fpsText, width: columnWidths.fps, alignment: .trailing)
                    cell(video.bitrateText, width: columnWidths.bitrate, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: onConvert) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .frame(width: columnWidths.convert)
            }
            .buttonStyle(BorderlessButtonStyle())
            .help("Convert Video")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .frame(width: columnWidths.delete)
            }
            .buttonStyle(BorderlessButtonStyle())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .cornerRadius(8)
    }

    private func cell(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(text)
            .lineLimit(1)
            .frame(width: width, alignment: alignment)
    }
}

private struct ColumnWidths {
    var fileName: CGFloat = 420
    var path: CGFloat = 520
    var duration: CGFloat = 110
    var size: CGFloat = 80
    var resolution: CGFloat = 120
    var fps: CGFloat = 80
    var bitrate: CGFloat = 90
    var convert: CGFloat = 64
    var delete: CGFloat = 56

    func width(for column: SortColumn) -> CGFloat {
        switch column {
        case .name:
            return fileName
        case .path:
            return path
        case .duration:
            return duration
        case .size:
            return size
        case .resolution:
            return resolution
        case .fps:
            return fps
        case .bitrate:
            return bitrate
        }
    }

    mutating func setWidth(_ width: CGFloat, for column: SortColumn) {
        switch column {
        case .name:
            fileName = width
        case .path:
            path = width
        case .duration:
            duration = width
        case .size:
            size = width
        case .resolution:
            resolution = width
        case .fps:
            fps = width
        case .bitrate:
            bitrate = width
        }
    }
}

private struct VideoConversionSheet: View {
    @Binding var draft: VideoConversionDraft
    let isConverting: Bool
    let progress: Double?
    let onChooseOutput: () -> Void
    let onCancel: () -> Void
    let onConvert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Convert Video")
                .font(.headline)

            Text(draft.sourceVideo.name)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: 16) {
                conversionField("Width", text: $draft.widthText)
                conversionField("Height", text: $draft.heightText)
                conversionField("FPS", text: $draft.fpsText)
                conversionField("Bitrate kb/s", text: $draft.bitrateText)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Output")
                    .foregroundColor(.secondary)

                HStack(spacing: 10) {
                    TextField("Output Path", text: $draft.outputPath)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .disabled(isConverting)

                    Button("Choose...") {
                        onChooseOutput()
                    }
                    .disabled(isConverting)
                }
            }

            Text("Clear a field to keep the source value.")
                .font(.caption)
                .foregroundColor(.secondary)

            if let progress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Progress")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }

                    ProgressView(value: progress, total: 1)
                }
            }

            HStack {
                Spacer()

                Button("Cancel") {
                    onCancel()
                }
                .disabled(isConverting)

                Button(isConverting ? "Converting..." : "Convert") {
                    onConvert()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isConverting)
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    private func conversionField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .foregroundColor(.secondary)
            TextField(title, text: text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .disabled(isConverting)
                .frame(width: 120)
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
    }
}
