import Foundation
import AuthenticationServices
import UIKit

final class BaiduNetdiskClient: MediaProviderProtocol {
    let source: MediaSource
    private let session: URLSession

    private static let baiduStreamUserAgent = "pan.baidu.com"

    init(source: MediaSource, session: URLSession = .shared) {
        self.source = source
        self.session = session
    }

    private var currentAccessToken: String {
        KeychainHelper.baiduAccessToken(for: source.id)
    }

    func testConnection() async throws -> String {
        let info = try await fetchUserInfo()
        let vipLabel: String
        switch info.vipType {
        case 2: vipLabel = "SVIP"
        case 1: vipLabel = "VIP"
        default: vipLabel = "普通用户"
        }
        return "已连接百度网盘：\(info.baiduName) (\(vipLabel))"
    }

    func fetchUserInfo() async throws -> BaiduUserInfo {
        let token = try await ensureValidAccessToken()
        var components = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/nas")!
        components.queryItems = [
            URLQueryItem(name: "method", value: "uinfo"),
            URLQueryItem(name: "access_token", value: token)
        ]

        let data = try await performAuthorizedGET(url: components.url!)
        let decoded = try JSONDecoder().decode(BaiduUserInfoResponse.self, from: data)
        if let errno = decoded.errno, errno != 0 {
            throw mapBaiduError(errno: errno, errmsg: decoded.errmsg)
        }
        return BaiduUserInfo(
            baiduName: decoded.baiduName ?? decoded.netdiskName ?? "百度网盘用户",
            vipType: decoded.vipType ?? 0
        )
    }

    func fetchQuotaInfo() async throws -> BaiduQuotaInfo {
        let token = try await ensureValidAccessToken()
        var components = URLComponents(string: "https://pan.baidu.com/api/quota")!
        components.queryItems = [
            URLQueryItem(name: "checkfree", value: "1"),
            URLQueryItem(name: "checkexpire", value: "1"),
            URLQueryItem(name: "access_token", value: token)
        ]

        let data = try await performAuthorizedGET(url: components.url!)
        let decoded = try JSONDecoder().decode(BaiduQuotaResponse.self, from: data)
        if let errno = decoded.errno, errno != 0 {
            throw mapBaiduError(errno: errno, errmsg: decoded.errmsg)
        }
        return BaiduQuotaInfo(
            totalBytes: decoded.total ?? 0,
            usedBytes: decoded.used ?? 0
        )
    }

    func listDirectory(at path: String) async throws -> [RemoteFileItem] {
        let dir = normalizePath(path)
        var allItems: [RemoteFileItem] = []
        var start = 0
        let limit = 1000

        while true {
            let token = try await ensureValidAccessToken()
            var components = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")!
            components.queryItems = [
                URLQueryItem(name: "method", value: "list"),
                URLQueryItem(name: "dir", value: dir),
                URLQueryItem(name: "order", value: "name"),
                URLQueryItem(name: "start", value: "\(start)"),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "web", value: "web"),
                URLQueryItem(name: "access_token", value: token)
            ]

            let data = try await performAuthorizedGET(url: components.url!)
            let decoded = try JSONDecoder().decode(BaiduFileListResponse.self, from: data)
            if decoded.errno != 0 {
                throw mapBaiduError(errno: decoded.errno, errmsg: decoded.errmsg)
            }

            let batch = decoded.list ?? []
            for entry in batch {
                let item = RemoteFileItem(
                    sourceID: source.id,
                    name: entry.serverFilename,
                    path: entry.path,
                    isDirectory: entry.isdir == 1,
                    size: entry.size,
                    modifiedAt: Date(timeIntervalSince1970: TimeInterval(entry.serverMtime)),
                    fsId: entry.fsId,
                    mimeType: nil
                )
                allItems.append(item)
            }

            if batch.count < limit {
                break
            }
            start += limit
        }

