import SwiftUI
import UIKit

struct FileBrowserView: View {
    @EnvironmentObject private var store: LibraryStore

    let source: MediaSource
    let currentPath: String

    @State private var files: [RemoteFileItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var sortField: FileSortField = .name
    @State private var sortAscending = true
    @State private var onlyVideos = false

    private enum FileSortField: String, CaseIterable, Identifiable {
        case name = "名称"
        case size = "大小"
        case date = "修改时间"

        var id: String { rawValue }
    }

    private struct BreadcrumbSegment: Identifiable {
        let name: String
        let path: String
        var id: String { path }
    }

    private var breadcrumbSegments: [BreadcrumbSegment] {
        var segments: [BreadcrumbSegment] = [
            BreadcrumbSegment(name: "根目录", path: "/")
        ]
        let trimmed = currentPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return segments }
        var running = ""
        for part in trimmed.split(separator: "/") {
            running += "/\(part)"
            segments.append(BreadcrumbSegment(name: String(part), path: running))
        }
        return segments
    }

    private var filteredFiles: [RemoteFileItem] {
        var result = files
        if onlyVideos {
            result = result.filter { $0.isDirectory || $0.isVideoFile }
        }
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            result = result.filter { $0.name.lowercased().contains(q) }
        }
        return result.sorted { lhs, rhs in
            // Always keep folders grouped above files for comfortable browsing
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            let comparison: ComparisonResult
            switch sortField {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                if lhs.size == rhs.size {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            case .date:
                let ld = lhs.modifiedAt ?? .distantPast
                let rd = rhs.modifiedAt ?? .distantPast
                if ld == rd {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = ld < rd ? .orderedAscending : .orderedDescending
                }
            }
            if comparison == .orderedSame { return false }
            return sortAscending ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
        }
    }

    private var displayedVideoFiles: [RemoteFileItem] {
        filteredFiles.filter(\.isVideoFile)
    }

