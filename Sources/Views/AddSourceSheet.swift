import SwiftUI

struct AddSourceSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedType: SourceType = .webdav

    // WebDAV
    @State private var name = ""
    @State private var baseURL = "http://192.168.1.10:5244/dav"
    @State private var rootPath = "/"
    @State private var username = ""
    @State private var password = ""

    // Baidu Netdisk
    @State private var baiduAuthMode: BaiduAuthMode = .directToken
    @State private var baiduAccessToken = ""
    @State private var baiduRefreshToken = ""
    @State private var baiduAppKey = ""
    @State private var baiduAppSecret = ""
    @State private var baiduRedirectURI = "cinehub://baidu-oauth"
    @State private var baiduRootPath = "/"

    @State private var isTesting = false
    @State private var isAuthorizing = false
    @State private var statusFeedback: String?
    @State private var statusIsError = false

    enum BaiduAuthMode: String, CaseIterable, Identifiable {
        case directToken = "填入 Token"
        case oauthWeb = "OAuth 网页授权"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("片源类型") {
                    Picker("类型", selection: $selectedType) {
                        Text("WebDAV (AList / OpenList / NAS)").tag(SourceType.webdav)
                        Text("百度网盘 (官方直连)").tag(SourceType.baiduNetdisk)
                    }
                    .pickerStyle(.segmented)
                }

                if selectedType == .webdav {
                    webdavSection
                } else {
                    baiduSection
                }

                if let statusFeedback {
                    Section("连接状态") {
                        Label(
                            statusFeedback,
                            systemImage: statusIsError ? "xmark.circle.fill" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(statusIsError ? .red : .green)
                        .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(isTesting ? "正在测试连接..." : "测试连接")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isTesting || !canSave)
                }
            }
            .navigationTitle("添加媒体源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveSource() }
                        .fontWeight(.bold)
                        .disabled(!canSave)
                }
            }
        }
    }

    // MARK: - WebDAV Form

    private var webdavSection: some View {
        Section {
            TextField("显示名称（例如：家里 AList）", text: $name)
            TextField("WebDAV 地址（含 /dav 路径）", text: $baseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            TextField("默认起始目录（默认 /）", text: $rootPath)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("用户名（可留空）", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码（安全存于系统钥匙串）", text: $password)
        } header: {
            Text("WebDAV 配置")
        } footer: {
            Text("例如 AList / OpenList 通常为 http://局域网IP:5244/dav 或 https://你的域名/dav。")
        }
    }

    // MARK: - Baidu Form

    private var baiduSection: some View {
        Group {
            Section("基本信息") {
                TextField("显示名称（例如：我的百度网盘）", text: $name)
                TextField("起始目录（默认 /）", text: $baiduRootPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("授权方式", selection: $baiduAuthMode) {
                    ForEach(BaiduAuthMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            if baiduAuthMode == .directToken {
                Section {
                    SecureField("Access Token（必填）", text: $baiduAccessToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Refresh Token（可选，用于自动续期）", text: $baiduRefreshToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("AppKey（可选，配合 Refresh Token 使用）", text: $baiduAppKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("SecretKey（可选，配合 Refresh Token 使用）", text: $baiduAppSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("百度网盘 Token 凭据")
                } footer: {
                    Text("可使用百度网盘开放平台授权工具获取 Access Token 填入，所有凭据均加密保存在 iPad 系统 Keychain 中。")
                }
            } else {
                Section {
                    TextField("AppKey (Client ID)", text: $baiduAppKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("SecretKey (Client Secret)", text: $baiduAppSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("回调地址 (Redirect URI)", text: $baiduRedirectURI)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await startBaiduOAuth() }
                    } label: {
                        HStack {
                            if isAuthorizing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                            }
                            Text(isAuthorizing ? "等待百度授权..." : "拉起百度账号 OAuth 授权登录")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(baiduAppKey.isEmpty || baiduAppSecret.isEmpty || isAuthorizing)

                    if !baiduAccessToken.isEmpty {
                        Label("已成功获取 Access Token", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }
                } header: {
                    Text("百度网盘开放平台 OAuth 2.0")
                } footer: {
                    Text("请先在 pan.baidu.com/union 免费创建应用，并在应用回调地址中配置 cinehub://baidu-oauth。")
                }
            }
        }
    }

    // MARK: - Actions

    private var canSave: Bool {
        if selectedType == .webdav {
            return !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            return !baiduAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func buildDraftSource(id: UUID = UUID()) -> MediaSource {
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedType == .webdav {
            return MediaSource(
                id: id,
                name: displayName.isEmpty ? "WebDAV 媒体源" : displayName,
                type: .webdav,
                baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                rootPath: rootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : rootPath.trimmingCharacters(in: .whitespacesAndNewlines),
                username: username.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else {
            return MediaSource(
                id: id,
                name: displayName.isEmpty ? "我的百度网盘" : displayName,
                type: .baiduNetdisk,
                baseURL: "https://pan.baidu.com",
                rootPath: baiduRootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : baiduRootPath.trimmingCharacters(in: .whitespacesAndNewlines),
                baiduAppKey: baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines),
                baiduRedirectURI: baiduRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    private func startBaiduOAuth() async {
        isAuthorizing = true
        statusFeedback = nil
        defer { isAuthorizing = false }
        do {
            let tokenResp = try await BaiduOAuthManager.shared.authorize(
                appKey: baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines),
                appSecret: baiduAppSecret.trimmingCharacters(in: .whitespacesAndNewlines),
                redirectURI: baiduRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            baiduAccessToken = tokenResp.accessToken ?? ""
            baiduRefreshToken = tokenResp.refreshToken ?? ""
            statusIsError = false
            statusFeedback = "百度 OAuth 授权成功，请点击「保存」完成添加。"
        } catch {
            statusIsError = true
            statusFeedback = "授权失败：\(error.localizedDescription)"
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        statusFeedback = nil
        defer { isTesting = false }

        let tempID = UUID()
        let draft = buildDraftSource(id: tempID)
        if selectedType == .baiduNetdisk {
            KeychainHelper.saveBaiduCredentials(
                accessToken: baiduAccessToken.trimmingCharacters(in: .whitespacesAndNewlines),
                refreshToken: baiduRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines),
                appSecret: baiduAppSecret.trimmingCharacters(in: .whitespacesAndNewlines),
                sourceID: tempID
            )
        }
        defer {
            if selectedType == .baiduNetdisk {
                KeychainHelper.deleteCredentials(for: tempID)
            }
        }

        do {
            let msg: String
            if selectedType == .webdav {
                let client = WebDAVClient(source: draft, password: password)
                msg = try await client.testConnection()
            } else {
                let client = BaiduNetdiskClient(source: draft)
                msg = try await client.testConnection()
            }
            statusIsError = false
            statusFeedback = msg
        } catch {
            statusIsError = true
            statusFeedback = error.localizedDescription
        }
    }

    private func saveSource() {
        let source = buildDraftSource()
        if selectedType == .webdav {
            store.addSource(source, webdavPassword: password)
        } else {
            store.addSource(
                source,
                baiduAccessToken: baiduAccessToken.trimmingCharacters(in: .whitespacesAndNewlines),
                baiduRefreshToken: baiduRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines),
                baiduAppSecret: baiduAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        dismiss()
    }
}
