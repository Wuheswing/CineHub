import SwiftUI

struct FileBrowserView: View {
    @EnvironmentObject private var store: LibraryStore

    let source: MediaSource
    let currentPath: String

    @State private var files: [RemoteFileItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""

    private var filteredFiles: [RemoteFileItem] {
        guard !searchText.isEmpty else { return files }
        let q = searchText.lowercased()
        return files.filter { $0.name.lowercased().contains(q) }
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
                    "空目录",
                    systemImage: "folder",
                    description: Text("该目录下暂无文件。")
                )
            } else {
                List {
                    Section {
                        ForEach(filteredFiles) { file in
                            if file.isDirectory {
                                NavigationLink(value: SourceBrowseRoute(source: source, path: file.path)) {
                                    fileRow(file)
                                }
                            } else if file.isVideoFile {
                                Button {
                                    Task { await store.playRemoteFile(file, from: source) }
                                } label: {
                                    fileRow(file)
                                }
                            } else {
                                fileRow(file)
                                    .opacity(0.6)
                            }
                        }
                    } header: {
                        Text(currentPath)
                            .font(.caption.monospaced())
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
        .safeAreaInset(edge: .top) {
            ScanningBannerView()
                .padding(.bottom, store.isScanning ? 8 : 0)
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

    private func fileRow(_ file: RemoteFileItem) -> some View {
        HStack(spacing: 14) {
            Image(systemName: iconName(for: file))
                .font(.title3)
                .foregroundStyle(iconColor(for: file))
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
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
                }
                .font(.caption)
                .foregroundStyle(CineTheme.textSecondary)
            }

            Spacer()

            if file.isVideoFile {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(CineTheme.accent)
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
