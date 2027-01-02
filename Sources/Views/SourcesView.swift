import SwiftUI

struct SourcesView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showAddSheet = false
    @State private var editingSource: MediaSource?
    @State private var testingSourceID: UUID?
    @State private var quotaMap: [UUID: BaiduQuotaInfo] = [:]

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private var realSources: [MediaSource] {
        store.sources.filter { $0.type != .demo }
    }

    private var baiduSourceTaskKey: String {
        realSources
            .filter { $0.type == .baiduNetdisk }
            .map { $0.id.uuidString }
            .joined(separator: ",")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScanningBannerView()

                if realSources.isEmpty {
                    emptySourcesCard
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(realSources) { source in
                            sourceCard(source)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                tipsCard
                    .padding(.horizontal, 20)
            }
            .padding(.vertical, 16)
        }
        .background(CineLiquidBackground())
        .navigationTitle("文件源")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Label("添加媒体源", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddSourceSheet()
                .environmentObject(store)
        }
        .sheet(item: $editingSource) { source in
            AddSourceSheet(editingSource: source)
                .environmentObject(store)
        }
        .navigationDestination(for: SourceBrowseRoute.self) { route in
            FileBrowserView(source: route.source, currentPath: route.path)
        }
        .task(id: baiduSourceTaskKey) {
            await loadBaiduQuotas()
        }
    }

    private func sourceCard(_ source: MediaSource) -> some View {
        let sourceItems = store.items.filter { $0.sourceID == source.id }
        let scrapedCount = sourceItems.count
        let episodeCount = sourceItems.reduce(0) { $0 + $1.episodes.count }
        let quota = quotaMap[source.id]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: source.type.systemImage)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        source.type == .baiduNetdisk ? Color.blue : CineTheme.accent,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(source.name)
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(source.type.shortName)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.12), in: Capsule())
                    }

                    Text(source.type == .webdav ? source.baseURL : (source.baiduUserName.isEmpty ? "百度网盘开放平台直连" : "账号：\(source.baiduUserName)"))
                        .font(.caption)
                        .foregroundStyle(CineTheme.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 10) {
                        Label(
                            episodeCount > 0 ? "已刮削 \(scrapedCount) 部（含 \(episodeCount) 集）" : "已刮削 \(scrapedCount) 部",
                            systemImage: "sparkles.tv"
                        )
                        if let lastSynced = source.lastSyncedAt {
                            Label(
                                "上次同步 \(Self.relativeFormatter.localizedString(for: lastSynced, relativeTo: Date()))",
                                systemImage: "clock"
                            )
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(CineTheme.accentCyan.opacity(0.92))
                    .lineLimit(1)
                }

                Spacer()

                Menu {
                    Button {
                        editingSource = source
                    } label: {
                        Label("编辑 / 重新授权", systemImage: "pencil")
                    }

                    Button {
                        testSource(source)
                    } label: {
                        Label("测试连接", systemImage: "network")
                    }

                    Button {
                        Task {
                            let target = source.libraryFolders.first ?? (source.rootPath.isEmpty ? "/" : source.rootPath)
                            await store.scanFolder(path: target, in: source)
                        }
                    } label: {
                        Label("重新刮削", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.deleteSource(source)
                    } label: {
                        Label("删除该片源", systemImage: "trash")
                    }
                } label: {
                    if testingSourceID == source.id {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
            }

            if source.type == .baiduNetdisk, let quota, quota.totalBytes > 0 {
                baiduQuotaBar(quota)
            }

            if !source.libraryFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("已刮削目录：")
                            .font(.caption2)
                            .foregroundStyle(CineTheme.textSecondary)
                        ForEach(source.libraryFolders, id: \.self) { folder in
                            libraryFolderChip(folder, in: source)
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                NavigationLink(value: SourceBrowseRoute(source: source, path: source.rootPath.isEmpty ? "/" : source.rootPath)) {
                    Label("浏览文件并选目录刮削", systemImage: "folder.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                }

                Button {
                    Task {
                        let folders = source.libraryFolders.isEmpty
                            ? [source.rootPath.isEmpty ? "/" : source.rootPath]
                            : source.libraryFolders
                        for folder in folders {
                            await store.scanFolder(path: folder, in: source)
                        }
                    }
                } label: {
                    Label("刮削", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: false, interactive: true)
                }
                .disabled(store.isScanning)
            }
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 20, tint: source.type == .baiduNetdisk ? .blue : CineTheme.accent, tintOpacity: 0.06)
    }

    private func baiduQuotaBar(_ quota: BaiduQuotaInfo) -> some View {
        let ratio = quota.usedRatio
        let barColor: Color = ratio > 0.9 ? .red : (ratio > 0.75 ? CineTheme.gold : CineTheme.accentCyan)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("网盘存储空间", systemImage: "internaldrive")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text(quota.summaryText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(CineTheme.textSecondary)
                Text("\(Int((ratio * 100).rounded()))%")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(barColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.blue.opacity(0.95), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, geo.size.width * ratio))
                }
            }
            .frame(height: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 12, tint: .blue, tintOpacity: 0.05)
    }

    private func libraryFolderChip(_ folder: String, in source: MediaSource) -> some View {
        HStack(spacing: 4) {
            Menu {
                NavigationLink(value: SourceBrowseRoute(source: source, path: folder)) {
                    Label("浏览目录", systemImage: "folder")
                }

                Button {
                    Task {
                        await store.scanFolder(path: folder, in: source)
                    }
                } label: {
                    Label("单独刮削", systemImage: "wand.and.stars")
                }
                .disabled(store.isScanning)

                Divider()

                Button(role: .destructive) {
                    store.removeLibraryFolder(folder, from: source)
                } label: {
                    Label("移除目录", systemImage: "trash")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(CineTheme.accentCyan)
                    Text(folder)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }

            Button {
                store.removeLibraryFolder(folder, from: source)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除目录 \(folder)")
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(CineTheme.accent.opacity(0.22), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
        )
    }

    private var emptySourcesCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 46))
                .foregroundStyle(CineTheme.accentCyan)
            Text("尚未挂载任何网盘或 WebDAV")
                .font(.headline)
            Text("支持直接挂载 AList / OpenList / 群晖 / 飞牛 NAS 的 WebDAV，也支持百度网盘直连。")
                .font(.subheadline)
                .foregroundStyle(CineTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button {
                showAddSheet = true
            } label: {
                Label("添加第一个媒体源", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .liquidGlassCard(cornerRadius: 22, tint: CineTheme.accent, tintOpacity: 0.06)
        .padding(.horizontal, 20)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("挂载小贴士", systemImage: "lightbulb.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CineTheme.gold)
            Text("• **WebDAV（推荐）**：在电脑或 NAS 部署 AList / OpenList，即可把阿里云盘、夸克、115、百度网盘等统一转为 `http://IP:5244/dav` 接入。")
            Text("• **百度网盘直连**：支持直接粘贴 Access Token，或使用你自己在百度网盘开放平台创建的 AppKey / SecretKey 进行一键 OAuth 网页授权。")
            Text("• **刮削海报墙**：进入任意目录浏览，点击右上角「加入海报墙并刮削」，会自动识别电影系列合集与剧集分季分集。")
        }
        .font(.caption)
        .foregroundStyle(CineTheme.textSecondary)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 18, tint: CineTheme.gold, tintOpacity: 0.04)
    }

    private func testSource(_ source: MediaSource) {
        testingSourceID = source.id
        Task {
            defer { testingSourceID = nil }
            do {
                let provider = MediaProviderFactory.makeProvider(for: source)
                let msg = try await provider.testConnection()
                store.alertMessage = msg
            } catch {
                store.alertMessage = "连接测试失败：\(error.localizedDescription)"
            }
        }
    }

    private func loadBaiduQuotas() async {
        let baiduSources = realSources.filter { $0.type == .baiduNetdisk }
        guard !baiduSources.isEmpty else { return }

        for source in baiduSources {
            if let info = try? await BaiduNetdiskClient(source: source).fetchQuotaInfo() {
                quotaMap[source.id] = info
            }
        }
    }
}

struct SourceBrowseRoute: Hashable {
    let source: MediaSource
    let path: String
}
