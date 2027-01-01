import Foundation

// MARK: - Media Source

enum SourceType: String, Codable, CaseIterable, Identifiable, Hashable {
    case webdav = "webdav"
    case baiduNetdisk = "baidu_netdisk"
    case demo = "demo"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .webdav: return "WebDAV (AList / OpenList / NAS)"
        case .baiduNetdisk: return "百度网盘"
        case .demo: return "内置演示源"
        }
    }

    var shortName: String {
        switch self {
        case .webdav: return "WebDAV"
        case .baiduNetdisk: return "百度网盘"
        case .demo: return "演示"
        }
    }

    var systemImage: String {
        switch self {
        case .webdav: return "server.rack"
        case .baiduNetdisk: return "cloud.fill"
        case .demo: return "sparkles.tv"
        }
    }
}

struct MediaSource: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var type: SourceType

    // WebDAV fields
    var baseURL: String = ""
    var rootPath: String = "/"
    var username: String = ""

    // Baidu Netdisk fields (non-secret metadata; secret & tokens stored in Keychain)
    var baiduAppKey: String = ""
    var baiduRedirectURI: String = "cinehub://baidu-oauth"
    var baiduUserName: String = ""

    // Library folders added for poster-wall scraping
    var libraryFolders: [String] = []
    var createdAt: Date = Date()
    var lastSyncedAt: Date?

    var normalizedBaseURL: String {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

// MARK: - Remote File Browser Item

struct RemoteFileItem: Identifiable, Codable, Hashable {
    var id: String { "\(sourceID.uuidString):\(path)" }
    let sourceID: UUID
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64
    let modifiedAt: Date?
    let fsId: Int64?
    let mimeType: String?

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    var baseNameWithoutExtension: String {
        (name as NSString).deletingPathExtension
    }

    var isVideoFile: Bool {
        guard !isDirectory else { return false }
        return Self.supportedVideoExtensions.contains(fileExtension)
    }

    var isSubtitleFile: Bool {
        guard !isDirectory else { return false }
        return Self.supportedSubtitleExtensions.contains(fileExtension)
    }

    var formattedSize: String {
        guard !isDirectory else { return "文件夹" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    static let supportedVideoExtensions: Set<String> = [
        "mp4", "mkv", "mov", "avi", "wmv", "flv", "webm",
        "m4v", "ts", "m2ts", "mts", "rmvb", "mpg", "mpeg",
        "3gp", "vob", "iso", "m3u8"
    ]

    static let supportedSubtitleExtensions: Set<String> = [
        "srt", "ass", "ssa", "vtt", "sub", "idx", "sup"
    ]
}

// MARK: - Poster Wall Media Models

enum MediaType: String, Codable, CaseIterable, Hashable {
    case movie
    case tvShow

    var displayName: String {
        switch self {
        case .movie: return "电影"
        case .tvShow: return "剧集"
        }
    }
}

struct MediaItem: Identifiable, Codable, Hashable {
    var id: String
    var type: MediaType
    var title: String
    var originalTitle: String?
    var overview: String
    var year: Int?
    var rating: Double?
    var genres: [String]
    var runtimeMinutes: Int?
    var tmdbID: Int?
    var posterURL: String?
    var backdropURL: String?
    var tagline: String?
    var cast: [String]

    var sourceID: UUID
    var filePath: String?
    var fsId: Int64?
    var fileSize: Int64?
    var qualityTags: [String]
    var episodes: [EpisodeItem]
    var addedAt: Date
    var isFavorite: Bool = false

    // Optional TMDB collection metadata (for grouping movie sequels into one master entry)
    var collectionID: Int? = nil
    var collectionName: String? = nil
    var collectionPosterURL: String? = nil
    var collectionBackdropURL: String? = nil

    // Runtime-only aggregated movie installments (populated on displayItems, never persisted on raw items)
    var seriesInstallments: [MediaItem]? = nil

    // Optional direct URL for demo/public items
    var directStreamURL: String?

    var isMovieSeries: Bool {
        type == .movie && (seriesInstallments?.count ?? 0) > 1
    }

    var installmentCount: Int {
        seriesInstallments?.count ?? 1
    }

    var yearSpanText: String? {
        if isMovieSeries, let list = seriesInstallments {
            let years = list.compactMap(\.year)
            if let minY = years.min(), let maxY = years.max() {
                return minY == maxY ? "\(minY)" : "\(minY)–\(maxY)"
            }
        }
        return year.map(String.init)
    }

    var sortedEpisodes: [EpisodeItem] {
        episodes.sorted { lhs, rhs in
            if lhs.seasonNumber != rhs.seasonNumber {
                return lhs.seasonNumber < rhs.seasonNumber
            }
            return lhs.episodeNumber < rhs.episodeNumber
        }
    }

    var seasonNumbers: [Int] {
        Array(Set(episodes.map(\.seasonNumber))).sorted()
    }

    func episodes(forSeason season: Int) -> [EpisodeItem] {
        sortedEpisodes.filter { $0.seasonNumber == season }
    }

    var formattedRating: String? {
        guard let rating, rating > 0 else { return nil }
        return String(format: "%.1f", rating)
    }

    var formattedRuntime: String? {
        guard let runtimeMinutes, runtimeMinutes > 0 else { return nil }
        let hours = runtimeMinutes / 60
        let mins = runtimeMinutes % 60
        if hours > 0 {
            return "\(hours)小时\(mins)分钟"
        }
        return "\(mins)分钟"
    }
}

struct EpisodeItem: Identifiable, Codable, Hashable {
    var id: String
    var seasonNumber: Int
    var episodeNumber: Int
    var title: String
    var overview: String?
    var stillURL: String?
    var runtimeMinutes: Int?
    var airDate: String?

    var sourceID: UUID
    var filePath: String
    var fsId: Int64?
    var fileSize: Int64?
    var qualityTags: [String]
    var directStreamURL: String?

    var shortCode: String {
        String(format: "S%02dE%02d", seasonNumber, episodeNumber)
    }
}

// MARK: - Playback Progress & Requests

struct PlaybackProgress: Codable, Hashable {
    var mediaKey: String
    var mediaItemID: String
    var episodeID: String?
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date
    var isCompleted: Bool

    var progressRatio: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    var remainingMinutes: Int {
        guard durationSeconds > positionSeconds else { return 0 }
        return max(1, Int((durationSeconds - positionSeconds) / 60))
    }
}

struct ExternalSubtitle: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let name: String
    let url: URL
    let headers: [String: String]
}

struct PlaybackRequest: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let subtitle: String?
    let url: URL
    let headers: [String: String]
    let externalSubtitles: [ExternalSubtitle]
    let startTime: Double
    let mediaKey: String
    let mediaItemID: String?
    let episodeID: String?
}

// MARK: - Config Backup Models

struct ExportedSourceCredential: Codable, Hashable {
    var source: MediaSource
    var webdavPassword: String?
    var baiduAccessToken: String?
    var baiduRefreshToken: String?
    var baiduAppSecret: String?
}

struct CineHubConfigBackup: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var settings: AppSettings
    var globalBaiduAppSecret: String?
    var sources: [ExportedSourceCredential]
}