        return allItems.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Fast recursive scan using Baidu `xpan/multimedia?method=listall` (1,000 items/request, unlimited depth),
    /// with automatic fallback to rate-limited BFS if `listall` is restricted (e.g. errno 20020).
    func collectVideoFiles(
        in rootPath: String,
        maxDepth: Int = 10,
        onProgress: (@Sendable (String, Int) async -> Void)? = nil
    ) async throws -> ScanCollectionResult {
        let dir = normalizePath(rootPath)
        do {
            let fastFiles = try await listAllRecursiveVideos(in: dir, onProgress: onProgress)
            if !fastFiles.isEmpty {
                return ScanCollectionResult(videoFiles: fastFiles, skippedFolderCount: 0)
            }
        } catch {
            // Fall back to throttled BFS when `listall` returns errno 20020 or is unavailable
            await onProgress?("切换逐级安全扫描模式...", 0)
        }

        // Throttled BFS (~250ms per subfolder) to stay comfortably within Baidu QPS limits
        return try await bfsCollectVideoFiles(
            in: dir,
            maxDepth: maxDepth,
            delayNanoseconds: 250_000_000,
            onProgress: onProgress
        )
    }

    private func listAllRecursiveVideos(
        in dir: String,
        onProgress: (@Sendable (String, Int) async -> Void)?
    ) async throws -> [RemoteFileItem] {
        var collected: [RemoteFileItem] = []
        var cursor = 0
        let limit = 1000
        var page = 0

        while true {
            try Task.checkCancellation()
            page += 1
            await onProgress?("正在极速递归扫描百度网盘（第 \(page) 页）...", collected.count)

            let token = try await ensureValidAccessToken()
            var components = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia")!
            components.queryItems = [
                URLQueryItem(name: "method", value: "listall"),
                URLQueryItem(name: "path", value: dir),
                URLQueryItem(name: "recursion", value: "1"),
                URLQueryItem(name: "start", value: "\(cursor)"),
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "web", value: "1"),
                URLQueryItem(name: "access_token", value: token)
            ]

            let data = try await performAuthorizedGET(url: components.url!)
            let decoded = try JSONDecoder().decode(BaiduListAllResponse.self, from: data)
            if decoded.errno != 0 {
                throw mapBaiduError(errno: decoded.errno, errmsg: decoded.errmsg)
            }

            let batch = decoded.list ?? []
            for entry in batch where entry.isdir == 0 {
                let item = RemoteFileItem(
                    sourceID: source.id,
                    name: entry.serverFilename,
                    path: entry.path,
                    isDirectory: false,
                    size: entry.size,
                    modifiedAt: Date(timeIntervalSince1970: TimeInterval(entry.serverMtime)),
                    fsId: entry.fsId,
                    mimeType: nil
                )
                if item.isVideoFile {
                    collected.append(item)
                }
            }

            let hasMore = (decoded.hasMore ?? 0) == 1
            let nextCursor = decoded.cursor ?? (cursor + batch.count)
            if !hasMore || batch.isEmpty || nextCursor <= cursor {
                break
            }
            cursor = nextCursor
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        return collected
    }

    func resolvePlayback(
        path: String,
        fsId: Int64?,
        title: String,
        subtitle: String?,
        mediaKey: String,
        mediaItemID: String?,
        episodeID: String?,
        startTime: Double
    ) async throws -> PlaybackRequest {
        let token = try await ensureValidAccessToken()
        let resolvedFsId: Int64
        if let fsId {
            resolvedFsId = fsId
        } else {
            resolvedFsId = try await lookupFsId(for: path)
        }

        async let metasTask = fetchFileMetas(fsIds: [resolvedFsId])
        async let subtitlesTask = discoverExternalSubtitlesWithTimeout(
            forVideoPath: path,
            token: token,
            timeoutSeconds: 2.5
        )

        let metas = try await metasTask
        guard let meta = metas.first, let rawDlink = meta.dlink, !rawDlink.isEmpty else {
            throw ProviderError.fileNotFound("未能获取百度网盘播放直链 (dlink)")
        }

        let latestToken = (try? await ensureValidAccessToken()) ?? token
        let separator = rawDlink.contains("?") ? "&" : "?"
        let playableURLString = "\(rawDlink)\(separator)access_token=\(latestToken)"
        guard let streamURL = URL(string: playableURLString) else {
            throw ProviderError.invalidURL(playableURLString)
        }

        let headers = [
            "User-Agent": Self.baiduStreamUserAgent
        ]

        // Discover matching external subtitles concurrently with a soft timeout so playback opens fast
        let externalSubtitles = await subtitlesTask

        return PlaybackRequest(
            title: title,
            subtitle: subtitle,
            url: streamURL,
            headers: headers,
            externalSubtitles: externalSubtitles,
            startTime: startTime,
            mediaKey: mediaKey,
            mediaItemID: mediaItemID,
            episodeID: episodeID
        )
    }