    private var folderDisplayName: String {
        if currentPath == "/" || currentPath.isEmpty {
            return source.name
        }
        return (currentPath as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(CineTheme.accent)
                    Text("正在读取目录 \(currentPath)...")
                        .font(.subheadline)
                        .foregroundStyle(CineTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("目录读取失败", systemImage: "exclamationmark.triangle.fill")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") {
                        Task { await loadFiles() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if filteredFiles.isEmpty {
                ContentUnavailableView(
                    onlyVideos ? "无匹配视频" : "空目录",
                    systemImage: onlyVideos ? "film" : "folder",
                    description: Text(onlyVideos ? "当前筛选条件下暂无视频文件，可关闭“仅看视频”查看全部内容。" : "该目录下暂无文件。")
                )
            } else {
                List {
                    Section {
                        let videosInOrder = displayedVideoFiles
                        ForEach(filteredFiles) { file in
                            if file.isDirectory {
                                NavigationLink(value: SourceBrowseRoute(source: source, path: file.path)) {
                                    fileRow(file)
                                }
                                .contextMenu {
                                    Button {
                                        Task {
                                            await store.scanFolder(path: file.path, in: source)
                                        }
                                    } label: {
                                        Label("加入海报墙并刮削", systemImage: "wand.and.stars")
                                    }
                                    .disabled(store.isScanning)

                                    Button {
                                        UIPasteboard.general.string = file.path
                                    } label: {
                                        Label("复制路径", systemImage: "doc.on.doc")
                                    }
                                }
                            } else if file.isVideoFile {
                                Button {
                                    Task {
                                        await store.playRemoteFile(
                                            file,
                                            inFolderFiles: videosInOrder,
                                            from: source
                                        )
                                    }
                                } label: {
                                    fileRow(file)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        Task {
                                            await store.playRemoteFile(
                                                file,
                                                inFolderFiles: videosInOrder,
                                                from: source
                                            )
                                        }
                                    } label: {
                                        Label("立即播放", systemImage: "play.fill")
                                    }

                                    Button {
                                        UIPasteboard.general.string = file.path
                                    } label: {
                                        Label("复制路径", systemImage: "doc.on.doc")
                                    }

                                    Button {
                                        UIPasteboard.general.string = file.name
                                    } label: {
                                        Label("复制文件名", systemImage: "character.cursor.ibeam")
                                    }
                                }
                            } else {
                                fileRow(file)
                                    .opacity(0.6)
                                    .contextMenu {
                                        Button {
                                            UIPasteboard.general.string = file.path
                                        } label: {
                                            Label("复制路径", systemImage: "doc.on.doc")
                                        }
                                        Button {
                                            UIPasteboard.general.string = file.name
                                        } label: {
                                            Label("复制文件名", systemImage: "character.cursor.ibeam")
                                        }
                                    }
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(filteredFiles.count) 项")
                            if !displayedVideoFiles.isEmpty {
                                Text("· \(displayedVideoFiles.count) 个视频")
                                    .foregroundStyle(CineTheme.accentCyan)
                            }
                            Spacer()
                            Text(currentPath)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                        }
                        .font(.caption)
                    }
                    .listRowBackground(
                        Rectangle()
                            .fill(.ultraThinMaterial)
                            .overlay(Color.white.opacity(0.03))
                    )
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(CineLiquidBackground())
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                ScanningBannerView()
                breadcrumbAndFilterBar
            }
            .padding(.bottom, 6)
        }
        .navigationTitle(folderDisplayName)
        .searchable(text: $searchText, prompt: "筛选当前目录文件")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task {
                        await store.scanFolder(path: currentPath, in: source)
                    }
                } label: {
                    Label("加入海报墙并刮削", systemImage: "wand.and.stars")
                }
                .disabled(store.isScanning)

                Button {
                    Task { await loadFiles() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .task(id: currentPath) {
            await loadFiles()
        }
    }

    // MARK: - Breadcrumb & Filter Bar

    private var breadcrumbAndFilterBar: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(breadcrumbSegments.enumerated()), id: \.element.id) { index, seg in
                            let isLast = index == breadcrumbSegments.count - 1
                            if isLast {
                                HStack(spacing: 4) {
                                    if index == 0 {
                                        Image(systemName: "externaldrive.fill")
                                            .font(.caption2)
                                    }
                                    Text(seg.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: false)
                                .id(seg.id)
                            } else {
                                NavigationLink(value: SourceBrowseRoute(source: source, path: seg.path)) {
                                    HStack(spacing: 4) {
                                        if index == 0 {
                                            Image(systemName: "externaldrive.fill")
                                                .font(.caption2)
                                        }
                                        Text(seg.name)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(CineTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .liquidGlassPill(prominent: false, interactive: true)
                                }
                                .buttonStyle(.plain)
                                .id(seg.id)

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.35))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .onAppear {
                    if let last = breadcrumbSegments.last {
                        proxy.scrollTo(last.id, anchor: .trailing)
                    }
                }
                .onChange(of: currentPath) { _, _ in
                    if let last = breadcrumbSegments.last {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(last.id, anchor: .trailing)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(FileSortField.allCases) { field in
                        Button {
                            if sortField == field {
                                sortAscending.toggle()
                            } else {
                                sortField = field
                                sortAscending = (field == .name)
                            }
                        } label: {
                            HStack {
                                Text(field.rawValue)
                                if sortField == field {
                                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2.weight(.bold))
                        Text("排序：\(sortField.rawValue)")
                            .font(.caption.weight(.medium))
                        Image(systemName: sortAscending ? "arrow.up" : "arrow.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .liquidGlassPill(prominent: false, interactive: true)
                }

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        onlyVideos.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: onlyVideos ? "film.fill" : "film")
                            .font(.caption2)
                        Text("仅看视频")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassPill(prominent: onlyVideos, tint: CineTheme.accent, interactive: true)
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 4)
    }

    // MARK: - File Row

    private func fileRow(_ file: RemoteFileItem) -> some View {
        let progress: PlaybackProgress? = file.isVideoFile ? store.progressMap["raw_\(file.id)"] : nil

        return HStack(spacing: 14) {
            Image(systemName: iconName(for: file))
                .font(.title3)
                .foregroundStyle(iconColor(for: file))
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(file.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    Text(file.formattedSize)
                    if let date = file.modifiedAt {
                        Text(date, style: .date)
                    }
                    if file.isVideoFile {
                        Text(file.fileExtension.uppercased())
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(CineTheme.accent.opacity(0.25), in: Capsule())
                            .foregroundStyle(CineTheme.accent)
                    }
                    if let progress, progress.isCompleted {
                        Label("已看", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.22), in: Capsule())
                            .foregroundStyle(Color.green)
                    } else if let progress, progress.positionSeconds >= 5, progress.durationSeconds > 0 {
                        Text("已看 \(Int(progress.progressRatio * 100))%")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(CineTheme.accentCyan)
                    }
                }
                .font(.caption)
                .foregroundStyle(CineTheme.textSecondary)

                if let progress, !progress.isCompleted, progress.positionSeconds >= 5, progress.durationSeconds > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                            Capsule()
                                .fill(CineTheme.accentFluidGradient)
                                .frame(width: max(4, geo.size.width * progress.progressRatio))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 2)
                }
            }

            Spacer()

            if file.isVideoFile {
                Image(systemName: progress?.isCompleted == true ? "checkmark.circle.fill" : "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(progress?.isCompleted == true ? Color.green : CineTheme.accent)
            }
        }
        .padding(.vertical, 4)
    }

    private func iconName(for file: RemoteFileItem) -> String {
        if file.isDirectory { return "folder.fill" }
        if file.isVideoFile { return "film.fill" }
        if file.isSubtitleFile { return "captions.bubble.fill" }
        return "doc.fill"
    }

    private func iconColor(for file: RemoteFileItem) -> Color {
        if file.isDirectory { return CineTheme.gold }
        if file.isVideoFile { return CineTheme.accent }
        if file.isSubtitleFile { return .green }
        return .gray
    }

    private func loadFiles() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let provider = MediaProviderFactory.makeProvider(for: source)
            files = try await provider.listDirectory(at: currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
