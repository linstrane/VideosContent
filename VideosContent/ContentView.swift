import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @State private var columnWidths = ColumnWidths()
    @State private var activeResizeColumn: SortColumn?
    @State private var resizeStartWidth: CGFloat?
    @State private var listHasFocus = false
    @State private var isShowingStrictnessPopover = false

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
                    isPaused: appState.isConversionPaused,
                    progress: appState.conversionProgress,
                    statusMessage: appState.statusMessage,
                    conversionLog: appState.conversionLog,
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
                    },
                    onPauseOrResume: {
                        Task {
                            await appState.toggleConversionPause()
                        }
                    },
                    onStop: {
                        Task {
                            await appState.stopConversion()
                        }
                    }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { appState.batchConversionDraft != nil },
            set: { newValue in
                if !newValue {
                    appState.cancelBatchConversion()
                }
            }
        )) {
            if let draft = appState.batchConversionDraft {
                BatchVideoConversionSheet(
                    draft: Binding(
                        get: { appState.batchConversionDraft ?? draft },
                        set: { appState.batchConversionDraft = $0 }
                    ),
                    items: appState.batchConversionItems,
                    isConverting: appState.isBatchConverting,
                    isPaused: appState.isConversionPaused,
                    progress: appState.batchConversionProgress,
                    statusMessage: appState.statusMessage,
                    conversionLog: appState.batchConversionLog,
                    onChooseOutputDirectory: {
                        appState.chooseBatchConversionOutputDirectory()
                    },
                    onCancel: {
                        appState.cancelBatchConversion()
                    },
                    onConvert: {
                        Task {
                            await appState.convertBatchPendingVideos()
                        }
                    },
                    onPauseOrResume: {
                        Task {
                            await appState.toggleBatchConversionPause()
                        }
                    },
                    onStop: {
                        Task {
                            await appState.stopBatchConversion()
                        }
                    }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { appState.renameDraft != nil },
            set: { newValue in
                if !newValue {
                    appState.cancelRename()
                }
            }
        )) {
            if let draft = appState.renameDraft {
                VideoRenameSheet(
                    draft: Binding(
                        get: { appState.renameDraft ?? draft },
                        set: { appState.renameDraft = $0 }
                    ),
                    onCancel: {
                        appState.cancelRename()
                    },
                    onRename: {
                        Task {
                            await appState.renamePendingVideo()
                        }
                    }
                )
            }
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Button("Folder...") {
                    appState.chooseFolder()
                }

                HStack(spacing: 4) {
                    Button("Detect Similar Videos") {
                        Task {
                            await appState.detectSimilarVideos()
                        }
                    }
                    .disabled(appState.allVideos.count < 2 || appState.isLoading || appState.isDetectingSimilarVideos)

                    Button {
                        isShowingStrictnessPopover = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .buttonStyle(.borderless)
                    .help("Similarity detection strictness")
                    .popover(isPresented: $isShowingStrictnessPopover) {
                        strictnessPopoverContent
                    }
                }

                Button("Refresh") {
                    Task {
                        await appState.refresh()
                    }
                }
                .disabled(appState.folderURL == nil || appState.isLoading)

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(appState.folderURL?.path ?? "No folder selected")
                        .font(.callout)
                        .lineLimit(1)
                    Text(appState.statusMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 18) {
                searchField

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

                Spacer()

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
                        Text(VideoSort.formatForward.title).tag(VideoSort.formatForward)
                        Text(VideoSort.formatReverse.title).tag(VideoSort.formatReverse)
                        Text(VideoSort.pathForward.title).tag(VideoSort.pathForward)
                        Text(VideoSort.pathReverse.title).tag(VideoSort.pathReverse)
                        Text(VideoSort.fpsForward.title).tag(VideoSort.fpsForward)
                        Text(VideoSort.fpsReverse.title).tag(VideoSort.fpsReverse)
                        Text(VideoSort.bitrateForward.title).tag(VideoSort.bitrateForward)
                        Text(VideoSort.bitrateReverse.title).tag(VideoSort.bitrateReverse)
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            }
        }
        .padding(16)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)

            TextField("Search file name", text: Binding(
                get: { appState.searchText },
                set: { appState.updateSearchText($0) }
            ))
            .textFieldStyle(.plain)

            if !appState.searchText.isEmpty {
                Button {
                    appState.updateSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
        )
        .frame(width: 240)
    }

    private var strictnessPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Similarity Strictness")
                .font(.headline)

            HStack(spacing: 12) {
                Slider(value: $appState.detectionStrictness, in: 0 ... 1)
                    .frame(width: 160)

                Text(strictnessLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .leading)
            }
            .frame(width: 220)

            Text("Higher strictness reduces false positives when detecting duplicate or contained videos.")
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 220, alignment: .leading)
        }
        .padding()
    }

    private var duplicateMatchesPane: some View {
        Group {
            if !appState.duplicateMatches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Similar Duplicates")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(appState.duplicateMatches) { match in
                                MatchPairRow(
                                    scoreText: match.scoreText,
                                    firstName: match.first.name,
                                    secondName: match.second.name,
                                    connector: "vs",
                                    trailingText: nil,
                                    onSelectFirst: { appState.selectVideo(id: match.first.id) },
                                    onSelectSecond: { appState.selectVideo(id: match.second.id) },
                                    onDeleteFirst: { appState.confirmDelete(video: match.first) },
                                    onDeleteSecond: { appState.confirmDelete(video: match.second) }
                                )
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)
                    }
                    .frame(maxHeight: 120)
                }
                .background(Color.secondary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var strictnessLabel: String {
        String(format: "%.0f%%", appState.detectionStrictness * 100)
    }

    private var containmentMatchesPane: some View {
        Group {
            if !appState.containmentMatches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Contained Clips")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(appState.containmentMatches) { match in
                                MatchPairRow(
                                    scoreText: match.scoreText,
                                    firstName: match.clip.name,
                                    secondName: match.container.name,
                                    connector: "in",
                                    trailingText: "@ \(match.startTimeText)",
                                    onSelectFirst: { appState.selectVideo(id: match.clip.id) },
                                    onSelectSecond: { appState.selectVideo(id: match.container.id) },
                                    onDeleteFirst: { appState.confirmDelete(video: match.clip) },
                                    onDeleteSecond: { appState.confirmDelete(video: match.container) }
                                )
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 8)
                    }
                    .frame(maxHeight: 140)
                }
                .background(Color.secondary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private struct MatchPairRow: View {
        let scoreText: String
        let firstName: String
        let secondName: String
        let connector: String
        let trailingText: String?
        let onSelectFirst: () -> Void
        let onSelectSecond: () -> Void
        let onDeleteFirst: () -> Void
        let onDeleteSecond: () -> Void

        @State private var isHovering = false

        var body: some View {
            HStack(spacing: 6) {
                Text(scoreText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 40, alignment: .leading)

                nameButton(firstName, action: onSelectFirst)
                deleteButton(action: onDeleteFirst)

                Text(connector)
                    .font(.caption)
                    .foregroundColor(.secondary)

                nameButton(secondName, action: onSelectSecond)
                deleteButton(action: onDeleteSecond)

                if let trailingText {
                    Text(trailingText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isHovering ? Color.secondary.opacity(0.12) : Color.clear)
            )
            .onHover { isHovering = $0 }
        }

        private func nameButton(_ name: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(name)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundColor(.accentColor)
            }
            .buttonStyle(PlainButtonStyle())
            .help("Select and preview \(name)")
        }

        private func deleteButton(action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: "trash")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(BorderlessButtonStyle())
            .help("Move to Trash")
        }
    }

    private var videosPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if appState.selectedBatchVideoCount > 0 {
                    Text("\(appState.selectedBatchVideoCount) selected")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button("Select All Visible") {
                    appState.selectAllDisplayedVideosForBatch()
                }
                .disabled(appState.displayedVideos.isEmpty || appState.isConvertingVideo || appState.isBatchConverting)

                Button("Clear Selection") {
                    appState.clearBatchSelection()
                }
                .disabled(appState.selectedBatchVideoCount == 0 || appState.isConvertingVideo || appState.isBatchConverting)

                Button("Convert Selected...") {
                    appState.beginBatchConversion()
                }
                .disabled(appState.selectedBatchVideoCount == 0 || appState.isConvertingVideo || appState.isBatchConverting)
            }
            .overlay(
                Text("Videos")
                    .font(.headline),
                alignment: .center
            )

            VStack(spacing: 0) {
                headerRow

                if appState.isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 6) {
                            if appState.displayedVideos.isEmpty {
                                if appState.isLoading {
                                    VStack(spacing: 10) {
                                        ProgressView()
                                        Text(appState.statusMessage)
                                            .foregroundColor(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.top, 40)
                                } else {
                                    Text("Choose a folder to load video metadata.")
                                        .foregroundColor(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.top, 24)
                                }
                            }

                            ForEach(appState.displayedVideos) { video in
                            VideoRow(
                                video: video,
                                columnWidths: columnWidths,
                                isSelected: appState.selectedVideoID == video.id,
                                isBatchSelected: appState.selectedBatchVideoIDs.contains(video.id),
                                isBatchSelectionDisabled: appState.isConvertingVideo || appState.isBatchConverting,
                                isConversionDisabled: appState.isConvertingVideo || appState.isBatchConverting,
                                onSelect: {
                                    appState.selectVideo(id: video.id)
                                    listHasFocus = true
                                },
                                onToggleBatchSelection: {
                                    appState.toggleBatchSelection(for: video)
                                },
                                onOpenFull: {
                                    appState.openVideoExternally(video)
                                },
                                onRename: {
                                    appState.beginRename(for: video)
                                },
                                onCompare: {
                                    Task {
                                        await appState.detectVideoAgainstAll(video)
                                    }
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
                        .padding(.top, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(.leading, 48)
        .padding(.trailing, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .layoutPriority(1)
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            headerLabel("", width: columnWidths.batchSelect)
            headerLabel("", width: columnWidths.thumbnail)
            headerButton("File Name", column: .name)
            headerButton("Path", column: .path)
            headerButton("Duration", column: .duration)
            headerButton("Size", column: .size)
            headerButton("Resolution", column: .resolution)
            headerButton("Format", column: .format)
            headerButton("FPS", column: .fps)
            headerButton("Bitrate", column: .bitrate)
            headerLabel("Actions", width: actionsColumnWidth)
        }
        .font(.caption.weight(.medium))
        .foregroundColor(.secondary)
        .padding(.horizontal, 24)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.08))
        .overlay(
            Rectangle()
                .fill(Color.secondary.opacity(0.25))
                .frame(height: 1),
            alignment: .bottom
        )
    }

    private var actionsColumnWidth: CGFloat {
        columnWidths.rename + columnWidths.compare + columnWidths.convert + columnWidths.delete + 24
    }

    private func headerButton(_ text: String, column: SortColumn) -> some View {
        Button(action: {
            appState.updateSortOrder([nextSort(for: column)])
        }) {
            HStack(spacing: 4) {
                Text(text)

                if let indicator = sortIndicator(for: column) {
                    Text(indicator)
                }

                Spacer(minLength: 0)
            }
            .padding(.trailing, 8)
            .frame(width: columnWidths.width(for: column), alignment: .leading)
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
            return 92
        case .format:
            return 60
        case .fps:
            return 56
        case .bitrate:
            return 68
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
        case .format:
            return current == .formatForward ? .formatReverse : .formatForward
        case .fps:
            return current == .fpsForward ? .fpsReverse : .fpsForward
        case .bitrate:
            return current == .bitrateForward ? .bitrateReverse : .bitrateForward
        }
    }

    private func sortIndicator(for column: SortColumn) -> String? {
        switch (column, appState.sortOrder.first) {
        case (.name, .nameForward), (.path, .pathForward), (.duration, .durationForward),
            (.size, .sizeForward), (.resolution, .resolutionForward), (.format, .formatForward), (.fps, .fpsForward),
            (.bitrate, .bitrateForward):
            return "▲"
        case (.name, .nameReverse), (.path, .pathReverse), (.duration, .durationReverse),
            (.size, .sizeReverse), (.resolution, .resolutionReverse), (.format, .formatReverse), (.fps, .fpsReverse),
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
    case format
    case fps
    case bitrate
}

private struct VideoRow: View {
    let video: ScannedVideo
    let columnWidths: ColumnWidths
    let isSelected: Bool
    let isBatchSelected: Bool
    let isBatchSelectionDisabled: Bool
    let isConversionDisabled: Bool
    let onSelect: () -> Void
    let onToggleBatchSelection: () -> Void
    let onOpenFull: () -> Void
    let onRename: () -> Void
    let onCompare: () -> Void
    let onConvert: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    private var showsRowActions: Bool {
        isHovering || isSelected
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleBatchSelection) {
                Image(systemName: isBatchSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundColor(isBatchSelected ? .accentColor : .secondary)
                    .frame(width: columnWidths.batchSelect)
            }
            .buttonStyle(BorderlessButtonStyle())
            .disabled(isBatchSelectionDisabled)
            .help(isBatchSelected ? "Remove from batch selection" : "Add to batch selection")

            Button(action: onSelect) {
                HStack(spacing: 8) {
                    ThumbnailView(video: video, width: columnWidths.thumbnail, height: 40)
                    cell(video.name, width: columnWidths.fileName, alignment: .leading)
                    cell(video.folderPath, width: columnWidths.path, alignment: .leading)
                    cell(video.durationText, width: columnWidths.duration, alignment: .leading)
                    cell(video.sizeText, width: columnWidths.size, alignment: .trailing)
                    cell(video.resolutionText, width: columnWidths.resolution, alignment: .leading)
                    cell(video.formatText, width: columnWidths.format, alignment: .leading)
                    cell(video.fpsText, width: columnWidths.fps, alignment: .trailing)
                    cell(video.bitrateText, width: columnWidths.bitrate, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .help("Click to select and preview. Double-click to open in your default video player.")
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    onOpenFull()
                }
            )

            Button(action: onRename) {
                Image(systemName: "pencil")
                    .frame(width: columnWidths.rename)
            }
            .buttonStyle(BorderlessButtonStyle())
            .help("Rename Video")
            .opacity(showsRowActions ? 1 : 0)
            .allowsHitTesting(showsRowActions)

            Button(action: onCompare) {
                Image(systemName: "square.split.2x1")
                    .frame(width: columnWidths.compare)
            }
            .buttonStyle(BorderlessButtonStyle())
            .help("Compare With Other Videos")
            .opacity(showsRowActions ? 1 : 0)
            .allowsHitTesting(showsRowActions)

            Button(action: onConvert) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .frame(width: columnWidths.convert)
            }
            .buttonStyle(BorderlessButtonStyle())
            .help("Convert Video")
            .disabled(isConversionDisabled)
            .opacity(showsRowActions ? 1 : 0)
            .allowsHitTesting(showsRowActions)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .frame(width: columnWidths.delete)
            }
            .buttonStyle(BorderlessButtonStyle())
            .opacity(showsRowActions ? 1 : 0)
            .allowsHitTesting(showsRowActions)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .cornerRadius(8)
        .animation(.easeInOut(duration: 0.12), value: showsRowActions)
        .onHover { hovering in
            isHovering = hovering
        }
        .contextMenu {
            Button("Open in Default Player", action: onOpenFull)
            Button("Rename...", action: onRename)
            Button("Compare With Other Videos", action: onCompare)
            Button("Convert...", action: onConvert)
                .disabled(isConversionDisabled)
            Divider()
            Button("Move to Trash", action: onDelete)
        }
    }

    private func cell(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(text)
            .lineLimit(1)
            .frame(width: width, alignment: alignment)
    }
}

private struct ThumbnailView: View {
    let video: ScannedVideo
    let width: CGFloat
    let height: CGFloat

    @State private var imageData: Data?
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.secondary.opacity(0.12))

            if let imageData, let nsImage = NSImage(data: imageData) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "film")
                    .foregroundColor(.secondary)
                    .font(.system(size: height * 0.4))
            }
        }
        .frame(width: width, height: height)
        .onAppear {
            startLoadingIfNeeded()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
    }

    private func startLoadingIfNeeded() {
        guard imageData == nil, loadTask == nil else {
            return
        }

        let requestedVideo = video
        loadTask = Task.detached(priority: .utility) {
            let data = await ThumbnailStore.shared.thumbnailData(for: requestedVideo, maxPixelSize: 240)
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run {
                imageData = data
            }
        }
    }
}