    // MARK: - Internal API Calls

    private func lookupFsId(for path: String) async throws -> Int64 {
        let normalized = normalizePath(path)
        let parent = (normalized as NSString).deletingLastPathComponent
        let siblings = try await listDirectory(at: parent.isEmpty ? "/" : parent)
        if let matched = siblings.first(where: { $0.path == normalized }), let fsId = matched.fsId {
            return fsId
        }
        throw ProviderError.fileNotFound(path)
    }

    private func fetchFileMetas(fsIds: [Int64]) async throws -> [BaiduFileMeta] {
        let token = try await ensureValidAccessToken()
        let fsIdsParam = "[\(fsIds.map(String.init).joined(separator: ","))]"
        var components = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia")!
        components.queryItems = [
            URLQueryItem(name: "method", value: "filemetas"),
            URLQueryItem(name: "fsids", value: fsIdsParam),
            URLQueryItem(name: "dlink", value: "1"),
            URLQueryItem(name: "access_token", value: token)
        ]

        let data = try await performAuthorizedGET(url: components.url!)
        let decoded = try JSONDecoder().decode(BaiduFileMetasResponse.self, from: data)
        if decoded.errno != 0 {
            throw mapBaiduError(errno: decoded.errno, errmsg: decoded.errmsg)
        }
        return decoded.list ?? []
    }

