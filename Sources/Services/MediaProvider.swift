import Foundation

enum ProviderError: LocalizedError {
    case invalidURL(String)
    case unauthorized(String)
    case httpError(Int, String)
    case apiError(Int, String)
    case parsingFailed(String)
    case fileNotFound(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let detail):
            return "地址格式无效：\(detail)"
        case .unauthorized(let detail):
            return "认证失败或授权已过期：\(detail)"
        case .httpError(let code, let detail):
            return "网络请求失败 (HTTP \(code))：\(detail)"
        case .apiError(let code, let detail):
            return "接口返回错误 (\(code))：\(detail)"
        case .parsingFailed(let detail):
            return "数据解析失败：\(detail)"
        case .fileNotFound(let detail):
            return "未找到目标文件：\(detail)"
        case .unsupported(let detail):
            return "暂不支持该操作：\(detail)"
        }
    }
}

struct ScanCollectionResult {
    let videoFiles: [RemoteFileItem]
    let skippedFolderCount: Int
}

protocol MediaProviderProtocol {
    var source: MediaSource { get }
    func testConnection() async throws -> String
    func listDirectory(at path: String) async throws -> [RemoteFileItem]
    func collectVideoFiles(
        in rootPath: String,
        maxDepth: Int,
        onProgress: (@Sendable (String, Int) async -> Void)?
    ) async throws -> ScanCollectionResult
    func resolvePlayback(
        path: String,
        fsId: Int64?,
        title: String,
        subtitle: String?,
        mediaKey: String,
        mediaItemID: String?,
        episodeID: String?,
        startTime: Double
    ) async throws -> PlaybackRequest
}

extension MediaProviderProtocol {
    /// Resilient breadth-first scan with per-folder retry so one failing subfolder never aborts a large scan.
    func collectVideoFiles(
        in rootPath: String,
        maxDepth: Int = 10,
        onProgress: (@Sendable (String, Int) async -> Void)? = nil
    ) async throws -> ScanCollectionResult {
        try await bfsCollectVideoFiles(in: rootPath, maxDepth: maxDepth, delayNanoseconds: 0, onProgress: onProgress)
    }

    func bfsCollectVideoFiles(
        in rootPath: String,
        maxDepth: Int,
        delayNanoseconds: UInt64,
        onProgress: (@Sendable (String, Int) async -> Void)?
    ) async throws -> ScanCollectionResult {
        var collected: [RemoteFileItem] = []
        var skippedFolders = 0
        let normalizedRoot = normalizePath(rootPath)
        var queue: [(path: String, depth: Int)] = [(normalizedRoot, 0)]
        var visited: Set<String> = []

        while !queue.isEmpty {
            try Task.checkCancellation()
            let current = queue.removeFirst()
            guard !visited.contains(current.path) else { continue }
            visited.insert(current.path)

            await onProgress?("正在扫描：\(current.path)（队列剩余 \(queue.count) 个目录）", collected.count)

            if delayNanoseconds > 0 && visited.count > 1 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }

            let children: [RemoteFileItem]
            do {
                children = try await listDirectoryWithRetry(at: current.path)
            } catch {
                // If the root folder itself fails, propagate error so user knows why
                if current.path == normalizedRoot {
                    throw error
                }
                skippedFolders += 1
                continue
            }

            for item in children {
                if item.isDirectory {
                    if current.depth < maxDepth {
                        let normalizedChild = normalizePath(item.path)
                        if !visited.contains(normalizedChild) {
                            queue.append((normalizedChild, current.depth + 1))
                        }
                    }
                } else if item.isVideoFile {
                    collected.append(item)
                }
            }
        }

        return ScanCollectionResult(videoFiles: collected, skippedFolderCount: skippedFolders)
    }

    private func listDirectoryWithRetry(at path: String, maxAttempts: Int = 2) async throws -> [RemoteFileItem] {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            do {
                return try await listDirectory(at: path)
            } catch {
                lastError = error
                if attempt + 1 < maxAttempts {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                }
            }
        }
        throw lastError ?? ProviderError.parsingFailed("无法读取目录：\(path)")
    }

    func normalizePath(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "/" }
        if !value.hasPrefix("/") { value = "/" + value }
        while value.count > 1 && value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}

enum MediaProviderFactory {
    static func makeProvider(for source: MediaSource) -> MediaProviderProtocol {
        switch source.type {
        case .webdav:
            let password = KeychainHelper.webDAVPassword(for: source.id)
            return WebDAVClient(source: source, password: password)
        case .baiduNetdisk:
            return BaiduNetdiskClient(source: source)
        case .demo:
            return DemoMediaProvider(source: source)
        }
    }
}

// MARK: - Demo Provider

final class DemoMediaProvider: MediaProviderProtocol {
    let source: MediaSource

    init(source: MediaSource) {
        self.source = source
    }

    func testConnection() async throws -> String {
        "演示源连接正常"
    }

    func listDirectory(at path: String) async throws -> [RemoteFileItem] {
        []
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
        guard let url = URL(string: path) else {
            throw ProviderError.invalidURL(path)
        }
        return PlaybackRequest(
            title: title,
            subtitle: subtitle,
            url: url,
            headers: [:],
            externalSubtitles: [],
            startTime: startTime,
            mediaKey: mediaKey,
            mediaItemID: mediaItemID,
            episodeID: episodeID
        )
    }
}