private struct ColumnWidths {
    var batchSelect: CGFloat = 28
    var thumbnail: CGFloat = 70
    var fileName: CGFloat = 420
    var path: CGFloat = 520
    var duration: CGFloat = 110
    var size: CGFloat = 80
    var resolution: CGFloat = 104
    var format: CGFloat = 64
    var fps: CGFloat = 60
    var bitrate: CGFloat = 70
    var rename: CGFloat = 44
    var compare: CGFloat = 52
    var convert: CGFloat = 52
    var delete: CGFloat = 44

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
        case .format:
            return format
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
        case .format:
            format = width
        case .fps:
            fps = width
        case .bitrate:
            bitrate = width
        }
    }
}

private enum ConversionControlsLayout {
    static let fieldWidth: CGFloat = 120
    static let columnSpacing: CGFloat = 16
    static let formatWidth: CGFloat = 120
    static let dimensionWidth = (fieldWidth * 2) + columnSpacing
    static let codecWidth: CGFloat = 180
}

private struct VideoConversionSheet: View {
    @Binding var draft: VideoConversionDraft
    let isConverting: Bool
    let isPaused: Bool
    let progress: Double?
    let statusMessage: String
    let conversionLog: VideoConversionLog
    let onChooseOutput: () -> Void
    let onCancel: () -> Void
    let onConvert: () -> Void
    let onPauseOrResume: () -> Void
    let onStop: () -> Void
    @State private var selectedFormatPresetID = VideoFormatPreset.presets.first?.id ?? ""
    @State private var selectedDimensionPresetID = VideoDimensionPreset.presets.first?.id ?? ""
    @State private var selectedFPSPresetID = VideoFPSPreset.presets.first?.id ?? ""
    @State private var selectedBitratePresetID = VideoBitratePreset.presets.first?.id ?? ""
    @State private var selectedCodecPresetID = VideoCodecPreset.presets.first?.id ?? ""
    @State private var isShowingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Convert Video")
                .font(.headline)