    private func discoverExternalSubtitlesWithTimeout(
        forVideoPath path: String,
        token: String,
        timeoutSeconds: Double = 2.5
    ) async -> [ExternalSubtitle] {
        await withTaskGroup(of: [ExternalSubtitle].self) { group in
            group.addTask {
                await self.discoverExternalSubtitles(forVideoPath: path, token: token)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                return []
            }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }

    private func discoverExternalSubtitles(forVideoPath path: String, token: String) async -> [ExternalSubtitle] {
        let parent = (path as NSString).deletingLastPathComponent
        let videoStem = ((path as NSString).lastPathComponent as NSString)
            .deletingPathExtension
            .lowercased()

        guard let siblings = try? await listDirectory(at: parent.isEmpty ? "/" : parent) else {
            return []
        }

        let subtitleFiles = siblings.filter(\.isSubtitleFile)
        guard !subtitleFiles.isEmpty else { return [] }

        var matched = subtitleFiles.filter {
            Self.subtitleMatches(subStem: $0.baseNameWithoutExtension.lowercased(), videoStem: videoStem)
        }

        // Fallback: if this directory has only a single video file, attach all subtitles in the folder
        if matched.isEmpty && siblings.filter(\.isVideoFile).count == 1 {
            matched = subtitleFiles
        }

        let sortedSubs = matched.sorted { lhs, rhs in
            let lScore = Self.subtitlePriority(name: lhs.name, videoStem: videoStem)
            let rScore = Self.subtitlePriority(name: rhs.name, videoStem: videoStem)
            if lScore != rScore { return lScore > rScore }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let subIds = sortedSubs.compactMap(\.fsId)
        guard !subIds.isEmpty, let metas = try? await fetchFileMetas(fsIds: subIds) else {
            return []
        }

        let latestToken = (try? await ensureValidAccessToken()) ?? token
        let metaById = Dictionary(uniqueKeysWithValues: metas.map { ($0.fsId, $0) })
        var results: [ExternalSubtitle] = []
        for sub in sortedSubs {
            guard let fsId = sub.fsId,
                  let dlink = metaById[fsId]?.dlink,
                  !dlink.isEmpty else { continue }
            let sep = dlink.contains("?") ? "&" : "?"
            if let url = URL(string: "\(dlink)\(sep)access_token=\(latestToken)") {
                results.append(ExternalSubtitle(
                    name: sub.name,
                    url: url,
                    headers: ["User-Agent": Self.baiduStreamUserAgent]
                ))
            }
        }
        return results
    }

    private static let subtitleSuffixTokens: Set<String> = [
        "chs", "cht", "sc", "tc", "zh", "zh-cn", "zh-tw", "zh-hk", "zh-sg",
        "zh-hans", "zh-hant", "chi", "zho", "gb", "big5", "jpsc", "jptc",
        "chs&eng", "chs-eng", "chs_eng", "cht&eng", "zh&en", "scjp", "tcjp",
        "eng", "en", "jpn", "jp", "ja", "kor", "ko", "fre", "fr", "spa", "es",
        "default", "forced", "sdh", "ass", "srt", "vtt",
        "简", "繁", "中", "简中", "繁中", "简体", "繁体", "中文", "双语", "中英", "特效", "简日", "繁日"
    ]

    private static func subtitleMatches(subStem: String, videoStem: String) -> Bool {
        if subStem == videoStem { return true }
        let separators: [String] = [".", "_", "-", " "]
        for sep in separators where subStem.hasPrefix(videoStem + sep) {
            let suffix = String(subStem.dropFirst(videoStem.count + sep.count))
            if suffix.isEmpty { return true }
            let parts = suffix
                .split(whereSeparator: { $0 == "." || $0 == "_" || $0 == " " })
                .map(String.init)
            if parts.contains(where: { subtitleSuffixTokens.contains($0) || $0.hasPrefix("zh-") || $0.hasPrefix("en-") }) {
                return true
            }
            if !suffix.contains(" ") || parts.count <= 3 {
                return true
            }
        }
        return false
    }

    private static func subtitlePriority(name: String, videoStem: String) -> Int {
        let lower = name.lowercased()
        let stem = (name as NSString).deletingPathExtension.lowercased()
        var score = 0

        let tagRegion: String
        if stem == videoStem {
            score += 40
            tagRegion = ""
        } else if stem.hasPrefix(videoStem) {
            score += 25
            tagRegion = String(stem.dropFirst(videoStem.count))
        } else {
            tagRegion = stem
        }

        // Match language markers only against the suffix/tag region so video titles like "KGB" or "中国" don't skew priority
        let tokens = Set(
            tagRegion
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" })
                .map(String.init)
        )
        let simplifiedTokenMatches: Set<String> = ["chs", "sc", "zh-cn", "zh-hans", "jpsc", "chs&eng", "chs-eng", "zh&en", "scjp", "gb"]
        let generalChineseTokenMatches: Set<String> = ["zh", "chi", "zho"]
        let traditionalTokenMatches: Set<String> = ["cht", "tc", "zh-tw", "zh-hk", "zh-hant", "jptc", "cht&eng", "tcjp", "big5"]
        let englishTokenMatches: Set<String> = ["eng", "en", "en-us", "en-gb"]

        if !tokens.isDisjoint(with: simplifiedTokenMatches)
            || tagRegion.contains("简") || tagRegion.contains("双语") || tagRegion.contains("中英") || tagRegion.contains("chs") || tagRegion.contains("zh-cn") || tagRegion.contains("zh-hans") {
            score += 120
        } else if !tokens.isDisjoint(with: generalChineseTokenMatches)
            || tagRegion.contains("中文") || tagRegion.contains("中字") || tagRegion.contains("中") {
            score += 105
        } else if !tokens.isDisjoint(with: traditionalTokenMatches)
            || tagRegion.contains("繁") || tagRegion.contains("cht") || tagRegion.contains("zh-tw") || tagRegion.contains("zh-hant") {
            score += 90
        } else if !tokens.isDisjoint(with: englishTokenMatches) {
            score += 20
        }

        if lower.hasSuffix(".ass") || lower.hasSuffix(".ssa") {
            score += 6
        } else if lower.hasSuffix(".srt") || lower.hasSuffix(".vtt") {
            score += 4
        }

        return score
    }

    private func performAuthorizedGET(url: URL, allowRefreshRetry: Bool = true, rateLimitAttempt: Int = 0) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue(Self.baiduStreamUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.parsingFailed("无效响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProviderError.httpError(http.statusCode, "百度网盘接口 HTTP 异常")
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errno = json["errno"] as? Int {
            // Auto backoff & retry on Baidu QPS rate limit (errno 31034 / 31066 / 429)
            if (errno == 31034 || errno == 31066) && rateLimitAttempt < 3 {
                try Task.checkCancellation()
                let delaySec = UInt64(1 << rateLimitAttempt)
                try await Task.sleep(nanoseconds: delaySec * 1_000_000_000)
                return try await performAuthorizedGET(
                    url: url,
                    allowRefreshRetry: allowRefreshRetry,
                    rateLimitAttempt: rateLimitAttempt + 1
                )
            }

            // Check for token expiration errno (111 or -6) and attempt automatic token refresh
            if allowRefreshRetry && (errno == 111 || errno == -6) {
                if let newToken = try? await refreshAccessToken() {
                    if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                        comps.queryItems = (comps.queryItems ?? []).map { item in
                            item.name == "access_token"
                                ? URLQueryItem(name: "access_token", value: newToken)
                                : item
                        }
                        if let retriedURL = comps.url {
                            return try await performAuthorizedGET(url: retriedURL, allowRefreshRetry: false)
                        }
                    }
                }
            }
        }

        return data
    }

    func refreshAccessToken() async throws -> String {
        let refreshToken = KeychainHelper.baiduRefreshToken(for: source.id)
        let sourceSecret = KeychainHelper.baiduAppSecret(for: source.id)
        let appSecret = sourceSecret.isEmpty ? KeychainHelper.globalBaiduAppSecret() : sourceSecret
        guard !refreshToken.isEmpty, !source.baiduAppKey.isEmpty, !appSecret.isEmpty else {
            throw ProviderError.unauthorized("缺少 Refresh Token 或 AppKey/SecretKey，请重新授权")
        }

        var components = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: source.baiduAppKey),
            URLQueryItem(name: "client_secret", value: appSecret)
        ]

        let (data, _) = try await session.data(from: components.url!)
        let tokenResp = try JSONDecoder().decode(BaiduOAuthTokenResponse.self, from: data)
        guard let newAccess = tokenResp.accessToken, !newAccess.isEmpty else {
            throw ProviderError.unauthorized(tokenResp.errorDescription ?? "刷新令牌失败")
        }

        KeychainHelper.saveBaiduCredentials(
            accessToken: newAccess,
            refreshToken: tokenResp.refreshToken,
            appSecret: sourceSecret.isEmpty ? appSecret : nil,
            sourceID: source.id
        )
        return newAccess
    }

