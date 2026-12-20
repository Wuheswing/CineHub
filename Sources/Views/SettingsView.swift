import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showClearConfirm = false

    private var activeEngineLabel: String {
        #if canImport(KSPlayer)
        return "KSPlayer (FFmpeg / MKV / HDR / ASS 全能内核)"
        #else
        return "Native AVPlayer (轻量版 · 可一键调用 Infuse/VLC)"
        #endif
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

                Toggle("优先使用 FFmpeg (KSMEPlayer) 解码", isOn: $store.settings.preferFFmpegCore)
                Toggle("开启硬件解码 (VideoToolbox)", isOn: $store.settings.hardwareDecode)
                Toggle("剧集播放完毕自动连播下一集", isOn: $store.settings.autoPlayNextEpisode)

                Picker("默认播放倍速", selection: $store.settings.defaultPlaybackRate) {
                    Text("0.75x").tag(0.75)
                    Text("1.0x").tag(1.0)
                    Text("1.25x").tag(1.25)
                    Text("1.5x").tag(1.5)
                    Text("2.0x").tag(2.0)
                }

                Stepper(
                    "最大缓冲时长：\(Int(store.settings.maxBufferDuration)) 秒",
                    value: $store.settings.maxBufferDuration,
                    in: 15...180,
                    step: 15
                )
            } header: {
                Text("播放器设置")
            } footer: {
                Text("优先 FFmpeg 内核可直接硬解 MKV、FLV、多音轨及外挂/内封 ASS 字幕；若在 Lite 构建下可调用外部播放器。")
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
                    in: 1...8
                )
            } header: {
                Text("TMDB 海报墙刮削设置")
            } footer: {
                Text("前往 themoviedb.org 免费申请 API Key 填入即可自动刮削中文海报、评分、简介与分集信息。国内网络环境可替换上方 API/图片反代域名。")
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
                LabeledContent("版本", value: "1.0.0 (iPadOS 原生 SwiftUI)")
                LabeledContent("支持片源", value: "WebDAV (AList / OpenList / NAS) · 百度网盘")
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineTheme.bgPrimary.ignoresSafeArea())
        .navigationTitle("设置")
        .onChange(of: store.settings) { _, _ in
            store.saveSettings()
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
}