            Text(draft.sourceVideo.name)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: ConversionControlsLayout.columnSpacing) {
                presetPicker(
                    title: "Format",
                    selection: $selectedFormatPresetID,
                    presets: VideoFormatPreset.presets,
                    width: ConversionControlsLayout.formatWidth
                )
                presetPicker(
                    title: "Dimension",
                    selection: $selectedDimensionPresetID,
                    presets: VideoDimensionPreset.presets,
                    width: ConversionControlsLayout.dimensionWidth
                )
                presetPicker(
                    title: "FPS",
                    selection: $selectedFPSPresetID,
                    presets: VideoFPSPreset.presets,
                    width: ConversionControlsLayout.fieldWidth
                )
                presetPicker(
                    title: "Bitrate",
                    selection: $selectedBitratePresetID,
                    presets: VideoBitratePreset.presets,
                    width: ConversionControlsLayout.fieldWidth
                )
                presetPicker(
                    title: "Codec",
                    selection: $selectedCodecPresetID,
                    presets: VideoCodecPreset.presets,
                    width: ConversionControlsLayout.codecWidth
                )
            }

            HStack(spacing: ConversionControlsLayout.columnSpacing) {
                Color.clear
                    .frame(width: ConversionControlsLayout.formatWidth, height: 1)
                conversionField("Width", text: $draft.widthText)
                conversionField("Height", text: $draft.heightText)
                conversionField("FPS", text: $draft.fpsText)
                conversionField("Bitrate kb/s", text: $draft.bitrateText)
                Color.clear
                    .frame(width: ConversionControlsLayout.codecWidth, height: 1)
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
            
            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(statusMessage.contains("failed") ? .red : .secondary)
            }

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

            conversionDetailsPanel

            HStack {
                Spacer()

                Button("Cancel") {
                    onCancel()
                }
                .disabled(isConverting)

                if isConverting {
                    Button(isPaused ? "Resume" : "Pause") {
                        onPauseOrResume()
                    }

                    Button("Stop") {
                        onStop()
                    }
                }

                Button(isConverting ? "Converting..." : "Convert") {
                    onConvert()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isConverting)
            }
        }
        .padding(20)
        .frame(width: 1000)
        .onChange(of: selectedFormatPresetID) { presetID in
            guard let preset = VideoFormatPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyFormatPreset(preset)
        }
        .onChange(of: selectedDimensionPresetID) { presetID in
            guard let preset = VideoDimensionPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyDimensionPreset(preset)
        }
        .onChange(of: selectedFPSPresetID) { presetID in
            guard let preset = VideoFPSPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyFPSPreset(preset)
        }
        .onChange(of: selectedBitratePresetID) { presetID in
            guard let preset = VideoBitratePreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyBitratePreset(preset)
        }
        .onChange(of: selectedCodecPresetID) { presetID in
            guard let preset = VideoCodecPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyCodecPreset(preset)
        }
        .onChange(of: conversionLog.errorMessage) { errorMessage in
            if !errorMessage.isEmpty {
                isShowingDetails = true
            }
        }
    }

    private var conversionDetailsPanel: some View {
        DisclosureGroup(isExpanded: $isShowingDetails) {
            VStack(alignment: .leading, spacing: 10) {
                detailRow("Phase", value: conversionLog.phase)

                if !conversionLog.outputPath.isEmpty {
                    detailRow("Output", value: conversionLog.outputPath)
                }

                if !conversionLog.temporaryOutputPath.isEmpty {
                    detailRow("Temporary", value: conversionLog.temporaryOutputPath)
                }

                if !conversionLog.command.isEmpty {
                    logBlock(title: "Command", text: conversionLog.command, height: 70)
                }

                if !conversionLog.output.isEmpty {
                    logBlock(title: "FFmpeg Output", text: conversionLog.output, height: 170)
                }

                if !conversionLog.errorMessage.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Error")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(conversionLog.errorMessage)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 10)
        } label: {
            HStack(spacing: 8) {
                Text("Details")
                Text(conversionLog.phase)
                    .font(.caption)
                    .foregroundColor(.secondary)
                if !conversionLog.errorMessage.isEmpty {
                    Text("Error")
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.caption)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func logBlock(title: String, text: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)

            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: height)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(6)
        }
    }

    private func conversionField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .foregroundColor(.secondary)
            TextField(title, text: text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .disabled(isConverting)
                .frame(width: ConversionControlsLayout.fieldWidth)
        }
    }

    private func presetPicker<P: Identifiable & Hashable & PresetTitleProviding>(
        title: String,
        selection: Binding<String>,
        presets: [P],
        width: CGFloat
    ) -> some View where P.ID == String {
        VStack(alignment: .leading, spacing: 8) {
            Picker(title, selection: selection) {
                ForEach(presets) { preset in
                    Text(preset.title).tag(preset.id)
                }
            }
            .pickerStyle(MenuPickerStyle())
            .frame(width: width, alignment: .leading)
            .disabled(isConverting)
        }
    }
}