    private func ensureValidAccessToken() async throws -> String {
        let token = currentAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            return token
        }

        let refreshToken = KeychainHelper.baiduRefreshToken(for: source.id)
        let sourceSecret = KeychainHelper.baiduAppSecret(for: source.id)
        let appSecret = sourceSecret.isEmpty ? KeychainHelper.globalBaiduAppSecret() : sourceSecret
        if !refreshToken.isEmpty && !source.baiduAppKey.isEmpty && !appSecret.isEmpty {
            return try await refreshAccessToken()
        }

        throw ProviderError.unauthorized("尚未填入或获取百度网盘 Access Token")
    }

    private func mapBaiduError(errno: Int, errmsg: String?) -> ProviderError {
        switch errno {
        case -6, 111:
            return .unauthorized("百度网盘 Access Token 无效或已过期 (errno=\(errno))")
        case -9:
            return .fileNotFound("目录或文件不存在 (errno=-9)")
        case 31034:
            return .apiError(errno, "请求过于频繁，请稍后再试")
        default:
            return .apiError(errno, errmsg ?? "百度网盘接口错误")
        }
    }
}

// MARK: - Baidu OAuth 2.0 Helper

@MainActor
final class BaiduOAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = BaiduOAuthManager()
    private var currentSession: ASWebAuthenticationSession?

    func authorize(
        appKey: String,
        appSecret: String,
        redirectURI: String
    ) async throws -> BaiduOAuthTokenResponse {
        var authComponents = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/authorize")!
        authComponents.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: "basic,netdisk"),
            URLQueryItem(name: "display", value: "mobile")
        ]

        guard let authURL = authComponents.url,
              let callbackScheme = URL(string: redirectURI)?.scheme else {
            throw ProviderError.invalidURL("无效的 OAuth 回调地址：\(redirectURI)")
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackScheme
            ) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: ProviderError.unauthorized("用户取消了授权"))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.currentSession = session
            session.start()
        }

        guard let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw ProviderError.unauthorized("回调中未找到授权码 code")
        }

        var tokenComponents = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        tokenComponents.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "client_secret", value: appSecret),
            URLQueryItem(name: "redirect_uri", value: redirectURI)
        ]

        let (data, _) = try await URLSession.shared.data(from: tokenComponents.url!)
        let tokenResponse = try JSONDecoder().decode(BaiduOAuthTokenResponse.self, from: data)
        guard let access = tokenResponse.accessToken, !access.isEmpty else {
            throw ProviderError.unauthorized(tokenResponse.errorDescription ?? "换取 Access Token 失败")
        }
        return tokenResponse
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

