import SwiftUI

struct SourcesView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showAddSheet = false
    @State private var editingSource: MediaSource?
    @State private var testingSourceID: UUID?

    private var realSources: [MediaSource] {
        store.sources.filter { $0.type != .demo }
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
        .background(CineTheme.bgPrimary.ignoresSafeArea())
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
    }

    private func sourceCard(_ source: MediaSource) -> some View {
        VStack(alignment: .leading, spacing: 14) {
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

            if !source.libraryFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("已刮削目录：")
                            .font(.caption2)
                            .foregroundStyle(CineTheme.textSecondary)
                        ForEach(source.libraryFolders, id: \.self) { folder in
                            Text(folder)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(CineTheme.accent.opacity(0.22), in: Capsule())
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                NavigationLink(value: SourceBrowseRoute(source: source, path: source.rootPath.isEmpty ? "/" : source.rootPath)) {
                    Label("浏览文件并选目录刮削", systemImage: "folder.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(CineTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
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
                        .padding(.vertical, 10)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
                }
                .disabled(store.isScanning)
            }
        }
        .padding(18)
        .background(CineTheme.bgElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var emptySourcesCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 46))
                .foregroundStyle(CineTheme.accent)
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
                    .padding(.vertical, 11)
                    .background(CineTheme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .background(CineTheme.bgElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("挂载小贴士", systemImage: "lightbulb.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CineTheme.gold)
            Text("• **WebDAV（推荐）**：在电脑或 NAS 部署 AList / OpenList，即可把阿里云盘、夸克、115、百度网盘等统一转为 `http://IP:5244/dav` 接入。")
            Text("• **百度网盘直连**：支持直接粘贴 Access Token，或使用你自己在百度网盘开放平台创建的 AppKey / SecretKey 进行一键 OAuth 网页授权。")
            Text("• **刮削海报墙**：进入任意目录浏览，点击右上角「加入海报墙并刮削」，会自动识别电影与剧集分季分集。")
        }
        .font(.caption)
        .foregroundStyle(CineTheme.textSecondary)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CineTheme.bgCard.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
}

struct SourceBrowseRoute: Hashable {
    let source: MediaSource
    let path: String
}