// MARK: - Settings

struct AppSettings: Codable, Hashable {
    var tmdbAPIKey: String = ""
    var tmdbAPIBaseURL: String = "https://api.themoviedb.org/3"
    var tmdbImageBaseURL: String = "https://image.tmdb.org/t/p"
    var tmdbLanguage: String = "zh-CN"

    var defaultBaiduAppKey: String = ""

    var preferFFmpegCore: Bool = true
    var hardwareDecode: Bool = true
    var autoPlayNextEpisode: Bool = true
    var defaultPlaybackRate: Double = 1.0
    var startupBufferSeconds: Double = 2.0
    var maxBufferDuration: Double = 60.0
    var scanMaxDepth: Int = 10
    var mergeSeriesItems: Bool = true

    init(
        tmdbAPIKey: String = "",
        tmdbAPIBaseURL: String = "https://api.themoviedb.org/3",
        tmdbImageBaseURL: String = "https://image.tmdb.org/t/p",
        tmdbLanguage: String = "zh-CN",
        defaultBaiduAppKey: String = "",
        preferFFmpegCore: Bool = true,
        hardwareDecode: Bool = true,
        autoPlayNextEpisode: Bool = true,
        defaultPlaybackRate: Double = 1.0,
        startupBufferSeconds: Double = 2.0,
        maxBufferDuration: Double = 60.0,
        scanMaxDepth: Int = 10,
        mergeSeriesItems: Bool = true
    ) {
        self.tmdbAPIKey = tmdbAPIKey
        self.tmdbAPIBaseURL = tmdbAPIBaseURL
        self.tmdbImageBaseURL = tmdbImageBaseURL
        self.tmdbLanguage = tmdbLanguage
        self.defaultBaiduAppKey = defaultBaiduAppKey
        self.preferFFmpegCore = preferFFmpegCore
        self.hardwareDecode = hardwareDecode
        self.autoPlayNextEpisode = autoPlayNextEpisode
        self.defaultPlaybackRate = defaultPlaybackRate
        self.startupBufferSeconds = startupBufferSeconds
        self.maxBufferDuration = maxBufferDuration
        self.scanMaxDepth = scanMaxDepth
        self.mergeSeriesItems = mergeSeriesItems
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tmdbAPIKey = try container.decodeIfPresent(String.self, forKey: .tmdbAPIKey) ?? ""
        self.tmdbAPIBaseURL = try container.decodeIfPresent(String.self, forKey: .tmdbAPIBaseURL) ?? "https://api.themoviedb.org/3"
        self.tmdbImageBaseURL = try container.decodeIfPresent(String.self, forKey: .tmdbImageBaseURL) ?? "https://image.tmdb.org/t/p"
        self.tmdbLanguage = try container.decodeIfPresent(String.self, forKey: .tmdbLanguage) ?? "zh-CN"
        self.defaultBaiduAppKey = try container.decodeIfPresent(String.self, forKey: .defaultBaiduAppKey) ?? ""
        self.preferFFmpegCore = try container.decodeIfPresent(Bool.self, forKey: .preferFFmpegCore) ?? true
        self.hardwareDecode = try container.decodeIfPresent(Bool.self, forKey: .hardwareDecode) ?? true
        self.autoPlayNextEpisode = try container.decodeIfPresent(Bool.self, forKey: .autoPlayNextEpisode) ?? true
        self.defaultPlaybackRate = try container.decodeIfPresent(Double.self, forKey: .defaultPlaybackRate) ?? 1.0
        self.startupBufferSeconds = try container.decodeIfPresent(Double.self, forKey: .startupBufferSeconds) ?? 2.0
        self.maxBufferDuration = try container.decodeIfPresent(Double.self, forKey: .maxBufferDuration) ?? 60.0
        self.scanMaxDepth = try container.decodeIfPresent(Int.self, forKey: .scanMaxDepth) ?? 10
        self.mergeSeriesItems = try container.decodeIfPresent(Bool.self, forKey: .mergeSeriesItems) ?? true
    }

    var cleanTMDBAPIBaseURL: String {
        var value = tmdbAPIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = "https://api.themoviedb.org/3" }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    var cleanTMDBImageBaseURL: String {
        var value = tmdbImageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = "https://image.tmdb.org/t/p" }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}