// MARK: - Baidu API DTOs

struct BaiduUserInfo {
    let baiduName: String
    let vipType: Int
}

private struct BaiduUserInfoResponse: Decodable {
    let errno: Int?
    let errmsg: String?
    let baiduName: String?
    let netdiskName: String?
    let vipType: Int?

    enum CodingKeys: String, CodingKey {
        case errno, errmsg
        case baiduName = "baidu_name"
        case netdiskName = "netdisk_name"
        case vipType = "vip_type"
    }
}

private struct BaiduQuotaResponse: Decodable {
    let errno: Int?
    let errmsg: String?
    let total: Int64?
    let used: Int64?
}

private struct BaiduFileListResponse: Decodable {
    let errno: Int
    let errmsg: String?
    let list: [BaiduFileEntry]?
}

private struct BaiduListAllResponse: Decodable {
    let errno: Int
    let errmsg: String?
    let hasMore: Int?
    let cursor: Int?
    let list: [BaiduFileEntry]?

    enum CodingKeys: String, CodingKey {
        case errno, errmsg, cursor, list
        case hasMore = "has_more"
    }
}

private struct BaiduFileEntry: Decodable {
    let fsId: Int64
    let path: String
    let serverFilename: String
    let size: Int64
    let isdir: Int
    let serverMtime: Int64

    enum CodingKeys: String, CodingKey {
        case fsId = "fs_id"
        case path
        case serverFilename = "server_filename"
        case size, isdir
        case serverMtime = "server_mtime"
    }
}

private struct BaiduFileMetasResponse: Decodable {
    let errno: Int
    let errmsg: String?
    let list: [BaiduFileMeta]?
}

private struct BaiduFileMeta: Decodable {
    let fsId: Int64
    let filename: String?
    let dlink: String?

    enum CodingKeys: String, CodingKey {
        case fsId = "fs_id"
        case filename
        case dlink
    }
}

struct BaiduOAuthTokenResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case errorDescription = "error_description"
    }
}