private struct BatchVideoConversionSheet: View {
    @Binding var draft: BatchVideoConversionDraft
    let items: [BatchConversionQueueItem]
    let isConverting: Bool
    let isPaused: Bool
    let progress: Double?
    let statusMessage: String
    let conversionLog: VideoConversionLog
    let onChooseOutputDirectory: () -> Void
    let onCancel: () -> Void
    let onConvert: () -> Void
    let onPauseOrResume: () -> Void
    let onStop: () -> Void
    @State private var selectedFormatPresetID = "mp4"
    @State private var selectedDimensionPresetID = VideoDimensionPreset.presets.first?.id ?? ""
    @State private var selectedFPSPresetID = VideoFPSPreset.presets.first?.id ?? ""
    @State private var selectedBitratePresetID = VideoBitratePreset.presets.first?.id ?? ""
    @State private var selectedCodecPresetID = VideoCodecPreset.presets.first?.id ?? ""
    @State private var isShowingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Batch Convert")
                .font(.headline)

            Text(draft.videoCountText)
                .font(.subheadline)
                .foregroundColor(.secondary)

            HStack(spacing: ConversionControlsLayout.columnSpacing) {
                presetPicker(
                    title: "Format",
                    selection: $selectedFormatPresetID,
                    presets: VideoFormatPreset.presets,
                    width: ConversionControlsLayout.formatWidth
                )
                presetPicker(
                    title: "Dimension",
                    selection: $selectedDimensionPresetID,
                    presets: VideoDimensionPreset.presets,
                    width: ConversionControlsLayout.dimensionWidth
                )
                presetPicker(
                    title: "FPS",
                    selection: $selectedFPSPresetID,
                    presets: VideoFPSPreset.presets,
                    width: ConversionControlsLayout.fieldWidth
                )
                presetPicker(
                    title: "Bitrate",
                    selection: $selectedBitratePresetID,
                    presets: VideoBitratePreset.presets,
                    width: ConversionControlsLayout.fieldWidth
                )
                presetPicker(
                    title: "Codec",
                    selection: $selectedCodecPresetID,
                    presets: VideoCodecPreset.presets,
                    width: ConversionControlsLayout.codecWidth
                )
            }

