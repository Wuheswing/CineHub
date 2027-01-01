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
        guard let first = searchResp?.results.first else {
            movieCache[cacheKey] = nil
            return nil
        }

        let detail: TMDBMovieDetail? = await safeGet(
            path: "/movie/\(first.id)",
            queryItems: [
                URLQueryItem(name: "language", value: settings.tmdbLanguage),
                URLQueryItem(name: "append_to_response", value: "credits")
            ]
        )

        let collection = detail?.belongsToCollection
        let result = ScrapedMetadata(
            tmdbID: first.id,
            title: detail?.title ?? first.title,
            originalTitle: detail?.originalTitle ?? first.originalTitle,
            overview: detail?.overview ?? first.overview ?? "",
            year: parseYear(detail?.releaseDate ?? first.releaseDate) ?? year,
            rating: detail?.voteAverage ?? first.voteAverage,
            genres: detail?.genres?.map(\.name) ?? [],
            runtimeMinutes: detail?.runtime,
            posterURL: imageURL(path: detail?.posterPath ?? first.posterPath, size: "w500"),
            backdropURL: imageURL(path: detail?.backdropPath ?? first.backdropPath, size: "w1280"),
            tagline: detail?.tagline,
            cast: Array((detail?.credits?.cast ?? []).prefix(8).map(\.name)),
            collectionID: collection?.id,
            collectionName: collection?.name,
            collectionPosterURL: imageURL(path: collection?.posterPath, size: "w500"),
            collectionBackdropURL: imageURL(path: collection?.backdropPath, size: "w1280")
        )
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
        guard let first = searchResp?.results.first else {
            tvCache[cacheKey] = nil
            return nil
        }

        let detail: TMDBTVDetail? = await safeGet(
            path: "/tv/\(first.id)",
            queryItems: [
                URLQueryItem(name: "language", value: settings.tmdbLanguage),
                URLQueryItem(name: "append_to_response", value: "credits")
            ]
        )

        let result = ScrapedMetadata(
            tmdbID: first.id,
            title: detail?.name ?? first.name,
            originalTitle: detail?.originalName ?? first.originalName,
            overview: detail?.overview ?? first.overview ?? "",
            year: parseYear(detail?.firstAirDate ?? first.firstAirDate) ?? year,
            rating: detail?.voteAverage ?? first.voteAverage,
            genres: detail?.genres?.map(\.name) ?? [],
            runtimeMinutes: detail?.episodeRunTime?.first,
            posterURL: imageURL(path: detail?.posterPath ?? first.posterPath, size: "w500"),
            backdropURL: imageURL(path: detail?.backdropPath ?? first.backdropPath, size: "w1280"),
            tagline: detail?.tagline,
            cast: Array((detail?.credits?.cast ?? []).prefix(8).map(\.name)),
            collectionID: nil,
            collectionName: nil,
            collectionPosterURL: nil,
            collectionBackdropURL: nil
        )
        tvCache[cacheKey] = result
        return result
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
}

private struct TMDBCastMember: Decodable {
    let name: String
}

private struct TMDBMovieSummary: Decodable {
    let id: Int
    let title: String
    let originalTitle: String?
    let overview: String?
    let releaseDate: String?
    let voteAverage: Double?
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, title, overview
        case originalTitle = "original_title"
        case releaseDate = "release_date"
        case voteAverage = "vote_average"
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
    let posterPath: String?
    let backdropPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name, overview
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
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

    enum CodingKeys: String, CodingKey {
        case id, name, overview, tagline, genres, credits
        case originalName = "original_name"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case episodeRunTime = "episode_run_time"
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
