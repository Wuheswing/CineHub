import Foundation

final class WebDAVClient: MediaProviderProtocol {
    let source: MediaSource
    private let password: String
    private let session: URLSession

    init(source: MediaSource, password: String, session: URLSession = .shared) {
        self.source = source
        self.password = password
        self.session = session
    }

    private var authHeaders: [String: String] {
        var headers: [String: String] = [
            "User-Agent": "CineHub-iPad/1.0"
        ]
        if !source.username.isEmpty || !password.isEmpty {
            let raw = "\(source.username):\(password)"
            if let data = raw.data(using: .utf8) {
                headers["Authorization"] = "Basic \(data.base64EncodedString())"
            }
        }
        return headers
    }

    func testConnection() async throws -> String {
        let items = try await listDirectory(at: source.rootPath.isEmpty ? "/" : source.rootPath)
        return "连接成功，当前目录发现 \(items.count) 个项目"
    }

    func listDirectory(at path: String) async throws -> [RemoteFileItem] {
        let normalizedTarget = normalizePath(path)
        let url = try buildURL(for: normalizedTarget, isDirectory: true)

        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.timeoutInterval = 60
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        for (key, value) in authHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let propfindBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:">
          <d:prop>
            <d:resourcetype/>
            <d:getcontentlength/>
            <d:getlastmodified/>
            <d:getcontenttype/>
            <d:displayname/>
          </d:prop>
        </d:propfind>
        """
        request.httpBody = propfindBody.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.parsingFailed("无效的服务器响应")
        }

        if http.statusCode == 401 || http.statusCode == 403 {
            throw ProviderError.unauthorized("WebDAV 账号或密码错误 (HTTP \(http.statusCode))")
        }
        guard (200...299).contains(http.statusCode) || http.statusCode == 207 else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw ProviderError.httpError(http.statusCode, preview)
        }

        let basePathPrefix = extractBasePathPrefix()
        let parser = WebDAVXMLParser(
            sourceID: source.id,
            requestedPath: normalizedTarget,
            basePathPrefix: basePathPrefix
        )
        let parsed = try parser.parse(data: data)

        return parsed.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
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
        let normalized = normalizePath(path)
        let streamURL = try buildURL(for: normalized, isDirectory: false)
        let subtitles = await discoverExternalSubtitlesWithTimeout(forVideoPath: normalized, timeoutSeconds: 2.5)

        return PlaybackRequest(
            title: title,
            subtitle: subtitle,
            url: streamURL,
            headers: authHeaders,
            externalSubtitles: subtitles,
            startTime: startTime,
            mediaKey: mediaKey,
            mediaItemID: mediaItemID,
            episodeID: episodeID
        )
    }

    // MARK: - Helpers

    private func discoverExternalSubtitlesWithTimeout(
        forVideoPath videoPath: String,
        timeoutSeconds: Double = 2.5
    ) async -> [ExternalSubtitle] {
        await withTaskGroup(of: [ExternalSubtitle].self) { group in
            group.addTask {
                await self.discoverExternalSubtitles(forVideoPath: videoPath)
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

    private func discoverExternalSubtitles(forVideoPath videoPath: String) async -> [ExternalSubtitle] {
        let parentDir = (videoPath as NSString).deletingLastPathComponent
        let videoStem = ((videoPath as NSString).lastPathComponent as NSString)
            .deletingPathExtension
            .lowercased()

        guard let siblings = try? await listDirectory(at: parentDir.isEmpty ? "/" : parentDir) else {
            return []
        }

        let subtitleFiles = siblings.filter(\.isSubtitleFile)
        guard !subtitleFiles.isEmpty else { return [] }

        var matched = subtitleFiles.filter { Self.subtitleMatches(subStem: $0.baseNameWithoutExtension.lowercased(), videoStem: videoStem) }

        // Fallback: if this directory contains only a single video file, attach all subtitles in the folder
        if matched.isEmpty && siblings.filter(\.isVideoFile).count == 1 {
            matched = subtitleFiles
        }

        let sorted = matched.sorted { lhs, rhs in
            let lScore = Self.subtitlePriority(name: lhs.name, videoStem: videoStem)
            let rScore = Self.subtitlePriority(name: rhs.name, videoStem: videoStem)
            if lScore != rScore { return lScore > rScore }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        var results: [ExternalSubtitle] = []
        for file in sorted {
            if let subURL = try? buildURL(for: file.path, isDirectory: false) {
                results.append(ExternalSubtitle(name: file.name, url: subURL, headers: authHeaders))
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
            // Still accept separator-delimited variants (e.g. ".chinese.chs", ".track1")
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

        // Slightly favor ASS/SRT text formats for crisp styling
        if lower.hasSuffix(".ass") || lower.hasSuffix(".ssa") {
            score += 6
        } else if lower.hasSuffix(".srt") || lower.hasSuffix(".vtt") {
            score += 4
        }

        return score
    }

    private func extractBasePathPrefix() -> String {
        guard let base = URL(string: source.normalizedBaseURL) else { return "" }
        let path = base.path
        if path == "/" { return "" }
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    func buildURL(for path: String, isDirectory: Bool) throws -> URL {
        let baseStr = source.normalizedBaseURL
        guard !baseStr.isEmpty, var components = URLComponents(string: baseStr) else {
            throw ProviderError.invalidURL(source.baseURL)
        }

        let basePath = components.path == "/" ? "" : components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let relativeSegments = path
            .split(separator: "/")
            .map { String($0) }

        var allSegments: [String] = []
        if !basePath.isEmpty {
            allSegments.append(contentsOf: basePath.split(separator: "/").map(String.init))
        }
        allSegments.append(contentsOf: relativeSegments)

        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        let encodedSegments = allSegments.map { segment -> String in
            segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
        }

        var joinedPath = "/" + encodedSegments.joined(separator: "/")
        if isDirectory && !joinedPath.hasSuffix("/") {
            joinedPath += "/"
        }

        components.percentEncodedPath = joinedPath
        guard let finalURL = components.url else {
            throw ProviderError.invalidURL("\(baseStr)\(path)")
        }
        return finalURL
    }
}

// MARK: - RFC 4918 XML Parser

private final class WebDAVXMLParser: NSObject, XMLParserDelegate {
    private let sourceID: UUID
    private let requestedPath: String
    private let basePathPrefix: String

    private var results: [RemoteFileItem] = []
    private var currentHref: String = ""
    private var currentDisplayName: String = ""
    private var currentContentLength: Int64 = 0
    private var currentLastModified: Date?
    private var currentContentType: String?
    private var currentIsCollection: Bool = false

    private var insideResponse = false
    private var insideResourceType = false
    private var currentElement = ""
    private var textBuffer = ""

    private static let httpDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return df
    }()

    private static let isoDateFormatter = ISO8601DateFormatter()

    init(sourceID: UUID, requestedPath: String, basePathPrefix: String) {
        self.sourceID = sourceID
        self.requestedPath = requestedPath
        self.basePathPrefix = basePathPrefix
    }

    func parse(data: Data) throws -> [RemoteFileItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "XML 解析异常"
            throw ProviderError.parsingFailed(reason)
        }
        return results
    }

    private func localTagName(_ elementName: String) -> String {
        if let idx = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: idx)...]).lowercased()
        }
        return elementName.lowercased()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = localTagName(elementName)
        currentElement = tag
        textBuffer = ""

        if tag == "response" {
            insideResponse = true
            currentHref = ""
            currentDisplayName = ""
            currentContentLength = 0
            currentLastModified = nil
            currentContentType = nil
            currentIsCollection = false
        } else if insideResponse && tag == "resourcetype" {
            insideResourceType = true
        } else if insideResourceType && tag == "collection" {
            currentIsCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = localTagName(elementName)
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if insideResponse {
            switch tag {
            case "href":
                currentHref = trimmed
            case "displayname":
                currentDisplayName = trimmed
            case "getcontentlength":
                currentContentLength = Int64(trimmed) ?? 0
            case "getlastmodified":
                currentLastModified = Self.httpDateFormatter.date(from: trimmed)
                    ?? Self.isoDateFormatter.date(from: trimmed)
            case "getcontenttype":
                currentContentType = trimmed.isEmpty ? nil : trimmed
            case "resourcetype":
                insideResourceType = false
            case "response":
                finalizeCurrentItem()
                insideResponse = false
            default:
                break
            }
        }
        textBuffer = ""
        currentElement = ""
    }

    private func finalizeCurrentItem() {
        guard !currentHref.isEmpty else { return }

        var rawPath: String
        if let parsedURL = URL(string: currentHref), parsedURL.scheme != nil {
            rawPath = parsedURL.path
        } else {
            rawPath = currentHref.removingPercentEncoding ?? currentHref
        }
        // Handle servers that double-encode or mix raw UTF-8 with percent encoding
        if rawPath.contains("%"), let decoded = rawPath.removingPercentEncoding {
            rawPath = decoded
        }

        // Remove WebDAV base URL path prefix (e.g. /dav) if present
        if !basePathPrefix.isEmpty {
            let decodedPrefix = basePathPrefix.removingPercentEncoding ?? basePathPrefix
            if rawPath.hasPrefix(decodedPrefix) {
                rawPath = String(rawPath.dropFirst(decodedPrefix.count))
            }
        }

        let isTrailingSlash = rawPath.hasSuffix("/")
        var normalized = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalized.hasPrefix("/") { normalized = "/" + normalized }
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }

        let cleanRequested = requestedPath.count > 1 && requestedPath.hasSuffix("/")
            ? String(requestedPath.dropLast())
            : requestedPath

        // Skip the directory itself
        if normalized == cleanRequested {
            return
        }

        let isDir = currentIsCollection || isTrailingSlash
        let fallbackName = (normalized as NSString).lastPathComponent
        let name = currentDisplayName.isEmpty ? fallbackName : currentDisplayName
        guard !name.isEmpty, name != "." else { return }

        let item = RemoteFileItem(
            sourceID: sourceID,
            name: name,
            path: normalized,
            isDirectory: isDir,
            size: isDir ? 0 : currentContentLength,
            modifiedAt: currentLastModified,
            fsId: nil,
            mimeType: currentContentType
        )
        results.append(item)
    }
}
