import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CineHubBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showClearConfirm = false
    @State private var globalBaiduAppSecret = ""
    @State private var didLoadSecret = false

    @State private var showBackupExporter = false
    @State private var showBackupImporter = false
    @State private var exportDocument = CineHubBackupDocument()

    @State private var artworkCacheBytes: Int64 = 0
    @State private var isClearingArtworkCache = false

    private var activeEngineLabel: String {
        #if canImport(MobileVLCKit)
        return "MobileVLCKit (FFmpeg / VLC 全能硬解：MKV / HDR / ASS / 多音轨)"
        #else
        return "Native AVPlayer (轻量版 · 可一键调用 Infuse/VLC/nPlayer)"
        #endif
    }

    private var formattedArtworkCacheSize: String {
        if artworkCacheBytes <= 0 {
            return "0 MB"
        }
        return ByteCountFormatter.string(fromByteCount: artworkCacheBytes, countStyle: .file)
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("当前播放器内核")
                    Spacer()
                    Text(activeEngineLabel)
                        .font(.caption)
                        .foregroundStyle(CineTheme.accent)
                }

                Toggle("开启硬件解码 (VideoToolbox)", isOn: $store.settings.hardwareDecode)
                Toggle("剧集 / 系列播放完毕自动连播下一项", isOn: $store.settings.autoPlayNextEpisode)

                Picker("默认播放倍速", selection: $store.settings.defaultPlaybackRate) {
                    Text("0.75x").tag(0.75)
                    Text("1.0x").tag(1.0)
                    Text("1.25x").tag(1.25)
                    Text("1.5x").tag(1.5)
                    Text("2.0x").tag(2.0)
                }

                Picker("双击快进 / 快退秒数", selection: $store.settings.doubleTapSeekSeconds) {
                    Text("5 秒").tag(5)
                    Text("10 秒").tag(10)
                    Text("15 秒").tag(15)
                    Text("30 秒").tag(30)
                }

                Picker("长按倍速推进", selection: $store.settings.longPressPlaybackRate) {
                    Text("1.5x").tag(1.5)
                    Text("2.0x").tag(2.0)
                    Text("3.0x").tag(3.0)
                }

                Picker("跳过片头秒数", selection: $store.settings.skipIntroSeconds) {
                    Text("60 秒").tag(60)
                    Text("85 秒").tag(85)
                    Text("90 秒").tag(90)
                    Text("120 秒").tag(120)
                }

                Picker("启动与跳转缓冲预读", selection: $store.settings.startupBufferSeconds) {
                    Text("1.0 秒（极速起播）").tag(1.0)
                    Text("2.0 秒（推荐均衡）").tag(2.0)
                    Text("3.5 秒（弱网稳定）").tag(3.5)
                    Text("5.0 秒（高码率大文件）").tag(5.0)
                }
            } header: {
                Text("播放器与手势操控设置")
            } footer: {
                Text("播放界面支持左半屏上下滑动调亮度、右半屏上下滑动调音量、水平拖动精细预览进度、左右分区双击快进快退以及长按倍速推进。")
            }

            Section {
                Picker("默认海报墙尺寸", selection: $store.settings.posterDensity) {
                    ForEach(PosterDensity.allCases) { density in
                        Text(density.displayName).tag(density)
                    }
                }

                Toggle("合并同系列电影与多季剧集", isOn: $store.settings.mergeSeriesItems)

                HStack {
                    Label("本地海报图片缓存", systemImage: "photo.stack")
                    Spacer()
                    Text(formattedArtworkCacheSize)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(CineTheme.textSecondary)
                }

                Button {
                    clearArtworkDiskAndMemoryCache()
                } label: {
                    HStack {
                        Label("清理海报图片缓存", systemImage: "sparkles")
                        if isClearingArtworkCache {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(isClearingArtworkCache)
            } header: {
                Text("海报墙与图片缓存")
            } footer: {
                Text("CineHub 采用内存 + 磁盘双级缩略图缓存加速海报墙滚动加载；清理缓存不会丢失任何影片元数据或观看记录。")
            }

            Section {
                SecureField("TMDB API Key (v3) 或 Bearer Token (v4)", text: $store.settings.tmdbAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("TMDB API 地址（可填反代）", text: $store.settings.tmdbAPIBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                TextField("TMDB 图片地址（可填反代）", text: $store.settings.tmdbImageBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Picker("刮削语言", selection: $store.settings.tmdbLanguage) {
                    Text("简体中文 (zh-CN)").tag("zh-CN")
                    Text("繁体中文 (zh-TW)").tag("zh-TW")
                    Text("English (en-US)").tag("en-US")
                }

                Stepper(
                    "目录递归扫描深度：\(store.settings.scanMaxDepth) 层",
                    value: $store.settings.scanMaxDepth,
                    in: 1...20
                )
            } header: {
                Text("TMDB 海报墙刮削设置")
            } footer: {
                Text("若个别影片自动识别有偏差，可在海报卡片长按菜单或影片详情页使用「手动匹配 TMDB」可视化搜索纠偏并永久锁定。国内网络环境可替换上方 API/图片反代域名。")
            }

            Section {
                TextField("默认 AppKey (Client ID)", text: $store.settings.defaultBaiduAppKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("默认 SecretKey (Client Secret)", text: $globalBaiduAppSecret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("百度网盘开放平台默认凭据")
            } footer: {
                Text("添加或重新授权百度网盘时会自动预填此处的 AppKey 与 SecretKey；SecretKey 加密存于系统钥匙串中。")
            }

            Section {
                Button {
                    prepareExportBackupFile()
                } label: {
                    Label("导出配置备份文件（存到 iCloud / 文件）", systemImage: "square.and.arrow.up")
                }

                Button {
                    showBackupImporter = true
                } label: {
                    Label("从备份文件恢复配置", systemImage: "square.and.arrow.down")
                }

                Button {
                    copyBackupCode()
                } label: {
                    Label("复制配置备份码到剪贴板", systemImage: "doc.on.doc")
                }

                Button {
                    restoreFromClipboard()
                } label: {
                    Label("从剪贴板一键恢复配置", systemImage: "doc.on.clipboard")
                }
            } header: {
                Text("配置备份与跨版本迁移")
            } footer: {
                Text("同签名证书卸载重装已支持自动从 iPadOS 系统钥匙串无感恢复 TMDB、百度网盘及 WebDAV 配置。若更换签名证书、重签工具或更换设备，可先在此导出备份文件或复制备份码。")
            }

            Section("媒体库维护") {
                Button {
                    Task { await store.scanAllSources() }
                } label: {
                    Label("重新扫描全部媒体源", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.isScanning)

                Button {
                    store.loadDemoCatalog()
                } label: {
                    Label("重新加载演示海报墙", systemImage: "sparkles.tv")
                }

                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("清空海报墙与观看进度", systemImage: "trash")
                }
            }

            Section("关于 CineHub") {
                LabeledContent("版本", value: "1.1.0 (iPadOS 原生 SwiftUI)")
                LabeledContent("支持片源", value: "WebDAV (AList / OpenList / NAS) · 百度网盘")
                LabeledContent("外部播放器联动", value: "Infuse · VLC · nPlayer · SenPlayer · Fileball")
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineLiquidBackground())
        .navigationTitle("设置")
        .task {
            await refreshArtworkCacheSize()
        }
        .onAppear {
            if !didLoadSecret {
                didLoadSecret = true
                globalBaiduAppSecret = KeychainHelper.globalBaiduAppSecret()
            }
        }
        .onChange(of: store.settings) { _, _ in
            store.saveSettings()
        }
        .onChange(of: globalBaiduAppSecret) { _, newValue in
            guard didLoadSecret else { return }
            KeychainHelper.saveGlobalBaiduAppSecret(newValue)
            store.saveSettings()
        }
        .fileExporter(
            isPresented: $showBackupExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "CineHub-Config-Backup"
        ) { result in
            switch result {
            case .success:
                store.alertMessage = "配置备份文件已导出，可保存到 iCloud Drive 以便更换证书或设备时一键恢复。"
            case .failure(let error):
                store.alertMessage = "导出备份失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.json]
        ) { result in
            handleImportBackupFile(result)
        }
        .confirmationDialog("确认清空本地海报墙与观看进度？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空数据", role: .destructive) {
                store.clearPosterLibrary()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不会删除你已添加的 WebDAV 和百度网盘连接配置。")
        }
    }

    private func refreshArtworkCacheSize() async {
        artworkCacheBytes = await ArtworkCache.diskCacheSizeBytes()
    }

    private func clearArtworkDiskAndMemoryCache() {
        isClearingArtworkCache = true
        Task {
            await ArtworkCache.clearAll()
            artworkCacheBytes = await ArtworkCache.diskCacheSizeBytes()
            isClearingArtworkCache = false
            store.alertMessage = "已成功清理本地海报与剧照图片缓存。"
        }
    }

    private func prepareExportBackupFile() {
        do {
            let data = try store.exportConfigBackupData()
            exportDocument = CineHubBackupDocument(data: data)
            showBackupExporter = true
        } catch {
            store.alertMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func handleImportBackupFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data = try Data(contentsOf: url)
                let summary = try store.importConfigBackup(from: data)
                globalBaiduAppSecret = KeychainHelper.globalBaiduAppSecret()
                store.alertMessage = summary
            } catch {
                store.alertMessage = "恢复失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            store.alertMessage = "读取备份文件失败：\(error.localizedDescription)"
        }
    }

    private func copyBackupCode() {
        do {
            let code = try store.exportConfigBackupCode()
            UIPasteboard.general.string = code
            store.alertMessage = "配置备份码已复制到剪贴板，请妥善保存到备忘录等安全位置。"
        } catch {
            store.alertMessage = "生成备份码失败：\(error.localizedDescription)"
        }
    }

    private func restoreFromClipboard() {
        guard let text = UIPasteboard.general.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            store.alertMessage = "剪贴板为空，请先复制 CineHub 配置备份码或备份 JSON 内容。"
            return
        }
        do {
            let summary = try store.importConfigBackup(fromText: text)
            globalBaiduAppSecret = KeychainHelper.globalBaiduAppSecret()
            store.alertMessage = summary
        } catch {
            store.alertMessage = "从剪贴板恢复失败：\(error.localizedDescription)"
        }
    }
}
