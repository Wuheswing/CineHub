import Foundation
import SwiftUI
import UIKit

@MainActor
final class LibraryStore: ObservableObject {
    @Published var sources: [MediaSource] = []
    @Published var items: [MediaItem] = [] {
        didSet {
            rebuildDisplayItems()
        }
    }
    @Published private(set) var displayItems: [MediaItem] = []
    @Published var progressMap: [String: PlaybackProgress] = [:]
    @Published var settings: AppSettings = AppSettings()

    @Published var isScanning: Bool = false
    @Published var scanStatusMessage: String = ""
    @Published var scanProgress: Double = 0.0

    @Published var activePlayback: PlaybackRequest?
    @Published var alertMessage: String?

    private var activeScanTask: Task<Void, Never>?
    private let storageDirectory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.storageDirectory = appSupport.appendingPathComponent("CineHub", isDirectory: true)
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        loadAll()
        restoreFromKeychainVaultIfNeeded()
        applyBundledDefaultsIfNeeded()
        consolidateTVSeriesIfNeeded()

        if sources.isEmpty && items.isEmpty {
            loadDemoCatalog()
        }
        rebuildDisplayItems()
    }

    // MARK: - Derived Collections

    var movies: [MediaItem] {
        displayItems.filter { $0.type == .movie }
            .sorted { $0.addedAt > $1.addedAt }
    }

    var tvShows: [MediaItem] {
        displayItems.filter { $0.type == .tvShow }
            .sorted { $0.addedAt > $1.addedAt }
    }

    var favorites: [MediaItem] {
        displayItems.filter(\.isFavorite)
            .sorted { $0.addedAt > $1.addedAt }
    }

    var recentlyAdded: [MediaItem] {
        displayItems.sorted { $0.addedAt > $1.addedAt }
    }

    func rebuildDisplayItems() {
        displayItems = MediaSeriesGrouping.buildDisplayItems(
            from: items,
            mergeEnabled: settings.mergeSeriesItems
        )
    }

    func resolvedItem(for item: MediaItem) -> MediaItem {
        if let displayed = displayItems.first(where: { $0.id == item.id }) {
            return displayed
        }
        if let raw = items.first(where: { $0.id == item.id }) {
            return raw
        }
        return item
    }

    func displayProgress(for item: MediaItem) -> PlaybackProgress? {
        if item.isMovieSeries, let installments = item.seriesInstallments {
            return installments
                .compactMap { progressMap[$0.id] }
                .filter { !$0.isCompleted && $0.positionSeconds >= 5 }
                .max(by: { $0.updatedAt < $1.updatedAt })
        }
        if item.type == .tvShow {
            return nextEpisodeToPlay(for: item).flatMap { progressMap[$0.id] }
        }
        return progressMap[item.id]
    }

    func nextInstallmentToPlay(for seriesItem: MediaItem) -> MediaItem? {
        guard let installments = seriesItem.seriesInstallments, !installments.isEmpty else {
            return seriesItem
        }
        if let latestInProgress = installments
            .compactMap({ movie -> (MediaItem, Date)? in
                guard let prog = progressMap[movie.id], !prog.isCompleted, prog.positionSeconds >= 5 else {
                    return nil
                }
                return (movie, prog.updatedAt)
            })
            .max(by: { $0.1 < $1.1 })?.0 {
            return latestInProgress
        }
        if let firstUnfinished = installments.first(where: { progressMap[$0.id]?.isCompleted != true }) {
            return firstUnfinished
        }
        return installments.first
    }

    // MARK: - Playlist & Sibling Helpers

    func allEpisodes(for itemID: String) -> [EpisodeItem] {
        if let displayed = displayItems.first(where: { $0.id == itemID }), !displayed.episodes.isEmpty {
            return displayed.sortedEpisodes
        }
        if let raw = items.first(where: { $0.id == itemID }) {
            return raw.sortedEpisodes
        }
        return []
    }

    func seriesSiblings(for itemID: String) -> [MediaItem] {
        for entry in displayItems where entry.isMovieSeries {
            guard let installments = entry.seriesInstallments else { continue }
            if entry.id == itemID || installments.contains(where: { $0.id == itemID }) {
                return installments
            }
        }
        return []
    }

    func nextMovieInstallment(after movieID: String) -> MediaItem? {
        let siblings = seriesSiblings(for: movieID)
        guard let idx = siblings.firstIndex(where: { $0.id == movieID }),
              idx + 1 < siblings.count else {
            return nil
        }
        return siblings[idx + 1]
    }

    private func consolidateTVSeriesIfNeeded() {
        let result = MediaSeriesGrouping.consolidateTVShows(in: items)
        guard result.didChange else { return }

        items = result.items

        var remappedProgress = false
        var updatedProgress = progressMap
        for (key, var prog) in updatedProgress {
            if let newItemID = result.idRemap[prog.mediaItemID] {
                prog.mediaItemID = newItemID
                updatedProgress[key] = prog
                remappedProgress = true
            }
        }
        if remappedProgress {
            progressMap = updatedProgress
            persistProgress()
        }
        persistItems()
    }

    var continueWatching: [(item: MediaItem, episode: EpisodeItem?, progress: PlaybackProgress)] {
        let sortedProgress = progressMap.values
            .filter { !$0.isCompleted && $0.positionSeconds >= 5 }
            .sorted { $0.updatedAt > $1.updatedAt }

        var seenItems: Set<String> = []
        var result: [(MediaItem, EpisodeItem?, PlaybackProgress)] = []
        for prog in sortedProgress {
            guard !seenItems.contains(prog.mediaItemID),
                  let item = items.first(where: { $0.id == prog.mediaItemID }) else { continue }
            seenItems.insert(item.id)
            let ep = prog.episodeID.flatMap { epID in item.episodes.first(where: { $0.id == epID }) }
            result.append((item, ep, prog))
        }
        return result
    }

    var watchHistory: [(item: MediaItem, episode: EpisodeItem?, progress: PlaybackProgress)] {
        progressMap.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { prog in
                guard let item = items.first(where: { $0.id == prog.mediaItemID }) else { return nil }
                let ep = prog.episodeID.flatMap { epID in item.episodes.first(where: { $0.id == epID }) }
                return (item, ep, prog)
            }
    }

    // MARK: - Watched Status & History Management

    func isItemWatched(_ item: MediaItem) -> Bool {
        let resolved = resolvedItem(for: item)
        if resolved.isMovieSeries, let installments = resolved.seriesInstallments {
            guard !installments.isEmpty else { return false }
            return installments.allSatisfy { progressMap[$0.id]?.isCompleted == true }
        }
        if resolved.type == .tvShow {
            guard !resolved.episodes.isEmpty else { return false }
            return resolved.episodes.allSatisfy { progressMap[$0.id]?.isCompleted == true }
        }
        return progressMap[resolved.id]?.isCompleted == true
    }

    func markItemWatched(_ item: MediaItem, watched: Bool) {
        let resolved = resolvedItem(for: item)
        let now = Date()

        if resolved.isMovieSeries, let installments = resolved.seriesInstallments {
            for movie in installments {
                if watched {
                    let dur = max(Double((movie.runtimeMinutes ?? 90) * 60), progressMap[movie.id]?.durationSeconds ?? 5400)
                    progressMap[movie.id] = PlaybackProgress(
                        mediaKey: movie.id,
                        mediaItemID: movie.id,
                        episodeID: nil,
                        positionSeconds: dur,
                        durationSeconds: dur,
                        updatedAt: now,
                        isCompleted: true
                    )
                } else {
                    progressMap.removeValue(forKey: movie.id)
                }
            }
            persistProgress()
            return
        }

        if resolved.type == .tvShow {
            let show = items.first(where: { $0.id == resolved.id }) ?? resolved
            for ep in show.episodes {
                if watched {
                    let dur = max(
                        Double((ep.runtimeMinutes ?? show.runtimeMinutes ?? 45) * 60),
                        progressMap[ep.id]?.durationSeconds ?? 2700
                    )
                    progressMap[ep.id] = PlaybackProgress(
                        mediaKey: ep.id,
                        mediaItemID: show.id,
                        episodeID: ep.id,
                        positionSeconds: dur,
                        durationSeconds: dur,
                        updatedAt: now,
                        isCompleted: true
                    )
                } else {
                    progressMap.removeValue(forKey: ep.id)
                }
            }
            if !watched {
                progressMap.removeValue(forKey: show.id)
            }
            persistProgress()
            return
        }

        if watched {
            let dur = max(Double((resolved.runtimeMinutes ?? 90) * 60), progressMap[resolved.id]?.durationSeconds ?? 5400)
            progressMap[resolved.id] = PlaybackProgress(
                mediaKey: resolved.id,
                mediaItemID: resolved.id,
                episodeID: nil,
                positionSeconds: dur,
                durationSeconds: dur,
                updatedAt: now,
                isCompleted: true
            )
        } else {
            progressMap.removeValue(forKey: resolved.id)
        }
        persistProgress()
    }

    func markSeasonWatched(season: Int, in item: MediaItem, watched: Bool) {
        let show = items.first(where: { $0.id == item.id }) ?? resolvedItem(for: item)
        let seasonEps = show.episodes.filter { $0.seasonNumber == season }
        guard !seasonEps.isEmpty else { return }

        let now = Date()
        for ep in seasonEps {
            if watched {
                let dur = max(
                    Double((ep.runtimeMinutes ?? show.runtimeMinutes ?? 45) * 60),
                    progressMap[ep.id]?.durationSeconds ?? 2700
                )
                progressMap[ep.id] = PlaybackProgress(
                    mediaKey: ep.id,
                    mediaItemID: show.id,
                    episodeID: ep.id,
                    positionSeconds: dur,
                    durationSeconds: dur,
                    updatedAt: now,
                    isCompleted: true
                )
            } else {
                progressMap.removeValue(forKey: ep.id)
            }
        }
        persistProgress()
    }

    func markEpisodeWatched(_ episode: EpisodeItem, in item: MediaItem, watched: Bool) {
        let ownerID = items.first(where: { $0.id == item.id })?.id ?? item.id
        if watched {
            let dur = max(
                Double((episode.runtimeMinutes ?? item.runtimeMinutes ?? 45) * 60),
                progressMap[episode.id]?.durationSeconds ?? 2700
            )
            progressMap[episode.id] = PlaybackProgress(
                mediaKey: episode.id,
                mediaItemID: ownerID,
                episodeID: episode.id,
                positionSeconds: dur,
                durationSeconds: dur,
                updatedAt: Date(),
                isCompleted: true
            )
        } else {
            progressMap.removeValue(forKey: episode.id)
        }
        persistProgress()
    }

    func removeProgress(forMediaKey key: String) {
        guard progressMap.removeValue(forKey: key) != nil else { return }
        persistProgress()
    }

    func clearWatchHistory() {
        guard !progressMap.isEmpty else { return }
        progressMap.removeAll()
        persistProgress()
    }

    // MARK: - Source Management

    func addSource(_ source: MediaSource, webdavPassword: String? = nil, baiduAccessToken: String? = nil, baiduRefreshToken: String? = nil, baiduAppSecret: String? = nil) {
        var resolvedSource = source
        if resolvedSource.type == .baiduNetdisk {
            let trimmedKey = resolvedSource.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                settings.defaultBaiduAppKey = trimmedKey
                persistSettings()
            } else if !settings.defaultBaiduAppKey.isEmpty {
                resolvedSource.baiduAppKey = settings.defaultBaiduAppKey
            }
            if let baiduAppSecret, !baiduAppSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KeychainHelper.saveGlobalBaiduAppSecret(baiduAppSecret)
            }
        }
        if let webdavPassword {
            KeychainHelper.saveWebDAVPassword(webdavPassword, sourceID: resolvedSource.id)
        }
        if resolvedSource.type == .baiduNetdisk {
            saveBaiduCredentialsIfProvided(
                accessToken: baiduAccessToken,
                refreshToken: baiduRefreshToken,
                appSecret: baiduAppSecret,
                sourceID: resolvedSource.id
            )
        }
        sources.append(resolvedSource)
        persistSources()
        syncKeychainVault()
    }

    func updateSourceCredentials(
        _ source: MediaSource,
        webdavPassword: String? = nil,
        baiduAccessToken: String? = nil,
        baiduRefreshToken: String? = nil,
        baiduAppSecret: String? = nil
    ) {
        var resolvedSource = source
        if resolvedSource.type == .baiduNetdisk {
            let trimmedKey = resolvedSource.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                settings.defaultBaiduAppKey = trimmedKey
                persistSettings()
            } else if !settings.defaultBaiduAppKey.isEmpty {
                resolvedSource.baiduAppKey = settings.defaultBaiduAppKey
            }
            if let baiduAppSecret, !baiduAppSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KeychainHelper.saveGlobalBaiduAppSecret(baiduAppSecret)
            }
        }

        if let webdavPassword {
            KeychainHelper.saveWebDAVPassword(webdavPassword, sourceID: resolvedSource.id)
        }
        if resolvedSource.type == .baiduNetdisk {
            saveBaiduCredentialsIfProvided(
                accessToken: baiduAccessToken,
                refreshToken: baiduRefreshToken,
                appSecret: baiduAppSecret,
                sourceID: resolvedSource.id
            )
        }

        if let idx = sources.firstIndex(where: { $0.id == resolvedSource.id }) {
            sources[idx] = resolvedSource
        } else {
            sources.append(resolvedSource)
        }
        persistSources()
        syncKeychainVault()
    }

    private func saveBaiduCredentialsIfProvided(
        accessToken: String?,
        refreshToken: String?,
        appSecret: String?,
        sourceID: UUID
    ) {
        let trimmedAccess = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedRefresh = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedSecret = appSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !trimmedAccess.isEmpty {
            KeychainHelper.saveBaiduCredentials(
                accessToken: trimmedAccess,
                refreshToken: trimmedRefresh.isEmpty ? nil : trimmedRefresh,
                appSecret: trimmedSecret.isEmpty ? nil : trimmedSecret,
                sourceID: sourceID
            )
        } else {
            if !trimmedRefresh.isEmpty {
                KeychainHelper.save(trimmedRefresh, forKey: "baidu_refresh_\(sourceID.uuidString)")
            }
            if !trimmedSecret.isEmpty {
                KeychainHelper.save(trimmedSecret, forKey: "baidu_secret_\(sourceID.uuidString)")
            }
        }
    }

    func updateSource(_ source: MediaSource) {
        if let idx = sources.firstIndex(where: { $0.id == source.id }) {
            sources[idx] = source
            persistSources()
            syncKeychainVault()
        }
    }

    func deleteSource(_ source: MediaSource) {
        sources.removeAll { $0.id == source.id }
        items.removeAll { $0.sourceID == source.id }
        KeychainHelper.deleteCredentials(for: source.id)
        persistSources()
        persistItems()
        syncKeychainVault()
    }

    func toggleLibraryFolder(_ folderPath: String, in source: MediaSource) {
        guard var updated = sources.first(where: { $0.id == source.id }) else { return }
        if let idx = updated.libraryFolders.firstIndex(of: folderPath) {
            updated.libraryFolders.remove(at: idx)
        } else {
            updated.libraryFolders.append(folderPath)
        }
        updateSource(updated)
    }

    func removeLibraryFolder(_ folderPath: String, from source: MediaSource) {
        guard var updated = sources.first(where: { $0.id == source.id }) else { return }
        updated.libraryFolders.removeAll { $0 == folderPath }
        updateSource(updated)
    }

    // MARK: - Manual TMDB Match & Metadata Refresh

    func searchTMDBCandidates(
        query: String,
        year: Int? = nil,
        mediaType: MediaType? = nil
    ) async -> [TMDBCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tmdb = TMDBService(settings: settings)
        return await tmdb.searchCandidates(query: trimmed, year: year, mediaType: mediaType)
    }

    func applyManualTMDBMatch(for item: MediaItem, candidate: TMDBCandidate) async throws {
        let tmdb = TMDBService(settings: settings)
        guard await tmdb.isConfigured else {
            throw ProviderError.unauthorized("尚未配置 TMDB API Key，请先在「设置」中填入 TMDB API Key 或 Read Access Token。")
        }

        guard let meta = await tmdb.fetchMetadataByID(tmdbID: candidate.tmdbID, mediaType: candidate.mediaType) else {
            throw ProviderError.parsingFailed("无法从 TMDB 获取条目详情 (ID: \(candidate.tmdbID))，请检查网络连接或反代域名。")
        }

        let targetID: String
        if item.isMovieSeries, let firstInstallment = item.seriesInstallments?.first {
            targetID = firstInstallment.id
        } else {
            targetID = item.id
        }

        guard let idx = items.firstIndex(where: { $0.id == targetID }) else {
            throw ProviderError.fileNotFound("未能在本地媒体库中找到该条目。")
        }

        var updated = items[idx]

        // Handle cross-type correction cleanly when matching single-file items
        if updated.type == .movie && candidate.mediaType == .tvShow {
            if updated.episodes.isEmpty, let fp = updated.filePath {
                let parsed = MediaFilenameParser.parse(filePath: fp)
                let seasonNum = parsed.seasonNumber ?? 1
                let epNum = parsed.episodeNumber ?? 1
                let epID = "\(updated.id)_S\(seasonNum)E\(epNum)_\(fp.hashValue)"
                updated.episodes = [
                    EpisodeItem(
                        id: epID,
                        seasonNumber: seasonNum,
                        episodeNumber: epNum,
                        title: "第 \(epNum) 集",
                        overview: nil,
                        stillURL: nil,
                        runtimeMinutes: meta.runtimeMinutes,
                        airDate: nil,
                        sourceID: updated.sourceID,
                        filePath: fp,
                        fsId: updated.fsId,
                        fileSize: updated.fileSize,
                        qualityTags: updated.qualityTags,
                        directStreamURL: updated.directStreamURL
                    )
                ]
                updated.type = .tvShow
            }
        } else if updated.type == .tvShow && candidate.mediaType == .movie && updated.episodes.count == 1 {
            let ep = updated.episodes[0]
            updated.type = .movie
            updated.filePath = ep.filePath
            updated.fsId = ep.fsId
            updated.fileSize = ep.fileSize
            if updated.directStreamURL == nil {
                updated.directStreamURL = ep.directStreamURL
            }
            updated.episodes = []
        }

        applyScrapedMetadata(meta, fallbackPoster: candidate.posterURL, fallbackBackdrop: candidate.backdropURL, fallbackYear: candidate.year, fallbackRating: candidate.rating, to: &updated, markManual: true)

        if updated.type == .tvShow {
            await refreshEpisodeMetadata(for: &updated, tvID: meta.tmdbID, using: tmdb)
        }

        items[idx] = updated
        consolidateTVSeriesIfNeeded()
        rebuildDisplayItems()
        persistItems()
    }

    func refreshMetadata(for item: MediaItem) async {
        let tmdb = TMDBService(settings: settings)
        guard await tmdb.isConfigured else {
            alertMessage = "请先在「设置 → TMDB 海报墙刮削设置」中填入 TMDB API Key。"
            return
        }

        if item.isMovieSeries, let installments = item.seriesInstallments, !installments.isEmpty {
            var refreshedCount = 0
            for installment in installments {
                guard let idx = items.firstIndex(where: { $0.id == installment.id }) else { continue }
                var current = items[idx]
                let meta: ScrapedMetadata?
                if let tmdbID = current.tmdbID {
                    meta = await tmdb.fetchMetadataByID(tmdbID: tmdbID, mediaType: .movie)
                } else {
                    meta = await tmdb.scrapeMovie(title: current.title, year: current.year)
                }
                if let meta {
                    applyScrapedMetadata(meta, to: &current, markManual: current.isManualMatch)
                    items[idx] = current
                    refreshedCount += 1
                }
            }
            rebuildDisplayItems()
            persistItems()
            alertMessage = refreshedCount > 0
                ? "已刷新「\(item.title)」系列中 \(refreshedCount)/\(installments.count) 部影片的 TMDB 元数据。"
                : "未能刷新「\(item.title)」系列元数据，请检查网络连接或手动匹配 TMDB。"
            return
        }

        guard let idx = items.firstIndex(where: { $0.id == item.id }) else {
            alertMessage = "未找到该影片记录。"
            return
        }

        var current = items[idx]
        let meta: ScrapedMetadata?
        if let tmdbID = current.tmdbID {
            meta = await tmdb.fetchMetadataByID(tmdbID: tmdbID, mediaType: current.type)
        } else if current.type == .tvShow {
            let sig = MediaSeriesGrouping.extractTVSeriesSignature(title: current.title, originalTitle: current.originalTitle)
            meta = await tmdb.scrapeTVShow(title: sig.cleanTitle, year: current.year)
        } else {
            meta = await tmdb.scrapeMovie(title: current.title, year: current.year)
        }

        guard let meta else {
            alertMessage = "未能在 TMDB 找到「\(current.title)」的匹配元数据，建议使用「手动匹配 TMDB」。"
            return
        }

        applyScrapedMetadata(meta, to: &current, markManual: current.isManualMatch)
        if current.type == .tvShow {
            await refreshEpisodeMetadata(for: &current, tvID: meta.tmdbID, using: tmdb)
        }

        items[idx] = current
        consolidateTVSeriesIfNeeded()
        rebuildDisplayItems()
        persistItems()
        alertMessage = "已成功刷新「\(current.title)」的 TMDB 元数据。"
    }

    private func applyScrapedMetadata(
        _ meta: ScrapedMetadata,
        fallbackPoster: String? = nil,
        fallbackBackdrop: String? = nil,
        fallbackYear: Int? = nil,
        fallbackRating: Double? = nil,
        to item: inout MediaItem,
        markManual: Bool
    ) {
        if item.type == .tvShow && !markManual {
            item.title = MediaSeriesGrouping.extractTVSeriesSignature(title: meta.title).cleanTitle
        } else {
            item.title = meta.title
        }
        item.originalTitle = meta.originalTitle
        if !meta.overview.isEmpty {
            item.overview = meta.overview
        }
        item.year = meta.year ?? fallbackYear ?? item.year
        item.rating = meta.rating ?? fallbackRating ?? item.rating
        item.genres = meta.genres
        item.runtimeMinutes = meta.runtimeMinutes ?? item.runtimeMinutes
        item.director = meta.director
        item.cast = meta.cast
        item.tagline = meta.tagline
        item.posterURL = meta.posterURL ?? fallbackPoster ?? item.posterURL
        item.backdropURL = meta.backdropURL ?? fallbackBackdrop ?? item.backdropURL
        item.collectionID = meta.collectionID
        item.collectionName = meta.collectionName
        item.collectionPosterURL = meta.collectionPosterURL
        item.collectionBackdropURL = meta.collectionBackdropURL
        item.tmdbID = meta.tmdbID
        if markManual {
            item.isManualMatch = true
        }
    }

    private func refreshEpisodeMetadata(
        for show: inout MediaItem,
        tvID: Int,
        using tmdb: TMDBService
    ) async {
        let uniqueSeasons = Array(Set(show.episodes.map(\.seasonNumber))).sorted()
        guard !uniqueSeasons.isEmpty else { return }

        var seasonMap: [Int: [Int: ScrapedEpisodeMetadata]] = [:]
        for season in uniqueSeasons {
            seasonMap[season] = await tmdb.fetchSeasonEpisodes(tvID: tvID, seasonNumber: season)
        }

        for idx in show.episodes.indices {
            let s = show.episodes[idx].seasonNumber
            let e = show.episodes[idx].episodeNumber
            if let epMeta = seasonMap[s]?[e] {
                show.episodes[idx].title = epMeta.title
                show.episodes[idx].overview = epMeta.overview
                show.episodes[idx].stillURL = epMeta.stillURL
                show.episodes[idx].runtimeMinutes = epMeta.runtimeMinutes
                show.episodes[idx].airDate = epMeta.airDate
            }
        }
    }

    // MARK: - Scanning & Bounded 4-Way Concurrent TMDB Scraping

    func cancelScan() {
        activeScanTask?.cancel()
        activeScanTask = nil
        isScanning = false
        scanStatusMessage = "已停止扫描（已入库的影片已自动保存）"
    }

    func scanAllSources() async {
        for source in sources where source.type != .demo {
            let folders = source.libraryFolders.isEmpty ? [source.rootPath.isEmpty ? "/" : source.rootPath] : source.libraryFolders
            for folder in folders {
                await scanFolder(path: folder, in: source)
            }
        }
    }

    func scanFolder(path: String, in source: MediaSource) async {
        guard !isScanning else {
            alertMessage = "当前正在扫描中，请等待完成或先点击「停止」。"
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performScanFolder(path: path, in: source)
        }
        activeScanTask = task
        await task.value
        activeScanTask = nil
    }

    private struct TVScrapeQueryKey: Hashable, Sendable {
        let cleanTitle: String
        let canonicalKey: String
        let year: Int?

        func hash(into hasher: inout Hasher) {
            hasher.combine(canonicalKey)
            hasher.combine(year)
        }

        static func == (lhs: TVScrapeQueryKey, rhs: TVScrapeQueryKey) -> Bool {
            lhs.canonicalKey == rhs.canonicalKey && lhs.year == rhs.year
        }
    }

    private struct SeasonScrapeQueryKey: Hashable, Sendable {
        let tvID: Int
        let seasonNumber: Int
    }

    private struct IndexedScanEntry {
        let index: Int
        let file: RemoteFileItem
        let parsed: ParsedMediaInfo
        let tvSignature: MediaSeriesGrouping.TVSeriesSignature?
        let tvQueryKey: TVScrapeQueryKey?
    }

    private func performScanFolder(path: String, in source: MediaSource) async {
        isScanning = true
        scanProgress = 0.05
        scanStatusMessage = "正在连接「\(source.name)」..."

        defer {
            isScanning = false
            scanProgress = 1.0
        }

        do {
            let provider = MediaProviderFactory.makeProvider(for: source)
            let scanResult = try await provider.collectVideoFiles(
                in: path,
                maxDepth: settings.scanMaxDepth
            ) { [weak self] message, count in
                await MainActor.run {
                    self?.scanStatusMessage = "\(message)（已发现 \(count) 个视频）"
                }
            }

            let videoFiles = scanResult.videoFiles
            if videoFiles.isEmpty {
                scanStatusMessage = "未在 \(path) 中找到支持的视频文件"
                alertMessage = "目录 \(path) 下未发现支持的视频文件（已跳过异常子目录：\(scanResult.skippedFolderCount) 个）。"
                return
            }

            let maxConcurrency = 4
            let tmdb = TMDBService(settings: settings)
            let totalFiles = videoFiles.count
            var mergedItems = items
            var tvShowsByKey: [String: MediaItem] = [:]

            // Remove demo items once real media is found
            if source.type != .demo {
                mergedItems.removeAll { item in
                    sources.first(where: { $0.id == item.sourceID })?.type == .demo
                }
            }

            // Pre-index existing TV shows so incremental scans merge episodes cleanly
            for existing in mergedItems where existing.type == .tvShow {
                tvShowsByKey[existing.id] = existing
            }

            func flushIncremental() {
                var snapshot = mergedItems
                for (_, show) in tvShowsByKey {
                    if let idx = snapshot.firstIndex(where: { $0.id == show.id }) {
                        snapshot[idx] = show
                    } else {
                        snapshot.append(show)
                    }
                }
                items = snapshot
                persistItems()
            }

            // Step 1: Parse filenames & separate TV episodes vs Movies
            var tvEntries: [IndexedScanEntry] = []
            var movieEntries: [IndexedScanEntry] = []
            var uniqueTVQueries: [TVScrapeQueryKey] = []
            var seenTVQuerySet: Set<TVScrapeQueryKey> = []

            for (idx, file) in videoFiles.enumerated() {
                let parsed = MediaFilenameParser.parse(filePath: file.path)
                if parsed.mediaType == .tvShow {
                    let sig = MediaSeriesGrouping.extractTVSeriesSignature(
                        title: parsed.cleanTitle,
                        samplePath: file.path
                    )
                    let keyNorm = sig.canonicalKey.isEmpty ? sig.cleanTitle.lowercased() : sig.canonicalKey
                    let qKey = TVScrapeQueryKey(cleanTitle: sig.cleanTitle, canonicalKey: keyNorm, year: parsed.year)
                    if seenTVQuerySet.insert(qKey).inserted {
                        uniqueTVQueries.append(qKey)
                    }
                    tvEntries.append(IndexedScanEntry(
                        index: idx,
                        file: file,
                        parsed: parsed,
                        tvSignature: sig,
                        tvQueryKey: qKey
                    ))
                } else {
                    movieEntries.append(IndexedScanEntry(
                        index: idx,
                        file: file,
                        parsed: parsed,
                        tvSignature: nil,
                        tvQueryKey: nil
                    ))
                }
            }

            var processedCount = 0

            // Step 2: Bounded 4-way concurrent pre-deduplicated TV Show metadata scraping
            var scrapedTVByQuery: [TVScrapeQueryKey: ScrapedMetadata] = [:]
            if !uniqueTVQueries.isEmpty && !Task.isCancelled {
                var nextIdx = 0
                var completedQueries = 0
                await withTaskGroup(of: (TVScrapeQueryKey, ScrapedMetadata?).self) { group in
                    while nextIdx < min(maxConcurrency, uniqueTVQueries.count) {
                        let query = uniqueTVQueries[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            if Task.isCancelled { return (query, nil) }
                            let meta = await tmdb.scrapeTVShow(title: query.cleanTitle, year: query.year)
                            return (query, meta)
                        }
                    }

                    while let (query, meta) = await group.next() {
                        completedQueries += 1
                        if let meta {
                            scrapedTVByQuery[query] = meta
                        }
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        scanStatusMessage = "正在匹配剧集信息 (\(completedQueries)/\(uniqueTVQueries.count))：\(query.cleanTitle)"
                        scanProgress = 0.10 + 0.18 * (Double(completedQueries) / Double(max(uniqueTVQueries.count, 1)))

                        if nextIdx < uniqueTVQueries.count {
                            let nextQuery = uniqueTVQueries[nextIdx]
                            nextIdx += 1
                            group.addTask {
                                if Task.isCancelled { return (nextQuery, nil) }
                                let meta = await tmdb.scrapeTVShow(title: nextQuery.cleanTitle, year: nextQuery.year)
                                return (nextQuery, meta)
                            }
                        }
                    }
                }
            }

            // Step 3: Bounded 4-way concurrent pre-deduplicated (tvID, seasonNumber) episode metadata fetch
            var uniqueSeasonQueries: [SeasonScrapeQueryKey] = []
            var seenSeasonSet: Set<SeasonScrapeQueryKey> = []
            for entry in tvEntries {
                if let qKey = entry.tvQueryKey,
                   let tvID = scrapedTVByQuery[qKey]?.tmdbID {
                    let seasonNum = entry.parsed.seasonNumber ?? 1
                    let sKey = SeasonScrapeQueryKey(tvID: tvID, seasonNumber: seasonNum)
                    if seenSeasonSet.insert(sKey).inserted {
                        uniqueSeasonQueries.append(sKey)
                    }
                }
            }

            var seasonMetaByKey: [SeasonScrapeQueryKey: [Int: ScrapedEpisodeMetadata]] = [:]
            if !uniqueSeasonQueries.isEmpty && !Task.isCancelled {
                var nextIdx = 0
                var completedSeasons = 0
                await withTaskGroup(of: (SeasonScrapeQueryKey, [Int: ScrapedEpisodeMetadata]).self) { group in
                    while nextIdx < min(maxConcurrency, uniqueSeasonQueries.count) {
                        let sq = uniqueSeasonQueries[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            if Task.isCancelled { return (sq, [:]) }
                            let map = await tmdb.fetchSeasonEpisodes(tvID: sq.tvID, seasonNumber: sq.seasonNumber)
                            return (sq, map)
                        }
                    }

                    while let (sq, map) = await group.next() {
                        completedSeasons += 1
                        seasonMetaByKey[sq] = map
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        scanStatusMessage = "正在同步剧集分集元数据 (\(completedSeasons)/\(uniqueSeasonQueries.count))..."
                        scanProgress = 0.28 + 0.14 * (Double(completedSeasons) / Double(max(uniqueSeasonQueries.count, 1)))

                        if nextIdx < uniqueSeasonQueries.count {
                            let nextSQ = uniqueSeasonQueries[nextIdx]
                            nextIdx += 1
                            group.addTask {
                                if Task.isCancelled { return (nextSQ, [:]) }
                                let map = await tmdb.fetchSeasonEpisodes(tvID: nextSQ.tvID, seasonNumber: nextSQ.seasonNumber)
                                return (nextSQ, map)
                            }
                        }
                    }
                }
            }

            // Assemble pre-scraped TV episodes without serial network waits
            for entry in tvEntries {
                if Task.isCancelled { break }
                processedCount += 1
                let file = entry.file
                let parsed = entry.parsed
                let tvSig = entry.tvSignature ?? MediaSeriesGrouping.extractTVSeriesSignature(title: parsed.cleanTitle)
                let scraped = entry.tvQueryKey.flatMap { scrapedTVByQuery[$0] }

                let showKey: String
                if let tmdbID = scraped?.tmdbID {
                    showKey = "tv_tmdb_\(tmdbID)"
                } else {
                    showKey = "tv_\(source.id.uuidString)_\(tvSig.canonicalKey.isEmpty ? tvSig.cleanTitle.lowercased() : tvSig.canonicalKey)"
                }

                let seasonNum = parsed.seasonNumber ?? 1
                let epNum = parsed.episodeNumber ?? 1

                var epTitle = seasonNum == 0 ? "特别篇 \(epNum)" : "第 \(epNum) 集"
                var epOverview: String?
                var epStill: String?
                var epRuntime: Int?
                var epAirDate: String?

                if let tmdbID = scraped?.tmdbID,
                   let meta = seasonMetaByKey[SeasonScrapeQueryKey(tvID: tmdbID, seasonNumber: seasonNum)]?[epNum] {
                    epTitle = meta.title
                    epOverview = meta.overview
                    epStill = meta.stillURL
                    epRuntime = meta.runtimeMinutes
                    epAirDate = meta.airDate
                }

                let episodeID = "\(showKey)_S\(seasonNum)E\(epNum)_\(file.path.hashValue)"
                let episode = EpisodeItem(
                    id: episodeID,
                    seasonNumber: seasonNum,
                    episodeNumber: epNum,
                    title: epTitle,
                    overview: epOverview,
                    stillURL: epStill,
                    runtimeMinutes: epRuntime,
                    airDate: epAirDate,
                    sourceID: source.id,
                    filePath: file.path,
                    fsId: file.fsId,
                    fileSize: file.size,
                    qualityTags: parsed.qualityTags,
                    directStreamURL: nil
                )

                if var existingShow = tvShowsByKey[showKey] {
                    if let existingEpIdx = existingShow.episodes.firstIndex(where: { $0.filePath == file.path }) {
                        existingShow.episodes[existingEpIdx] = episode
                    } else {
                        existingShow.episodes.append(episode)
                    }
                    if !existingShow.isManualMatch {
                        if existingShow.posterURL == nil { existingShow.posterURL = scraped?.posterURL }
                        if existingShow.backdropURL == nil { existingShow.backdropURL = scraped?.backdropURL }
                        if existingShow.director == nil { existingShow.director = scraped?.director }
                    }
                    tvShowsByKey[showKey] = existingShow
                } else {
                    var newShow = MediaItem(
                        id: showKey,
                        type: .tvShow,
                        title: MediaSeriesGrouping.extractTVSeriesSignature(title: scraped?.title ?? tvSig.cleanTitle).cleanTitle,
                        originalTitle: scraped?.originalTitle,
                        overview: scraped?.overview.isEmpty == false ? scraped!.overview : "暂无简介，可在设置中检查 TMDB API Key 或网络代理后重新刮削。",
                        year: scraped?.year ?? parsed.year,
                        rating: scraped?.rating,
                        genres: scraped?.genres ?? [],
                        runtimeMinutes: scraped?.runtimeMinutes,
                        tmdbID: scraped?.tmdbID,
                        posterURL: scraped?.posterURL,
                        backdropURL: scraped?.backdropURL,
                        tagline: scraped?.tagline,
                        cast: scraped?.cast ?? [],
                        sourceID: source.id,
                        filePath: nil,
                        fsId: nil,
                        fileSize: nil,
                        qualityTags: parsed.qualityTags,
                        episodes: [episode],
                        addedAt: Date()
                    )
                    newShow.director = scraped?.director
                    tvShowsByKey[showKey] = newShow
                }

                if processedCount % 20 == 0 {
                    scanStatusMessage = "正在入库剧集 (\(processedCount)/\(totalFiles))：\(file.name)"
                    flushIncremental()
                }
            }

            if !tvEntries.isEmpty && !Task.isCancelled {
                flushIncremental()
            }

            // Step 4: Bounded 4-way concurrent Movie scraping
            if !movieEntries.isEmpty && !Task.isCancelled {
                let movieStartBase = tvEntries.isEmpty ? 0.14 : 0.44
                let movieSpan = 0.98 - movieStartBase
                var nextMovieIdx = 0
                var completedMovies = 0

                await withTaskGroup(of: (Int, ScrapedMetadata?).self) { group in
                    while nextMovieIdx < min(maxConcurrency, movieEntries.count) {
                        let entry = movieEntries[nextMovieIdx]
                        let entryOffset = nextMovieIdx
                        let queryTitle = entry.parsed.cleanTitle
                        let queryYear = entry.parsed.year
                        nextMovieIdx += 1

                        group.addTask {
                            if Task.isCancelled { return (entryOffset, nil) }
                            let scraped = await tmdb.scrapeMovie(title: queryTitle, year: queryYear)
                            return (entryOffset, scraped)
                        }
                    }

                    while let (entryOffset, scraped) = await group.next() {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }

                        completedMovies += 1
                        processedCount += 1
                        let entry = movieEntries[entryOffset]
                        let file = entry.file
                        let parsed = entry.parsed
                        let movieID = "movie_\(source.id.uuidString)_\(file.path)"

                        if let existingIdx = mergedItems.firstIndex(where: { $0.id == movieID }),
                           mergedItems[existingIdx].isManualMatch {
                            var preserved = mergedItems[existingIdx]
                            preserved.fsId = file.fsId
                            preserved.fileSize = file.size
                            if !parsed.qualityTags.isEmpty {
                                preserved.qualityTags = parsed.qualityTags
                            }
                            mergedItems[existingIdx] = preserved
                        } else {
                            let wasFavorite = mergedItems.first(where: { $0.id == movieID })?.isFavorite ?? false
                            var movie = MediaItem(
                                id: movieID,
                                type: .movie,
                                title: scraped?.title ?? parsed.cleanTitle,
                                originalTitle: scraped?.originalTitle,
                                overview: scraped?.overview.isEmpty == false ? scraped!.overview : "暂无简介，可在设置中检查 TMDB API Key 或网络代理后重新刮削。",
                                year: scraped?.year ?? parsed.year,
                                rating: scraped?.rating,
                                genres: scraped?.genres ?? [],
                                runtimeMinutes: scraped?.runtimeMinutes,
                                tmdbID: scraped?.tmdbID,
                                posterURL: scraped?.posterURL,
                                backdropURL: scraped?.backdropURL,
                                tagline: scraped?.tagline,
                                cast: scraped?.cast ?? [],
                                sourceID: source.id,
                                filePath: file.path,
                                fsId: file.fsId,
                                fileSize: file.size,
                                qualityTags: parsed.qualityTags,
                                episodes: [],
                                addedAt: Date(),
                                isFavorite: wasFavorite,
                                collectionID: scraped?.collectionID,
                                collectionName: scraped?.collectionName,
                                collectionPosterURL: scraped?.collectionPosterURL,
                                collectionBackdropURL: scraped?.collectionBackdropURL
                            )
                            movie.director = scraped?.director

                            if let existingIdx = mergedItems.firstIndex(where: { $0.id == movieID }) {
                                mergedItems[existingIdx] = movie
                            } else {
                                mergedItems.append(movie)
                            }
                        }

                        scanProgress = movieStartBase + movieSpan * (Double(completedMovies) / Double(max(movieEntries.count, 1)))
                        scanStatusMessage = "正在入库刮削 (\(processedCount)/\(totalFiles))：\(file.name)"

                        if completedMovies % 10 == 0 {
                            flushIncremental()
                        }

                        if nextMovieIdx < movieEntries.count {
                            let nextEntry = movieEntries[nextMovieIdx]
                            let nextOffset = nextMovieIdx
                            let queryTitle = nextEntry.parsed.cleanTitle
                            let queryYear = nextEntry.parsed.year
                            nextMovieIdx += 1

                            group.addTask {
                                if Task.isCancelled { return (nextOffset, nil) }
                                let scraped = await tmdb.scrapeMovie(title: queryTitle, year: queryYear)
                                return (nextOffset, scraped)
                            }
                        }
                    }
                }
            }

            // Final flush & consolidate multi-season/multi-part TV shows
            flushIncremental()
            consolidateTVSeriesIfNeeded()

            // Record scanned folder on the source
            var updatedSource = sources.first(where: { $0.id == source.id }) ?? source
            if !updatedSource.libraryFolders.contains(path) {
                updatedSource.libraryFolders.append(path)
            }
            updatedSource.lastSyncedAt = Date()
            updateSource(updatedSource)

            let tmdbCircuitBroken = await tmdb.isCircuitBroken
            var summary = "已入库 \(processedCount) 个视频文件"
            if scanResult.skippedFolderCount > 0 {
                summary += "（跳过 \(scanResult.skippedFolderCount) 个异常子目录）"
            }
            if tmdbCircuitBroken {
                summary += "。注意：TMDB 连接连续超时，已自动快速按文件名入库；请检查网络或配置 TMDB 反代后再点「刮削」。"
            }
            scanStatusMessage = summary
            alertMessage = summary
        } catch is CancellationError {
            scanStatusMessage = "扫描已取消"
        } catch {
            alertMessage = "扫描失败：\(error.localizedDescription)"
            scanStatusMessage = "扫描失败"
        }
    }

    // MARK: - Playback Preparation

    func resolvePlaybackRequest(for item: MediaItem, episode: EpisodeItem? = nil) async -> PlaybackRequest? {
        if item.isMovieSeries {
            guard let targetMovie = nextInstallmentToPlay(for: item) else { return nil }
            return await resolvePlaybackRequest(for: targetMovie, episode: nil)
        }

        let targetEpisode = episode ?? (item.type == .tvShow ? nextEpisodeToPlay(for: item) : nil)
        let mediaKey = targetEpisode?.id ?? item.id
        let savedPos = progressMap[mediaKey]?.isCompleted == true ? 0 : (progressMap[mediaKey]?.positionSeconds ?? 0)

        // Direct stream URL shortcut (for demo items)
        if let direct = targetEpisode?.directStreamURL ?? item.directStreamURL,
           let url = URL(string: direct) {
            let sub = targetEpisode.map { "\($0.shortCode) · \($0.title)" }
            return PlaybackRequest(
                title: item.title,
                subtitle: sub,
                url: url,
                headers: [:],
                externalSubtitles: [],
                startTime: savedPos,
                mediaKey: mediaKey,
                mediaItemID: item.id,
                episodeID: targetEpisode?.id
            )
        }

        let sourceID = targetEpisode?.sourceID ?? item.sourceID
        guard let source = sources.first(where: { $0.id == sourceID }) else {
            alertMessage = "找不到该影片对应的媒体源，请检查数据源设置。"
            return nil
        }

        guard let filePath = targetEpisode?.filePath ?? item.filePath else {
            alertMessage = "该条目缺少可播放文件路径。"
            return nil
        }

        let fsId = targetEpisode?.fsId ?? item.fsId
        let sub = targetEpisode.map { "\($0.shortCode) · \($0.title)" }

        do {
            let provider = MediaProviderFactory.makeProvider(for: source)
            return try await provider.resolvePlayback(
                path: filePath,
                fsId: fsId,
                title: item.title,
                subtitle: sub,
                mediaKey: mediaKey,
                mediaItemID: item.id,
                episodeID: targetEpisode?.id,
                startTime: savedPos
            )
        } catch {
            alertMessage = "解析播放地址失败：\(error.localizedDescription)"
            return nil
        }
    }

    func play(item: MediaItem, episode: EpisodeItem? = nil) async {
        if let req = await resolvePlaybackRequest(for: item, episode: episode) {
            activePlayback = req
        }
    }

    func playRemoteFile(
        _ file: RemoteFileItem,
        inFolderFiles folderFiles: [RemoteFileItem] = [],
        from source: MediaSource
    ) async {
        do {
            let provider = MediaProviderFactory.makeProvider(for: source)
            let mediaKey = "raw_\(file.id)"
            let existingProg = progressMap[mediaKey]
            let savedPos = (existingProg?.isCompleted == true) ? 0 : (existingProg?.positionSeconds ?? 0)
            let req = try await provider.resolvePlayback(
                path: file.path,
                fsId: file.fsId,
                title: file.baseNameWithoutExtension,
                subtitle: source.name,
                mediaKey: mediaKey,
                mediaItemID: nil,
                episodeID: nil,
                startTime: savedPos
            )
            let videoSiblings = folderFiles.filter(\.isVideoFile)
            activePlayback = PlaybackRequest(
                title: req.title,
                subtitle: req.subtitle,
                url: req.url,
                headers: req.headers,
                externalSubtitles: req.externalSubtitles,
                startTime: req.startTime,
                mediaKey: req.mediaKey,
                mediaItemID: req.mediaItemID,
                episodeID: req.episodeID,
                rawSourceID: source.id,
                rawSiblingFiles: videoSiblings.isEmpty ? (file.isVideoFile ? [file] : []) : videoSiblings,
                currentRawFilePath: file.path
            )
        } catch {
            alertMessage = "无法播放该文件：\(error.localizedDescription)"
        }
    }

    func nextEpisodeToPlay(for item: MediaItem) -> EpisodeItem? {
        let sorted = item.sortedEpisodes
        guard !sorted.isEmpty else { return nil }
        for ep in sorted {
            if let prog = progressMap[ep.id], !prog.isCompleted {
                return ep
            }
            if progressMap[ep.id] == nil {
                return ep
            }
        }
        return sorted.first
    }

    func nextEpisode(after episodeID: String, in itemID: String) -> EpisodeItem? {
        guard let item = items.first(where: { $0.id == itemID }) else { return nil }
        let sorted = item.sortedEpisodes
        guard let idx = sorted.firstIndex(where: { $0.id == episodeID }),
              idx + 1 < sorted.count else { return nil }
        return sorted[idx + 1]
    }

    // MARK: - Progress & Favorites

    func saveProgress(
        mediaKey: String,
        mediaItemID: String?,
        episodeID: String?,
        position: Double,
        duration: Double
    ) {
        guard duration > 10 else { return }
        let resolvedItemID = mediaItemID ?? mediaKey
        let completed = (position / duration) >= 0.92
        let prog = PlaybackProgress(
            mediaKey: mediaKey,
            mediaItemID: resolvedItemID,
            episodeID: episodeID,
            positionSeconds: completed ? duration : position,
            durationSeconds: duration,
            updatedAt: Date(),
            isCompleted: completed
        )
        progressMap[mediaKey] = prog
        persistProgress()
    }

    func toggleFavorite(for itemID: String) {
        if let series = displayItems.first(where: { $0.id == itemID }),
           series.isMovieSeries,
           let installments = series.seriesInstallments {
            let targetIDs = Set(installments.map(\.id))
            let newState = !installments.contains(where: \.isFavorite)
            var changed = false
            for idx in items.indices where targetIDs.contains(items[idx].id) {
                items[idx].isFavorite = newState
                changed = true
            }
            if changed { persistItems() }
            return
        }
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].isFavorite.toggle()
        persistItems()
    }

    func removeItem(_ item: MediaItem) {
        if item.isMovieSeries, let installments = item.seriesInstallments {
            let targetIDs = Set(installments.map(\.id))
            items.removeAll { targetIDs.contains($0.id) }
            persistItems()
            return
        }
        items.removeAll { $0.id == item.id }
        persistItems()
    }

    func saveSettings() {
        rebuildDisplayItems()
        persistSettings()
        syncKeychainVault()
    }

    // MARK: - Keychain Vault, Bundled Defaults & Backup Migration

    private static let backupCodePrefix = "cinehub-backup://"

    func buildConfigBackup() -> CineHubConfigBackup {
        let exportedSources: [ExportedSourceCredential] = sources
            .filter { $0.type != .demo }
            .map { source in
                switch source.type {
                case .webdav:
                    let pwd = KeychainHelper.webDAVPassword(for: source.id)
                    return ExportedSourceCredential(
                        source: source,
                        webdavPassword: pwd.isEmpty ? nil : pwd,
                        baiduAccessToken: nil,
                        baiduRefreshToken: nil,
                        baiduAppSecret: nil
                    )
                case .baiduNetdisk:
                    let access = KeychainHelper.baiduAccessToken(for: source.id)
                    let refresh = KeychainHelper.baiduRefreshToken(for: source.id)
                    let secret = KeychainHelper.baiduAppSecret(for: source.id)
                    return ExportedSourceCredential(
                        source: source,
                        webdavPassword: nil,
                        baiduAccessToken: access.isEmpty ? nil : access,
                        baiduRefreshToken: refresh.isEmpty ? nil : refresh,
                        baiduAppSecret: secret.isEmpty ? nil : secret
                    )
                case .demo:
                    return ExportedSourceCredential(source: source)
                }
            }

        let globalSecret = KeychainHelper.globalBaiduAppSecret()
        return CineHubConfigBackup(
            version: 1,
            exportedAt: Date(),
            settings: settings,
            globalBaiduAppSecret: globalSecret.isEmpty ? nil : globalSecret,
            sources: exportedSources
        )
    }

    func syncKeychainVault() {
        let backup = buildConfigBackup()
        guard let data = try? encoder.encode(backup),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        KeychainHelper.saveConfigVault(json)
    }

    private func restoreFromKeychainVaultIfNeeded() {
        let hasRealSources = sources.contains { $0.type != .demo }
        let needsSettingsRestore = settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || settings.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !hasRealSources || needsSettingsRestore else { return }

        guard let vaultJSON = KeychainHelper.readConfigVault(),
              let vaultData = vaultJSON.data(using: .utf8),
              let backup = try? decoder.decode(CineHubConfigBackup.self, from: vaultData) else {
            return
        }

        var restoredAny = false

        if settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !backup.settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.tmdbAPIKey = backup.settings.tmdbAPIKey
            settings.tmdbAPIBaseURL = backup.settings.tmdbAPIBaseURL
            settings.tmdbImageBaseURL = backup.settings.tmdbImageBaseURL
            settings.tmdbLanguage = backup.settings.tmdbLanguage
            restoredAny = true
        }

        if settings.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !backup.settings.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.defaultBaiduAppKey = backup.settings.defaultBaiduAppKey
            restoredAny = true
        }

        if KeychainHelper.globalBaiduAppSecret().isEmpty,
           let secret = backup.globalBaiduAppSecret, !secret.isEmpty {
            KeychainHelper.saveGlobalBaiduAppSecret(secret)
            restoredAny = true
        }

        if !hasRealSources && !backup.sources.isEmpty {
            settings.hardwareDecode = backup.settings.hardwareDecode
            settings.autoPlayNextEpisode = backup.settings.autoPlayNextEpisode
            settings.defaultPlaybackRate = backup.settings.defaultPlaybackRate
            settings.startupBufferSeconds = backup.settings.startupBufferSeconds
            settings.scanMaxDepth = backup.settings.scanMaxDepth
            settings.mergeSeriesItems = backup.settings.mergeSeriesItems
            settings.posterDensity = backup.settings.posterDensity
            settings.doubleTapSeekSeconds = backup.settings.doubleTapSeekSeconds
            settings.longPressPlaybackRate = backup.settings.longPressPlaybackRate
            settings.skipIntroSeconds = backup.settings.skipIntroSeconds

            for entry in backup.sources where entry.source.type != .demo {
                if !sources.contains(where: { $0.id == entry.source.id }) {
                    sources.append(entry.source)
                }
                restoreSourceCredentials(entry)
                restoredAny = true
            }
        }

        if restoredAny {
            persistSettings()
            persistSources()
        }
    }

    private func applyBundledDefaultsIfNeeded() {
        var didChangeSettings = false
        var didChangeSources = false

        let bundledTMDBKey = BundledDefaults.tmdbAPIKey
        if settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !bundledTMDBKey.isEmpty {
            settings.tmdbAPIKey = bundledTMDBKey
            didChangeSettings = true
        }

        let bundledTMDBAPI = BundledDefaults.tmdbAPIBaseURL
        if !bundledTMDBAPI.isEmpty && settings.cleanTMDBAPIBaseURL == "https://api.themoviedb.org/3" {
            settings.tmdbAPIBaseURL = bundledTMDBAPI
            didChangeSettings = true
        }

        let bundledTMDBImg = BundledDefaults.tmdbImageBaseURL
        if !bundledTMDBImg.isEmpty && settings.cleanTMDBImageBaseURL == "https://image.tmdb.org/t/p" {
            settings.tmdbImageBaseURL = bundledTMDBImg
            didChangeSettings = true
        }

        let bundledBaiduKey = BundledDefaults.baiduAppKey
        if settings.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !bundledBaiduKey.isEmpty {
            settings.defaultBaiduAppKey = bundledBaiduKey
            didChangeSettings = true
        }

        let bundledBaiduSecret = BundledDefaults.baiduAppSecret
        if KeychainHelper.globalBaiduAppSecret().isEmpty, !bundledBaiduSecret.isEmpty {
            KeychainHelper.saveGlobalBaiduAppSecret(bundledBaiduSecret)
        }

        let hasBaiduSource = sources.contains { $0.type == .baiduNetdisk }
        let bundledAccess = BundledDefaults.baiduAccessToken
        let bundledRefresh = BundledDefaults.baiduRefreshToken
        let canSeedBaiduSource = !bundledAccess.isEmpty
            || (!bundledRefresh.isEmpty && !bundledBaiduKey.isEmpty && !bundledBaiduSecret.isEmpty)

        if !hasBaiduSource && canSeedBaiduSource {
            let root = BundledDefaults.baiduRootPath.isEmpty ? "/" : BundledDefaults.baiduRootPath
            let source = MediaSource(
                name: "我的百度网盘",
                type: .baiduNetdisk,
                baseURL: "https://pan.baidu.com",
                rootPath: root,
                baiduAppKey: bundledBaiduKey.isEmpty ? settings.defaultBaiduAppKey : bundledBaiduKey,
                baiduRedirectURI: "cinehub://baidu-oauth"
            )
            saveBaiduCredentialsIfProvided(
                accessToken: bundledAccess,
                refreshToken: bundledRefresh,
                appSecret: bundledBaiduSecret,
                sourceID: source.id
            )
            sources.append(source)
            didChangeSources = true
        }

        if didChangeSettings { persistSettings() }
        if didChangeSources { persistSources() }
        if didChangeSettings || didChangeSources { syncKeychainVault() }
    }

    private func restoreSourceCredentials(_ entry: ExportedSourceCredential) {
        switch entry.source.type {
        case .webdav:
            if let pwd = entry.webdavPassword {
                KeychainHelper.saveWebDAVPassword(pwd, sourceID: entry.source.id)
            }
        case .baiduNetdisk:
            saveBaiduCredentialsIfProvided(
                accessToken: entry.baiduAccessToken,
                refreshToken: entry.baiduRefreshToken,
                appSecret: entry.baiduAppSecret,
                sourceID: entry.source.id
            )
        case .demo:
            break
        }
    }

    func exportConfigBackupData() throws -> Data {
        try encoder.encode(buildConfigBackup())
    }

    func exportConfigBackupCode() throws -> String {
        let data = try exportConfigBackupData()
        return Self.backupCodePrefix + data.base64EncodedString()
    }

    @discardableResult
    func importConfigBackup(fromText rawText: String) throws -> String {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ProviderError.parsingFailed("备份内容为空")
        }

        let payloadData: Data
        if trimmed.hasPrefix(Self.backupCodePrefix) {
            let base64 = String(trimmed.dropFirst(Self.backupCodePrefix.count))
                .components(separatedBy: .whitespacesAndNewlines)
                .joined()
            guard let decoded = Data(base64Encoded: base64) else {
                throw ProviderError.parsingFailed("备份码格式无效，请确认完整复制")
            }
            payloadData = decoded
        } else if let directData = trimmed.data(using: .utf8) {
            payloadData = directData
        } else {
            throw ProviderError.parsingFailed("无法识别的备份文本")
        }

        return try importConfigBackup(from: payloadData)
    }

    @discardableResult
    func importConfigBackup(from data: Data) throws -> String {
        let backup: CineHubConfigBackup
        do {
            backup = try decoder.decode(CineHubConfigBackup.self, from: data)
        } catch {
            throw ProviderError.parsingFailed("无法解析备份文件（请确认是 CineHub 导出的 JSON 或备份码）")
        }

        guard backup.version >= 1 else {
            throw ProviderError.parsingFailed("不支持的备份版本：\(backup.version)")
        }

        let incoming = backup.settings
        if !incoming.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.tmdbAPIKey = incoming.tmdbAPIKey
        }
        if !incoming.tmdbAPIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.tmdbAPIBaseURL = incoming.tmdbAPIBaseURL
        }
        if !incoming.tmdbImageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.tmdbImageBaseURL = incoming.tmdbImageBaseURL
        }
        if !incoming.tmdbLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.tmdbLanguage = incoming.tmdbLanguage
        }
        if !incoming.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.defaultBaiduAppKey = incoming.defaultBaiduAppKey
        }
        settings.hardwareDecode = incoming.hardwareDecode
        settings.autoPlayNextEpisode = incoming.autoPlayNextEpisode
        settings.defaultPlaybackRate = incoming.defaultPlaybackRate
        settings.startupBufferSeconds = incoming.startupBufferSeconds
        settings.scanMaxDepth = incoming.scanMaxDepth
        settings.mergeSeriesItems = incoming.mergeSeriesItems
        settings.posterDensity = incoming.posterDensity
        settings.doubleTapSeekSeconds = incoming.doubleTapSeekSeconds
        settings.longPressPlaybackRate = incoming.longPressPlaybackRate
        settings.skipIntroSeconds = incoming.skipIntroSeconds

        if let secret = backup.globalBaiduAppSecret,
           !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            KeychainHelper.saveGlobalBaiduAppSecret(secret)
        }

        var restoredSourceCount = 0
        for entry in backup.sources where entry.source.type != .demo {
            if let existingIdx = sources.firstIndex(where: { $0.id == entry.source.id }) {
                sources[existingIdx] = entry.source
            } else {
                sources.append(entry.source)
            }
            restoreSourceCredentials(entry)
            restoredSourceCount += 1
        }

        persistSettings()
        persistSources()
        rebuildDisplayItems()
        syncKeychainVault()

        let tmdbStatus = settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未包含" : "已恢复"
        let baiduStatus = settings.defaultBaiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未包含" : "已恢复"
        return "配置恢复成功：TMDB API \(tmdbStatus)，百度默认 AppKey \(baiduStatus)，媒体源 \(restoredSourceCount) 个。"
    }

    func clearPosterLibrary() {
        items.removeAll()
        progressMap.removeAll()
        persistItems()
        persistProgress()
    }

    // MARK: - External iPad Player Deep Link

    func openInExternalPlayer(scheme: String, request: PlaybackRequest) {
        let rawURLString = request.url.absoluteString
        let encoded = rawURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let targetString: String
        switch scheme.lowercased() {
        case "infuse":
            targetString = "infuse://x-callback-url/play?url=\(encoded)"
        case "vlc":
            targetString = "vlc-x-callback://x-callback-url/stream?url=\(encoded)"
        case "senplayer":
            targetString = "senplayer://x-callback-url/play?url=\(encoded)"
        case "fileball":
            targetString = "fileball://play?url=\(encoded)"
        case "nplayer":
            let lower = rawURLString.lowercased()
            if lower.hasPrefix("https://") {
                targetString = "nplayer-https://" + String(rawURLString.dropFirst("https://".count))
            } else if lower.hasPrefix("http://") {
                targetString = "nplayer-http://" + String(rawURLString.dropFirst("http://".count))
            } else {
                targetString = "nplayer-\(rawURLString)"
            }
        default:
            targetString = rawURLString
        }
        if let url = URL(string: targetString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Demo Catalog

    func loadDemoCatalog() {
        let demoSource: MediaSource
        if let existing = sources.first(where: { $0.type == .demo }) {
            demoSource = existing
        } else {
            demoSource = MediaSource(name: "演示媒体库", type: .demo, baseURL: "", rootPath: "/")
            sources.append(demoSource)
            persistSources()
        }

        var bunny = MediaItem(
            id: "demo_big_buck_bunny",
            type: .movie,
            title: "大雄兔 (演示片源)",
            originalTitle: "Big Buck Bunny",
            overview: "Blender 基金会经典开源 3D 动画短片。你可以直接点击播放体验 CineHub 的 iPad 播放器与断点续播功能，随后在「文件源」中挂载你的 WebDAV 或百度网盘。",
            year: 2008,
            rating: 8.4,
            genres: ["动画", "喜剧", "短片"],
            runtimeMinutes: 10,
            tmdbID: nil,
            posterURL: "https://peach.blender.org/wp-content/uploads/title_anouncement.jpg",
            backdropURL: "https://peach.blender.org/wp-content/uploads/bbb-splash.png",
            tagline: "开源高清测试流 · 支持直接播放",
            cast: ["Blender Institute"],
            sourceID: demoSource.id,
            filePath: nil,
            fsId: nil,
            fileSize: 158_008_374,
            qualityTags: ["1080P", "H.264", "演示"],
            episodes: [],
            addedAt: Date(),
            isFavorite: true,
            directStreamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"
        )
        bunny.director = "Sacha Goedegebure"

        var tears = MediaItem(
            id: "demo_tears_of_steel",
            type: .movie,
            title: "钢铁之泪 (科幻演示)",
            originalTitle: "Tears of Steel",
            overview: "在未来阿姆斯特丹，一群科学家与战士重聚于旧桥之上，试图用记忆重塑过去以阻止毁灭性的机械危机。",
            year: 2012,
            rating: 7.9,
            genres: ["科幻", "动作"],
            runtimeMinutes: 12,
            tmdbID: nil,
            posterURL: "https://mango.blender.org/wp-content/uploads/2012/09/tears_of_steel_poster.jpg",
            backdropURL: "https://mango.blender.org/wp-content/uploads/2013/05/01_thom_celia_bridge.jpg",
            tagline: "高清科幻测试片 · 可测试字幕与倍速",
            cast: ["Derek de Lint", "Sergio Hasselbaink"],
            sourceID: demoSource.id,
            filePath: nil,
            fsId: nil,
            fileSize: 185_000_000,
            qualityTags: ["1080P", "演示"],
            episodes: [],
            addedAt: Date().addingTimeInterval(-3600),
            isFavorite: false,
            directStreamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4"
        )
        tears.director = "Ian Hubert"

        var sintel = MediaItem(
            id: "demo_sintel_series",
            type: .tvShow,
            title: "辛特尔历险记 (剧集演示)",
            originalTitle: "Sintel Anthology",
            overview: "演示多季多集剧集详情页、选集切换、观看进度条以及自动连播下一集体验。",
            year: 2010,
            rating: 8.7,
            genres: ["奇幻", "冒险", "动画"],
            runtimeMinutes: 15,
            tmdbID: nil,
            posterURL: "https://durian.blender.org/wp-content/uploads/2010/06/05.4b_comp_000272.jpg",
            backdropURL: "https://durian.blender.org/wp-content/uploads/2010/06/05.4b_comp_000272.jpg",
            tagline: "多集剧集排版演示",
            cast: ["Halina Reijn", "Thom Hoffman"],
            sourceID: demoSource.id,
            filePath: nil,
            fsId: nil,
            fileSize: nil,
            qualityTags: ["1080P", "剧集演示"],
            episodes: [
                EpisodeItem(
                    id: "demo_sintel_s1e1",
                    seasonNumber: 1,
                    episodeNumber: 1,
                    title: "启程：寻找鳞片龙",
                    overview: "孤独的旅人辛特尔踏上穿越雪山与沙漠的旅途，寻找失散的小龙。",
                    stillURL: "https://durian.blender.org/wp-content/uploads/2010/06/05.4b_comp_000272.jpg",
                    runtimeMinutes: 15,
                    airDate: "2010-09-27",
                    sourceID: demoSource.id,
                    filePath: "/demo/Sintel.S01E01.mp4",
                    fsId: nil,
                    fileSize: 129_000_000,
                    qualityTags: ["1080P"],
                    directStreamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4"
                ),
                EpisodeItem(
                    id: "demo_sintel_s1e2",
                    seasonNumber: 1,
                    episodeNumber: 2,
                    title: "迷途：大象之梦",
                    overview: "第二集演示流，可用于测试分集切换与进度独立记忆。",
                    stillURL: "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg",
                    runtimeMinutes: 11,
                    airDate: "2010-10-04",
                    sourceID: demoSource.id,
                    filePath: "/demo/Sintel.S01E02.mp4",
                    fsId: nil,
                    fileSize: 112_000_000,
                    qualityTags: ["1080P"],
                    directStreamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4"
                ),
                EpisodeItem(
                    id: "demo_sintel_s2e1",
                    seasonNumber: 2,
                    episodeNumber: 1,
                    title: "重逢：炽焰新章",
                    overview: "第二季演示分集，展示多季剧集自动归入同一主目录并支持液态玻璃季切换栏。",
                    stillURL: "https://peach.blender.org/wp-content/uploads/bbb-splash.png",
                    runtimeMinutes: 10,
                    airDate: "2012-06-15",
                    sourceID: demoSource.id,
                    filePath: "/demo/Sintel.S02E01.mp4",
                    fsId: nil,
                    fileSize: 148_000_000,
                    qualityTags: ["1080P"],
                    directStreamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4"
                )
            ],
            addedAt: Date().addingTimeInterval(-7200),
            isFavorite: false,
            directStreamURL: nil
        )
        sintel.director = "Colin Levy"

        let demoItems: [MediaItem] = [bunny, tears, sintel]
        for demo in demoItems where !items.contains(where: { $0.id == demo.id }) {
            items.append(demo)
        }
        persistItems()
    }

    // MARK: - Persistence

    private func fileURL(_ name: String) -> URL {
        storageDirectory.appendingPathComponent(name)
    }

    private func loadAll() {
        sources = load([MediaSource].self, from: "sources.json") ?? []
        items = load([MediaItem].self, from: "library.json") ?? []
        progressMap = load([String: PlaybackProgress].self, from: "progress.json") ?? [:]
        settings = load(AppSettings.self, from: "settings.json") ?? AppSettings()
    }

    private func load<T: Decodable>(_ type: T.Type, from filename: String) -> T? {
        guard let data = try? Data(contentsOf: fileURL(filename)) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func persist<T: Encodable>(_ value: T, to filename: String) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL(filename), options: [.atomic])
    }

    private func persistSources() { persist(sources, to: "sources.json") }
    private func persistItems() { persist(items, to: "library.json") }
    private func persistProgress() { persist(progressMap, to: "progress.json") }
    private func persistSettings() { persist(settings, to: "settings.json") }
}
