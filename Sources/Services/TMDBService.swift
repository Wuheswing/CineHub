import Foundation

struct ScrapedMetadata {
    let tmdbID: Int
    let title: String
    let originalTitle: String?
    let overview: String
    let year: Int?
    let rating: Double?
    let genres: [String]
    let runtimeMinutes: Int?
    let posterURL: String?
    let backdropURL: String?
    let tagline: String?
    let director: String?
    let cast: [String]
    let collectionID: Int?
    let collectionName: String?
    let collectionPosterURL: String?
    let collectionBackdropURL: String?
}

struct ScrapedEpisodeMetadata {
    let seasonNumber: Int
    let episodeNumber: Int
    let title: String
    let overview: String?
    let stillURL: String?
    let runtimeMinutes: Int?
    let airDate: String?
}

actor TMDBService {
    private let settings: AppSettings
    private let session: URLSession

    private var movieCache: [String: ScrapedMetadata?] = [:]
    private var tvCache: [String: ScrapedMetadata?] = [:]
    private var seasonCache: [String: [Int: ScrapedEpisodeMetadata]] = [:]
    private var consecutiveNetworkFailures: Int = 0
    private var networkCircuitOpen: Bool = false

    init(settings: AppSettings, session: URLSession = .shared) {
        self.settings = settings
        self.session = session
    }

    var isConfigured: Bool {
        !settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isCircuitBroken: Bool {
        networkCircuitOpen
    }

    // MARK: - Movie

    func scrapeMovie(title: String, year: Int?) async -> ScrapedMetadata? {
        guard isConfigured, !networkCircuitOpen else { return nil }
        let cacheKey = "\(title.lowercased())_\(year ?? 0)"
        if let cached = movieCache[cacheKey] { return cached }

        let baseQueryItems = [
            URLQueryItem(name: "query", value: title),
            URLQueryItem(name: "language", value: settings.tmdbLanguage),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        var queryItems = baseQueryItems
        if let year {
            queryItems.append(URLQueryItem(name: "year", value: "\(year)"))
        }

        var searchResp: TMDBSearchResponse<TMDBMovieSummary>? = await safeGet(
            path: "/search/movie",
            queryItems: queryItems
        )
        // Retry without year filter if year-constrained search returned no results
        if (searchResp?.results.isEmpty ?? true) && year != nil && !networkCircuitOpen {
            searchResp = await safeGet(path: "/search/movie", queryItems: baseQueryItems)
        }
        guard let results = searchResp?.results, !results.isEmpty,
              let best = results.max(by: { lhs, rhs in
                  scoreMovie(lhs, queryTitle: title, queryYear: year) < scoreMovie(rhs, queryTitle: title, queryYear: year)
              }) else {
            movieCache[cacheKey] = nil
            return nil
        }

        let result = await buildMovieMetadata(id: best.id, fallback: best, fallbackYear: year)
        movieCache[cacheKey] = result
        return result
    }

    // MARK: - TV Show

    func scrapeTVShow(title: String, year: Int?) async -> ScrapedMetadata? {
        guard isConfigured, !networkCircuitOpen else { return nil }
        let cacheKey = "\(title.lowercased())_\(year ?? 0)"
        if let cached = tvCache[cacheKey] { return cached }

        let baseQueryItems = [
            URLQueryItem(name: "query", value: title),
            URLQueryItem(name: "language", value: settings.tmdbLanguage),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        var queryItems = baseQueryItems
        if let year {
            queryItems.append(URLQueryItem(name: "first_air_date_year", value: "\(year)"))
        }

        var searchResp: TMDBSearchResponse<TMDBTVSummary>? = await safeGet(
            path: "/search/tv",
            queryItems: queryItems
        )
        // Retry without year filter so later seasons carrying a newer release year still match the master series
        if (searchResp?.results.isEmpty ?? true) && year != nil && !networkCircuitOpen {
            searchResp = await safeGet(path: "/search/tv", queryItems: baseQueryItems)
        }
        guard let results = searchResp?.results, !results.isEmpty,
              let best = results.max(by: { lhs, rhs in
                  scoreTV(lhs, queryTitle: title, queryYear: year) < scoreTV(rhs, queryTitle: title, queryYear: year)
              }) else {
            tvCache[cacheKey] = nil
            return nil
        }

        let result = await buildTVMetadata(id: best.id, fallback: best, fallbackYear: year)
        tvCache[cacheKey] = result
        return result
    }

    // MARK: - Manual Search & Direct Fetch

    func searchCandidates(query: String, year: Int? = nil, mediaType: MediaType? = nil) async -> [TMDBCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isConfigured, !networkCircuitOpen else { return [] }

        let scored: [(candidate: TMDBCandidate, score: Double)]
        switch mediaType {
        case .movie:
            scored = await searchMovieCandidates(query: trimmed, year: year)
        case .tvShow:
            scored = await searchTVCandidates(query: trimmed, year: year)
        case nil:
            async let movieTask = searchMovieCandidates(query: trimmed, year: year)
            async let tvTask = searchTVCandidates(query: trimmed, year: year)
            scored = await movieTask + tvTask
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return (lhs.candidate.rating ?? 0) > (rhs.candidate.rating ?? 0)
            }
            .prefix(20)
            .map(\.candidate)
    }

    func fetchMetadataByID(tmdbID: Int, mediaType: MediaType) async -> ScrapedMetadata? {
        guard isConfigured, !networkCircuitOpen else { return nil }
        switch mediaType {
        case .movie:
            guard let detail: TMDBMovieDetail = await safeGet(
                path: "/movie/\(tmdbID)",
                queryItems: [
                    URLQueryItem(name: "language", value: settings.tmdbLanguage),
                    URLQueryItem(name: "append_to_response", value: "credits")
                ]
            ) else { return nil }
            let collection = detail.belongsToCollection
            return ScrapedMetadata(
                tmdbID: detail.id,
                title: detail.title,
                originalTitle: detail.originalTitle,
                overview: detail.overview ?? "",
                year: parseYear(detail.releaseDate),
                rating: detail.voteAverage,
                genres: detail.genres?.map(\.name) ?? [],
                runtimeMinutes: detail.runtime,
                posterURL: imageURL(path: detail.posterPath, size: "w500"),
                backdropURL: imageURL(path: detail.backdropPath, size: "w1280"),
                tagline: detail.tagline,
                director: extractMovieDirector(from: detail.credits),
                cast: Array((detail.credits?.cast ?? []).prefix(8).map(\.name)),
                collectionID: collection?.id,
                collectionName: collection?.name,
                collectionPosterURL: imageURL(path: collection?.posterPath, size: "w500"),
                collectionBackdropURL: imageURL(path: collection?.backdropPath, size: "w1280")
            )

        case .tvShow:
            guard let detail: TMDBTVDetail = await safeGet(
                path: "/tv/\(tmdbID)",
                queryItems: [
                    URLQueryItem(name: "language", value: settings.tmdbLanguage),
                    URLQueryItem(name: "append_to_response", value: "credits")
                ]
            ) else { return nil }
            return ScrapedMetadata(
                tmdbID: detail.id,
                title: detail.name,
                originalTitle: detail.originalName,
                overview: detail.overview ?? "",
                year: parseYear(detail.firstAirDate),
                rating: detail.voteAverage,
                genres: detail.genres?.map(\.name) ?? [],
                runtimeMinutes: detail.episodeRunTime?.first,
                posterURL: imageURL(path: detail.posterPath, size: "w500"),
                backdropURL: imageURL(path: detail.backdropPath, size: "w1280"),
                tagline: detail.tagline,
                director: extractTVDirector(createdBy: detail.createdBy, credits: detail.credits),
                cast: Array((detail.credits?.cast ?? []).prefix(8).map(\.name)),
                collectionID: nil,
                collectionName: nil,
                collectionPosterURL: nil,
                collectionBackdropURL: nil
            )
        }
    }

    func fetchSeasonEpisodes(tvID: Int, seasonNumber: Int) async -> [Int: ScrapedEpisodeMetadata] {
        guard isConfigured, !networkCircuitOpen else { return [:] }
        let cacheKey = "\(tvID)_S\(seasonNumber)"
        if let cached = seasonCache[cacheKey] { return cached }

        guard let detail: TMDBSeasonDetail = await safeGet(
            path: "/tv/\(tvID)/season/\(seasonNumber)",
            queryItems: [URLQueryItem(name: "language", value: settings.tmdbLanguage)]
        ) else {
            seasonCache[cacheKey] = [:]
            return [:]
        }

        var map: [Int: ScrapedEpisodeMetadata] = [:]
        for ep in detail.episodes ?? [] {
            map[ep.episodeNumber] = ScrapedEpisodeMetadata(
                seasonNumber: seasonNumber,
                episodeNumber: ep.episodeNumber,
                title: ep.name ?? "第 \(ep.episodeNumber) 集",
                overview: ep.overview,
                stillURL: imageURL(path: ep.stillPath, size: "w500"),
                runtimeMinutes: ep.runtime,
                airDate: ep.airDate
            )
        }
        seasonCache[cacheKey] = map
        return map
    }

    // MARK: - Metadata Builders & Candidate Search Helpers

    private func buildMovieMetadata(id: Int, fallback: TMDBMovieSummary, fallbackYear: Int?) async -> ScrapedMetadata {
        let detail: TMDBMovieDetail? = await safeGet(
            path: "/movie/\(id)",
            queryItems: [
                URLQueryItem(name: "language", value: settings.tmdbLanguage),
                URLQueryItem(name: "append_to_response", value: "credits")
            ]
        )
        let collection = detail?.belongsToCollection
        return ScrapedMetadata(
            tmdbID: id,
            title: detail?.title ?? fallback.title,
            originalTitle: detail?.originalTitle ?? fallback.originalTitle,
            overview: detail?.overview ?? fallback.overview ?? "",
            year: parseYear(detail?.releaseDate ?? fallback.releaseDate) ?? fallbackYear,
            rating: detail?.voteAverage ?? fallback.voteAverage,
            genres: detail?.genres?.map(\.name) ?? [],
            runtimeMinutes: detail?.runtime,
            posterURL: imageURL(path: detail?.posterPath ?? fallback.posterPath, size: "w500"),
            backdropURL: imageURL(path: detail?.backdropPath ?? fallback.backdropPath, size: "w1280"),
            tagline: detail?.tagline,
            director: extractMovieDirector(from: detail?.credits),
            cast: Array((detail?.credits?.cast ?? []).prefix(8).map(\.name)),
            collectionID: collection?.id,
            collectionName: collection?.name,
            collectionPosterURL: imageURL(path: collection?.posterPath, size: "w500"),
            collectionBackdropURL: imageURL(path: collection?.backdropPath, size: "w1280")
        )
    }

    private func buildTVMetadata(id: Int, fallback: TMDBTVSummary, fallbackYear: Int?) async -> ScrapedMetadata {
        let detail: TMDBTVDetail? = await safeGet(
            path: "/tv/\(id)",
            queryItems: [
                URLQueryItem(name: "language", value: settings.tmdbLanguage),
                URLQueryItem(name: "append_to_response", value: "credits")
            ]
        )
        return ScrapedMetadata(
            tmdbID: id,
            title: detail?.name ?? fallback.name,
            originalTitle: detail?.originalName ?? fallback.originalName,
            overview: detail?.overview ?? fallback.overview ?? "",
            year: parseYear(detail?.firstAirDate ?? fallback.firstAirDate) ?? fallbackYear,
            rating: detail?.voteAverage ?? fallback.voteAverage,
            genres: detail?.genres?.map(\.name) ?? [],
            runtimeMinutes: detail?.episodeRunTime?.first,
            posterURL: imageURL(path: detail?.posterPath ?? fallback.posterPath, size: "w500"),
            backdropURL: imageURL(path: detail?.backdropPath ?? fallback.backdropPath, size: "w1280"),
            tagline: detail?.tagline,
            director: extractTVDirector(createdBy: detail?.createdBy, credits: detail?.credits),
            cast: Array((detail?.credits?.cast ?? []).prefix(8).map(\.name)),
            collectionID: nil,
            collectionName: nil,
            collectionPosterURL: nil,
            collectionBackdropURL: nil
        )
    }

    private func searchMovieCandidates(query: String, year: Int?) async -> [(candidate: TMDBCandidate, score: Double)] {
        let baseItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: settings.tmdbLanguage),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        var items = baseItems
        if let year {
            items.append(URLQueryItem(name: "year", value: "\(year)"))
        }
        var resp: TMDBSearchResponse<TMDBMovieSummary>? = await safeGet(path: "/search/movie", queryItems: items)
        if (resp?.results.isEmpty ?? true) && year != nil && !networkCircuitOpen {
            resp = await safeGet(path: "/search/movie", queryItems: baseItems)
        }
        return (resp?.results ?? []).map { movie in
            let cand = TMDBCandidate(
                tmdbID: movie.id,
                mediaType: .movie,
                title: movie.title,
                originalTitle: movie.originalTitle,
                overview: movie.overview ?? "",
                year: parseYear(movie.releaseDate),
                rating: movie.voteAverage,
                posterURL: imageURL(path: movie.posterPath, size: "w500"),
                backdropURL: imageURL(path: movie.backdropPath, size: "w1280")
            )
            return (cand, scoreMovie(movie, queryTitle: query, queryYear: year))
        }
    }

    private func searchTVCandidates(query: String, year: Int?) async -> [(candidate: TMDBCandidate, score: Double)] {
        let baseItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: settings.tmdbLanguage),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        var items = baseItems
        if let year {
            items.append(URLQueryItem(name: "first_air_date_year", value: "\(year)"))
        }
        var resp: TMDBSearchResponse<TMDBTVSummary>? = await safeGet(path: "/search/tv", queryItems: items)
        if (resp?.results.isEmpty ?? true) && year != nil && !networkCircuitOpen {
            resp = await safeGet(path: "/search/tv", queryItems: baseItems)
        }
        return (resp?.results ?? []).map { show in
            let cand = TMDBCandidate(
                tmdbID: show.id,
                mediaType: .tvShow,
                title: show.name,
                originalTitle: show.originalName,
                overview: show.overview ?? "",
                year: parseYear(show.firstAirDate),
                rating: show.voteAverage,
                posterURL: imageURL(path: show.posterPath, size: "w500"),
                backdropURL: imageURL(path: show.backdropPath, size: "w1280")
            )
            return (cand, scoreTV(show, queryTitle: query, queryYear: year))
        }
    }

    private func extractMovieDirector(from credits: TMDBCredits?) -> String? {
        let directors = (credits?.crew ?? [])
            .filter { $0.job?.lowercased() == "director" }
            .map(\.name)
            .filter { !$0.isEmpty }
        guard !directors.isEmpty else { return nil }
        return Array(directors.prefix(2)).joined(separator: " / ")
    }

    private func extractTVDirector(createdBy: [TMDBCreator]?, credits: TMDBCredits?) -> String? {
        let creators = (createdBy ?? [])
            .map(\.name)
            .filter { !$0.isEmpty }
        if !creators.isEmpty {
            return Array(creators.prefix(2)).joined(separator: " / ")
        }
        let directors = (credits?.crew ?? [])
            .filter {
                let job = $0.job?.lowercased() ?? ""
                return job == "director" || job == "series director"
            }
            .map(\.name)
            .filter { !$0.isEmpty }
        guard !directors.isEmpty else { return nil }
        return Array(directors.prefix(2)).joined(separator: " / ")
    }

    // MARK: - Candidate Scoring

    private func scoreMovie(_ movie: TMDBMovieSummary, queryTitle: String, queryYear: Int?) -> Double {
        scoreCandidate(
            title: movie.title,
            originalTitle: movie.originalTitle,
            year: parseYear(movie.releaseDate),
            voteCount: movie.voteCount ?? 0,
            popularity: movie.popularity ?? 0,
            queryTitle: queryTitle,
            queryYear: queryYear
        )
    }

    private func scoreTV(_ show: TMDBTVSummary, queryTitle: String, queryYear: Int?) -> Double {
        scoreCandidate(
            title: show.name,
            originalTitle: show.originalName,
            year: parseYear(show.firstAirDate),
            voteCount: show.voteCount ?? 0,
            popularity: show.popularity ?? 0,
            queryTitle: queryTitle,
            queryYear: queryYear
        )
    }

    private func scoreCandidate(
        title: String,
        originalTitle: String?,
        year: Int?,
        voteCount: Int,
        popularity: Double,
        queryTitle: String,
        queryYear: Int?
    ) -> Double {
        let normQuery = normalizeForScoring(queryTitle)
        let normTitle = normalizeForScoring(title)
        let normOriginal = normalizeForScoring(originalTitle ?? "")

        var score: Double = 0

        if !normQuery.isEmpty {
            let bestTitleScore = max(
                titleSimilarity(query: normQuery, candidate: normTitle),
                normOriginal.isEmpty ? 0 : titleSimilarity(query: normQuery, candidate: normOriginal)
            )
            score += bestTitleScore
        }

        if let queryYear, let year {
            let diff = abs(year - queryYear)
            switch diff {
            case 0: score += 40
            case 1: score += 26
            case 2: score += 12
            case 3...5: score += 0
            default: score -= 18
            }
        }

        // Tie-breakers favoring well-known canonical releases over obscure entries
        if voteCount > 0 {
            score += min(log10(Double(voteCount) + 1) * 5.0, 20.0)
        }
        if popularity > 0 {
            score += min(log10(popularity + 1) * 3.0, 12.0)
        }

        return score
    }

    private func titleSimilarity(query: String, candidate: String) -> Double {
        guard !query.isEmpty, !candidate.isEmpty else { return 0 }
        if query == candidate { return 100 }

        let minLen = Double(min(query.count, candidate.count))
        let maxLen = Double(max(query.count, candidate.count))
        let ratio = minLen / maxLen

        if candidate.hasPrefix(query) || query.hasPrefix(candidate) {
            return 58 + ratio * 24
        }
        if candidate.contains(query) || query.contains(candidate) {
            return 45 + ratio * 22
        }

        // Character bigram Dice coefficient for fuzzy similarity (works well for both CJK & Latin)
        let qBigrams = bigrams(of: query)
        let cBigrams = bigrams(of: candidate)
        if !qBigrams.isEmpty && !cBigrams.isEmpty {
            let intersection = qBigrams.intersection(cBigrams).count
            let dice = (2.0 * Double(intersection)) / Double(qBigrams.count + cBigrams.count)
            return dice * 42.0
        }

        let qChars = Set(query)
        let cChars = Set(candidate)
        let common = qChars.intersection(cChars).count
        let jaccard = Double(common) / Double(max(qChars.union(cChars).count, 1))
        return jaccard * 30.0
    }

    private func bigrams(of text: String) -> Set<String> {
        let chars = Array(text)
        guard chars.count >= 2 else { return [] }
        var result: Set<String> = []
        result.reserveCapacity(chars.count - 1)
        for idx in 0..<(chars.count - 1) {
            result.insert(String([chars[idx], chars[idx + 1]]))
        }
        return result
    }

    private func normalizeForScoring(_ text: String) -> String {
        let lower = text.lowercased()
        let filtered = lower.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || (0x4E00...0x9FFF).contains(scalar.value)
        }
        return String(String.UnicodeScalarView(filtered))
    }

    // MARK: - Networking

    private func safeGet<T: Decodable>(path: String, queryItems: [URLQueryItem]) async -> T? {
        guard !networkCircuitOpen else { return nil }
        do {
            let value: T = try await get(path: path, queryItems: queryItems)
            consecutiveNetworkFailures = 0
            return value
        } catch let urlError as URLError {
            // Network unreachable / timeout / TLS blocked
            if urlError.code != .cancelled {
                consecutiveNetworkFailures += 1
                if consecutiveNetworkFailures >= 3 {
                    networkCircuitOpen = true
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    private func get<T: Decodable>(path: String, queryItems: [URLQueryItem]) async throws -> T {
        let rawKey = settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBearerToken = rawKey.count > 60 || rawKey.hasPrefix("eyJ")

        guard var comps = URLComponents(string: settings.cleanTMDBAPIBaseURL + path) else {
            throw ProviderError.invalidURL(path)
        }

        var items = queryItems
        if !isBearerToken {
            items.append(URLQueryItem(name: "api_key", value: rawKey))
        }
        comps.queryItems = items

        guard let url = comps.url else {
            throw ProviderError.invalidURL(path)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if isBearerToken {
            request.setValue("Bearer \(rawKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ProviderError.httpError((response as? HTTPURLResponse)?.statusCode ?? -1, "TMDB 请求失败")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func imageURL(path: String?, size: String) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return "\(settings.cleanTMDBImageBaseURL)/\(size)\(path)"
    }

    private func parseYear(_ dateString: String?) -> Int? {
        guard let dateString, dateString.count >= 4 else { return nil }
        return Int(dateString.prefix(4))
    }
}

// MARK: - TMDB DTOs

private struct TMDBSearchResponse<Item: Decodable>: Decodable {
    let results: [Item]
}

private struct TMDBGenre: Decodable {
    let id: Int
    let name: String
}

private struct TMDBCredits: Decodable {
    let cast: [TMDBCastMember]?
    let crew: [TMDBCrewMember]?
}

private struct TMDBCastMember: Decodable {
    let name: String
}

private struct TMDBCrewMember: Decodable {
    let name: String
    let job: String?
}

private struct TMDBCreator: Decodable {
    let name: String
}

private struct TMDBMovieSummary: Decodable {
    let id: Int
    let title: String
    let originalTitle: String?
    let overview: String?
    let releaseDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let popularity: Double?
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, title, overview, popularity
        case originalTitle = "original_title"
        case releaseDate = "release_date"
        case voteAverage = "vote_average"
        case voteCount = "vote_count"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
    }
}

private struct TMDBBelongsToCollection: Decodable {
    let id: Int
    let name: String?
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
    }
}

private struct TMDBMovieDetail: Decodable {
    let id: Int
    let title: String
    let originalTitle: String?
    let overview: String?
    let releaseDate: String?
    let voteAverage: Double?
    let posterPath: String?
    let backdropPath: String?
    let runtime: Int?
    let tagline: String?
    let genres: [TMDBGenre]?
    let credits: TMDBCredits?
    let belongsToCollection: TMDBBelongsToCollection?

    enum CodingKeys: String, CodingKey {
        case id, title, overview, runtime, tagline, genres, credits
        case originalTitle = "original_title"
        case releaseDate = "release_date"
        case voteAverage = "vote_average"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case belongsToCollection = "belongs_to_collection"
    }
}

private struct TMDBTVSummary: Decodable {
    let id: Int
    let name: String
    let originalName: String?
    let overview: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let popularity: Double?
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name, overview, popularity
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case voteCount = "vote_count"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
    }
}

private struct TMDBTVDetail: Decodable {
    let id: Int
    let name: String
    let originalName: String?
    let overview: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let posterPath: String?
    let backdropPath: String?
    let episodeRunTime: [Int]?
    let tagline: String?
    let genres: [TMDBGenre]?
    let credits: TMDBCredits?
    let createdBy: [TMDBCreator]?

    enum CodingKeys: String, CodingKey {
        case id, name, overview, tagline, genres, credits
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case episodeRunTime = "episode_run_time"
        case createdBy = "created_by"
    }
}

private struct TMDBSeasonDetail: Decodable {
    let episodes: [TMDBEpisodeDetail]?
}

private struct TMDBEpisodeDetail: Decodable {
    let episodeNumber: Int
    let name: String?
    let overview: String?
    let stillPath: String?
    let runtime: Int?
    let airDate: String?

    enum CodingKeys: String, CodingKey {
        case name, overview, runtime
        case episodeNumber = "episode_number"
        case stillPath = "still_path"
        case airDate = "air_date"
    }
}