            HStack(spacing: ConversionControlsLayout.columnSpacing) {
                Color.clear
                    .frame(width: ConversionControlsLayout.formatWidth, height: 1)
                conversionField("Width", text: $draft.widthText)
                conversionField("Height", text: $draft.heightText)
                conversionField("FPS", text: $draft.fpsText)
                conversionField("Bitrate kb/s", text: $draft.bitrateText)
                Color.clear
                    .frame(width: ConversionControlsLayout.codecWidth, height: 1)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Output Folder")
                    .foregroundColor(.secondary)

                HStack(spacing: 10) {
                    TextField("Output Folder", text: $draft.outputDirectoryPath)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .disabled(isConverting)

                    Button("Choose...") {
                        onChooseOutputDirectory()
                    }
                    .disabled(isConverting)
                }
            }

            Text("Each output file is saved with a _converted suffix. Clear a field to keep the source value.")
                .font(.caption)
                .foregroundColor(.secondary)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(statusMessage.contains("failed") ? .red : .secondary)
                    .lineLimit(2)
            }

            if let progress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Total Progress")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }

                    ProgressView(value: progress, total: 1)
                }
            }

            queuePane

            batchDetailsPanel

            HStack {
                Spacer()

                Button("Cancel") {
                    onCancel()
                }
                .disabled(isConverting)

                if isConverting {
                    Button(isPaused ? "Resume" : "Pause") {
                        onPauseOrResume()
                    }

                    Button("Stop") {
                        onStop()
                    }
                }

                Button(isConverting ? "Converting..." : "Convert Batch") {
                    onConvert()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isConverting || draft.videos.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 1050)
        .onChange(of: selectedFormatPresetID) { presetID in
            guard let preset = VideoFormatPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyFormatPreset(preset)
        }
        .onChange(of: selectedDimensionPresetID) { presetID in
            guard let preset = VideoDimensionPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyDimensionPreset(preset)
        }
        .onChange(of: selectedFPSPresetID) { presetID in
            guard let preset = VideoFPSPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyFPSPreset(preset)
        }
        .onChange(of: selectedBitratePresetID) { presetID in
            guard let preset = VideoBitratePreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyBitratePreset(preset)
        }
        .onChange(of: selectedCodecPresetID) { presetID in
            guard let preset = VideoCodecPreset.presets.first(where: { $0.id == presetID }) else {
                return
            }

            draft.applyCodecPreset(preset)
        }
        .onChange(of: conversionLog.errorMessage) { errorMessage in
            if !errorMessage.isEmpty {
                isShowingDetails = true
            }
        }
    }

    private var queuePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Queue")
                .foregroundColor(.secondary)

            ScrollView {
                VStack(spacing: 6) {
                    if items.isEmpty {
                        ForEach(draft.videos) { video in
                            batchPreviewRow(video.name)
                        }
                    } else {
                        ForEach(items) { item in
                            batchItemRow(item)
                        }
                    }
                }
            }
            .frame(height: 190)
            .background(Color.secondary.opacity(0.06))
            .cornerRadius(6)
        }
    }

    private func batchPreviewRow(_ name: String) -> some View {
        HStack {
            Text(name)
                .lineLimit(1)
            Spacer()
            Text("Ready")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func batchItemRow(_ item: BatchConversionQueueItem) -> some View {
        HStack(spacing: 12) {
            Text(item.name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.status.rawValue)
                .font(.caption)
                .foregroundColor(statusColor(item.status))
                .frame(width: 58, alignment: .leading)

            ProgressView(value: item.progress, total: 1)
                .frame(width: 120)

            Text("\(Int(item.progress * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: 42, alignment: .trailing)

            Text(item.message)
                .font(.caption)
                .foregroundColor(item.status == .failed ? .red : .secondary)
                .lineLimit(1)
                .frame(width: 230, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var batchDetailsPanel: some View {
        DisclosureGroup(isExpanded: $isShowingDetails) {
            VStack(alignment: .leading, spacing: 10) {
                detailRow("Phase", value: conversionLog.phase)

                if !conversionLog.outputPath.isEmpty {
                    detailRow("Output", value: conversionLog.outputPath)
                }

                if !conversionLog.temporaryOutputPath.isEmpty {
                    detailRow("Temporary", value: conversionLog.temporaryOutputPath)
                }

                if !conversionLog.command.isEmpty {
                    logBlock(title: "Command", text: conversionLog.command, height: 70)
                }

                if !conversionLog.output.isEmpty {
                    logBlock(title: "FFmpeg Output", text: conversionLog.output, height: 150)
                }

                if !conversionLog.errorMessage.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Error")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(conversionLog.errorMessage)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 10)
        } label: {
            HStack(spacing: 8) {
                Text("Details")
                Text(conversionLog.phase)
                    .font(.caption)
                    .foregroundColor(.secondary)
                if !conversionLog.errorMessage.isEmpty {
                    Text("Error")
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
    }

    private func statusColor(_ status: BatchConversionItemStatus) -> Color {
        switch status {
        case .pending:
            return .secondary
        case .running:
            return .accentColor
        case .succeeded:
            return .green
        case .failed:
            return .red
        case .stopped:
            return .orange
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.caption)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func logBlock(title: String, text: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)

            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: height)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(6)
        }
    }

    private func conversionField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .foregroundColor(.secondary)
            TextField(title, text: text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .disabled(isConverting)
                .frame(width: ConversionControlsLayout.fieldWidth)
        }
    }

    private func presetPicker<P: Identifiable & Hashable & PresetTitleProviding>(
        title: String,
        selection: Binding<String>,
        presets: [P],
        width: CGFloat
    ) -> some View where P.ID == String {
        VStack(alignment: .leading, spacing: 8) {
            Picker(title, selection: selection) {
                ForEach(presets) { preset in
                    Text(preset.title).tag(preset.id)
                }
            }
            .pickerStyle(MenuPickerStyle())
            .frame(width: width, alignment: .leading)
            .disabled(isConverting)
        }
    }
}

private struct VideoRenameSheet: View {
    @Binding var draft: VideoRenameDraft
    let onCancel: () -> Void
    let onRename: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rename Video")
                .font(.headline)

            TextField("File Name", text: $draft.newName)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .frame(width: 420)

            HStack {
                Spacer()

                Button("Cancel") {
                    onCancel()
                }

                Button("Rename") {
                    onRename()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

private protocol PresetTitleProviding {
    var title: String { get }
}

extension VideoDimensionPreset: PresetTitleProviding {}
extension VideoFPSPreset: PresetTitleProviding {}
extension VideoBitratePreset: PresetTitleProviding {}
extension VideoFormatPreset: PresetTitleProviding {}
extension VideoCodecPreset: PresetTitleProviding {}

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
