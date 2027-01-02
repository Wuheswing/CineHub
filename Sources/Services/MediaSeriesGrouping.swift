import Foundation

enum MediaSeriesGrouping {
    struct TVSeriesSignature {
        let canonicalKey: String
        let cleanTitle: String
        let seasonHint: Int?
    }

    struct MovieSeriesSignature {
        let canonicalKey: String
        let baseTitle: String
        let partHint: Int?
    }

    struct ConsolidationResult {
        let items: [MediaItem]
        let idRemap: [String: String]
        let didChange: Bool
    }

    // MARK: - Number Parsing (Arabic / Chinese / Roman / English / 上中下)

    static func parseNumberToken(_ raw: String) -> Int? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }

        if let num = Int(token), (1...99).contains(num) {
            return num
        }

        let lower = token.lowercased()
        switch lower {
        case "i", "ⅰ", "one", "上": return 1
        case "ii", "ⅱ", "two", "中": return 2
        case "iii", "ⅲ", "three", "下": return 3
        case "iv", "ⅳ", "four": return 4
        case "v", "ⅴ", "five": return 5
        case "vi", "ⅵ", "six": return 6
        case "vii", "ⅶ", "seven": return 7
        case "viii", "ⅷ", "eight": return 8
        case "ix", "ⅸ", "nine": return 9
        case "x", "ⅹ", "ten": return 10
        default: break
        }

        return parseChineseNumber(token)
    }

    private static func parseChineseNumber(_ text: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        let chars = Array(text)
        guard !chars.isEmpty else { return nil }
        if chars.count == 1 {
            if chars[0] == "十" { return 10 }
            return digits[chars[0]]
        }
        if let tenIndex = chars.firstIndex(of: "十") {
            let tensPart = Array(chars[..<tenIndex])
            let onesPart = Array(chars[(tenIndex + 1)...])
            let tens: Int
            if tensPart.isEmpty {
                tens = 1
            } else if tensPart.count == 1, let v = digits[tensPart[0]] {
                tens = v
            } else {
                return nil
            }
            let ones: Int
            if onesPart.isEmpty {
                ones = 0
            } else if onesPart.count == 1, let v = digits[onesPart[0]] {
                ones = v
            } else {
                return nil
            }
            let total = tens * 10 + ones
            return (1...99).contains(total) ? total : nil
        }
        return nil
    }

    // MARK: - TV Series Signature & Consolidation

    static func extractTVSeriesSignature(
        title: String,
        originalTitle: String? = nil,
        samplePath: String? = nil
    ) -> TVSeriesSignature {
        var working = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var seasonHint: Int? = nil

        // 1. Strip explicit season/part suffixes from title
        let suffixPatterns: [String] = [
            #"[\s._\-:：\(（\[【]*第\s*([一二三四五六七八九十两\d]{1,3})\s*[季部篇][\s\)\]）】]*$"#,
            #"(?i)[\s._\-:：\(（\[【]*(?:season|s)\s*(\d{1,2})[\s\)\]）】]*$"#,
            #"(?i)[\s._\-:：\(（\[【]*(?:part|pt\.?)\s*(\d{1,2}|[ivx]+|one|two|three|four|five)[\s\)\]）】]*$"#,
            #"[\s._\-:：\(（\[【]*([ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]|II|III|IV|V|VI|VII|VIII|IX|X)[\s\)\]）】]*$"#
        ]

        var matchedAny = true
        while matchedAny {
            matchedAny = false
            for pattern in suffixPatterns {
                if let match = lastMatch(pattern: pattern, in: working) {
                    let prefix = String(working[..<match.range.lowerBound]).trimmingCharacters(in: trimPunctuation)
                    if prefix.count >= 2 || hasAtLeastTwoCJK(prefix) {
                        if seasonHint == nil, let g = match.groups.first, let parsed = parseNumberToken(g) {
                            seasonHint = parsed
                        }
                        working = prefix
                        matchedAny = true
                        break
                    }
                }
            }
        }

        // 2. Trailing single/two-digit sequel number directly after >= 2 CJK chars (e.g. "庆余年2" -> "庆余年", hint=2)
        if let match = lastMatch(pattern: #"^([\s\S]*[\u{4e00}-\u{9fa5}][\s\S]*?)[\s._\-]*([2-9]|1[0-9])$"#, in: working) {
            let prefix = match.groups[0].trimmingCharacters(in: trimPunctuation)
            if hasAtLeastTwoCJK(prefix), let num = Int(match.groups[1]) {
                if seasonHint == nil {
                    seasonHint = num
                }
                working = prefix
            }
        }

        // 3. Fallback season hint from file path folder if title had none
        if seasonHint == nil, let samplePath {
            let parent = ((samplePath as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let grandParent = (((samplePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).lastPathComponent
            seasonHint = extractSeasonHint(from: parent) ?? extractSeasonHint(from: grandParent)
        }

        let cleanTitle = working.trimmingCharacters(in: trimPunctuation)
        let keySource = cleanTitle.isEmpty ? (originalTitle ?? title) : cleanTitle
        let canonicalKey = normalizeKey(keySource)
        return TVSeriesSignature(
            canonicalKey: canonicalKey,
            cleanTitle: cleanTitle.isEmpty ? title : cleanTitle,
            seasonHint: seasonHint
        )
    }

    static func extractSeasonHint(from text: String) -> Int? {
        if let m = firstMatch(pattern: #"(?i)(?:^|[\s._\-\(\[（【])(?:season|s)[\s._-]*(\d{1,2})(?:$|[\s._\-\)\]）】])"#, in: text) {
            if let raw = m.groups.first, let intVal = Int(raw), intVal == 0 {
                return 0
            }
            if let num = parseNumberToken(m.groups[0]) {
                return num
            }
        }
        if firstMatch(pattern: #"第\s*[0零]\s*季"#, in: text) != nil {
            return 0
        }
        if let m = firstMatch(pattern: #"第\s*([一二三四五六七八九十两\d]{1,3})\s*[季部篇]"#, in: text),
           let num = parseNumberToken(m.groups[0]) {
            return num
        }
        if let m = firstMatch(pattern: #"(?i)(?:^|[\s._\-\(\[（【])(?:part|pt\.?)[\s._-]*(\d{1,2}|[ivx]+|one|two|three|four|five)(?:$|[\s._\-\)\]）】])"#, in: text),
           let num = parseNumberToken(m.groups[0]) {
            return num
        }
        // Specials / OVA / OAD / SP / 特别篇 / 番外 -> Season 0 (match whole token or trailing folder tag)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if firstMatch(pattern: #"(?i)^(?:specials?|sp|sps|ova|oad)(?:[\s._-]*\d{1,2})?$"#, in: trimmed) != nil
            || firstMatch(pattern: #"(?i)(?:^|[\s._\-\(\[（【])(?:specials|sp|ova|oad)(?:$|[\s._\-\)\]）】])"#, in: trimmed) != nil
            || firstMatch(pattern: #"(?:特别篇|番外篇?)"#, in: trimmed) != nil {
            return 0
        }
        return nil
    }

    /// Merges duplicate TV show entries belonging to different seasons/parts into one master TV show item.
    /// Existing EpisodeItem.id values are preserved so per-episode watch progress is never lost.
    static func consolidateTVShows(in items: [MediaItem]) -> ConsolidationResult {
        var movies: [MediaItem] = []
        var shows: [MediaItem] = []
        for item in items {
            if item.type == .tvShow {
                shows.append(item)
            } else {
                movies.append(item)
            }
        }

        guard shows.count > 1 else {
            return ConsolidationResult(items: items, idRemap: [:], didChange: false)
        }

        // First build clusters by tmdbID (if present) or normalized clean title key
        struct ShowEntry {
            var item: MediaItem
            let sig: TVSeriesSignature
        }

        let entries = shows.map { show in
            ShowEntry(
                item: show,
                sig: extractTVSeriesSignature(
                    title: show.title,
                    originalTitle: show.originalTitle,
                    samplePath: show.episodes.first?.filePath
                )
            )
        }

        var clusters: [[ShowEntry]] = []
        for entry in entries {
            if let matchIdx = clusters.firstIndex(where: { cluster in
                cluster.contains(where: { shouldMergeTVShows(($0.item, $0.sig), (entry.item, entry.sig)) })
            }) {
                clusters[matchIdx].append(entry)
            } else {
                clusters.append([entry])
            }
        }

        var idRemap: [String: String] = [:]
        var mergedShows: [MediaItem] = []
        var didChange = false

        for cluster in clusters {
            if cluster.count == 1 {
                mergedShows.append(cluster[0].item)
                continue
            }

            didChange = true

            // Pick richest entry as primary (prefer manual match, scraped TMDB metadata, poster, earliest non-special season, largest episode list)
            let sortedCluster = cluster.sorted { lhs, rhs in
                if lhs.item.isManualMatch != rhs.item.isManualMatch { return lhs.item.isManualMatch }
                let lhsHasTMDB = lhs.item.tmdbID != nil
                let rhsHasTMDB = rhs.item.tmdbID != nil
                if lhsHasTMDB != rhsHasTMDB { return lhsHasTMDB }
                let lhsHasPoster = lhs.item.posterURL != nil
                let rhsHasPoster = rhs.item.posterURL != nil
                if lhsHasPoster != rhsHasPoster { return lhsHasPoster }
                let rawLhsSeason = lhs.sig.seasonHint ?? lhs.item.seasonNumbers.first(where: { $0 > 0 }) ?? lhs.item.seasonNumbers.first ?? 99
                let rawRhsSeason = rhs.sig.seasonHint ?? rhs.item.seasonNumbers.first(where: { $0 > 0 }) ?? rhs.item.seasonNumbers.first ?? 99
                // Treat Season 0 (特别篇) as lower priority than Season 1+
                let lhsSeason = rawLhsSeason == 0 ? 98 : rawLhsSeason
                let rhsSeason = rawRhsSeason == 0 ? 98 : rawRhsSeason
                if lhsSeason != rhsSeason { return lhsSeason < rhsSeason }
                return lhs.item.episodes.count > rhs.item.episodes.count
            }

            var primary = sortedCluster[0].item
            let primaryCleanTitle = sortedCluster[0].sig.cleanTitle
            if !primary.isManualMatch && !primaryCleanTitle.isEmpty && primary.title != primaryCleanTitle {
                primary.title = primaryCleanTitle
            }

            var epByKey: [String: EpisodeItem] = [:]
            var orderedEpisodeKeys: [String] = []
            func appendEpisode(_ ep: EpisodeItem) {
                let key = "\(ep.sourceID.uuidString):\(ep.filePath)"
                if epByKey[key] == nil {
                    orderedEpisodeKeys.append(key)
                }
                epByKey[key] = ep
            }

            // Re-label season number on primary if all its episodes are S1 and title explicitly indicated season > 1
            let primaryEpisodes = reassignSeasonIfNeeded(
                episodes: primary.episodes,
                seasonHint: sortedCluster[0].sig.seasonHint
            )
            primaryEpisodes.forEach(appendEpisode)

            var genresSet = primary.genres
            var castSet = primary.cast
            var tagsSet = primary.qualityTags

            for otherEntry in sortedCluster.dropFirst() {
                let other = otherEntry.item
                if other.id != primary.id {
                    idRemap[other.id] = primary.id
                }

                let adjustedEps = reassignSeasonIfNeeded(
                    episodes: other.episodes,
                    seasonHint: otherEntry.sig.seasonHint
                )
                adjustedEps.forEach(appendEpisode)

                if primary.posterURL == nil { primary.posterURL = other.posterURL }
                if primary.backdropURL == nil { primary.backdropURL = other.backdropURL }
                if (primary.overview.isEmpty || primary.overview.hasPrefix("暂无简介")),
                   !other.overview.isEmpty, !other.overview.hasPrefix("暂无简介") {
                    primary.overview = other.overview
                }
                if primary.originalTitle == nil { primary.originalTitle = other.originalTitle }
                if primary.tagline == nil { primary.tagline = other.tagline }
                if primary.director == nil { primary.director = other.director }
                if primary.rating == nil || (other.rating ?? 0) > (primary.rating ?? 0) {
                    primary.rating = other.rating
                }
                if let otherYear = other.year {
                    if let curYear = primary.year {
                        primary.year = min(curYear, otherYear)
                    } else {
                        primary.year = otherYear
                    }
                }
                if other.addedAt > primary.addedAt {
                    primary.addedAt = other.addedAt
                }
                if other.isFavorite {
                    primary.isFavorite = true
                }
                if other.isManualMatch {
                    primary.isManualMatch = true
                }
                for g in other.genres where !genresSet.contains(g) { genresSet.append(g) }
                for c in other.cast where !castSet.contains(c) { castSet.append(c) }
                for t in other.qualityTags where !tagsSet.contains(t) { tagsSet.append(t) }
            }

            primary.genres = genresSet
            primary.cast = Array(castSet.prefix(12))
            primary.qualityTags = Array(tagsSet.prefix(6))
            primary.episodes = orderedEpisodeKeys.compactMap { epByKey[$0] }
            mergedShows.append(primary)
        }

        if !didChange {
            return ConsolidationResult(items: items, idRemap: [:], didChange: false)
        }

        return ConsolidationResult(items: movies + mergedShows, idRemap: idRemap, didChange: true)
    }

    private static func shouldMergeTVShows(
        _ a: (item: MediaItem, sig: TVSeriesSignature),
        _ b: (item: MediaItem, sig: TVSeriesSignature)
    ) -> Bool {
        // Exact TMDB TV show match always merges (even when manually matched)
        if let idA = a.item.tmdbID, let idB = b.item.tmdbID, idA == idB {
            return true
        }

        // Respect manual match: never auto-merge solely by unscraped title heuristics
        if a.item.isManualMatch || b.item.isManualMatch {
            return false
        }

        // Canonical clean title must match (non-empty)
        guard !a.sig.canonicalKey.isEmpty, a.sig.canonicalKey == b.sig.canonicalKey else {
            return false
        }

        // Different non-nil TMDB IDs: only merge if at least one explicitly indicates a season/part > 1
        if let idA = a.item.tmdbID, let idB = b.item.tmdbID, idA != idB {
            let aHasSeasonMarker = ((a.sig.seasonHint ?? 0) > 1) || a.item.seasonNumbers.contains(where: { $0 > 1 })
            let bHasSeasonMarker = ((b.sig.seasonHint ?? 0) > 1) || b.item.seasonNumbers.contains(where: { $0 > 1 })
            return aHasSeasonMarker || bHasSeasonMarker
        }

        // Remake guard: if neither has a season hint, years differ by > 2, and both only have S1 with overlapping episode numbers, keep separate
        let noHints = (a.sig.seasonHint == nil && b.sig.seasonHint == nil)
        if noHints, let yA = a.item.year, let yB = b.item.year, abs(yA - yB) > 2 {
            let bothOnlyS1 = a.item.seasonNumbers == [1] && b.item.seasonNumbers == [1]
            let aEpNums = Set(a.item.episodes.map(\.episodeNumber))
            let bEpNums = Set(b.item.episodes.map(\.episodeNumber))
            if bothOnlyS1 && !aEpNums.isDisjoint(with: bEpNums) {
                return false
            }
        }

        return true
    }

    private static func reassignSeasonIfNeeded(episodes: [EpisodeItem], seasonHint: Int?) -> [EpisodeItem] {
        guard !episodes.isEmpty else { return episodes }
        // Never relabel Season 0 (特别篇) episodes into Season 2+
        let allCurrentlyS1 = episodes.allSatisfy { $0.seasonNumber == 1 }
        guard allCurrentlyS1 else { return episodes }

        // If title itself explicitly says Season 2/3/..., relabel uniformly (keeping EpisodeItem.id intact)
        if let hint = seasonHint, hint > 1 {
            return episodes.map { ep in
                guard ep.seasonNumber != 0 else { return ep }
                var copy = ep
                copy.seasonNumber = hint
                return copy
            }
        }

        // Otherwise infer per-episode from folder name if it contains a season hint > 1
        return episodes.map { ep in
            guard ep.seasonNumber != 0 else { return ep }
            var copy = ep
            let parent = ((ep.filePath as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let grandParent = (((ep.filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).lastPathComponent
            if let inferred = extractSeasonHint(from: parent) ?? extractSeasonHint(from: grandParent), inferred > 1 {
                copy.seasonNumber = inferred
            }
            return copy
        }
    }

    // MARK: - Movie Series Signature & Display Aggregation

    static func cleanCollectionName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = ["（系列）", "(系列)", "系列合集", "合集", "系列", " Collection", " collection"]
        for suffix in suffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? raw : name
    }

    static func extractMovieSeriesSignature(title: String) -> MovieSeriesSignature {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var working = trimmed
        var partHint: Int? = nil

        // 1. Explicit part/chapter/volume/上下部 suffixes
        let partPatterns: [String] = [
            #"[\s._\-:：\(（\[【]*([上中下])部?[\s\)\]）】]*$"#,
            #"[\s._\-:：\(（\[【]*第\s*([一二三四五六七八九十两\d]{1,3})\s*[部篇集章][\s\)\]）】]*$"#,
            #"(?i)[\s._\-:：\(（\[【]*(?:part|pt\.?|vol\.?|chapter)\s*(\d{1,2}|[ivx]+|one|two|three|four|five)[\s\)\]）】]*$"#
        ]
        for pattern in partPatterns {
            if let match = lastMatch(pattern: pattern, in: working) {
                let prefix = String(working[..<match.range.lowerBound]).trimmingCharacters(in: trimPunctuation)
                if isValidSeriesBase(prefix) {
                    if let g = match.groups.first {
                        partHint = parseNumberToken(g)
                    }
                    working = prefix
                    break
                }
            }
        }

        // 2. Colon / subtitle prefix (e.g. "指环王：护戒使者", "复仇者联盟4：终局之战", "John Wick: Chapter 4")
        if let colonMatch = firstMatch(pattern: #"[:：]|\s-\s"#, in: working) {
            let left = String(working[..<colonMatch.range.lowerBound]).trimmingCharacters(in: trimPunctuation)
            let (strippedLeft, leftPart) = stripTrailingSequelNumber(from: left)
            if hasAtLeastTwoCJK(strippedLeft) || hasAtLeastFourASCII(strippedLeft) {
                return MovieSeriesSignature(
                    canonicalKey: normalizeKey(strippedLeft),
                    baseTitle: strippedLeft,
                    partHint: partHint ?? leftPart
                )
            }
        }

        // 3. Chinese franchise patterns: "哈利·波特与..." / "大话西游之..."
        if let match = firstMatch(pattern: #"^([\u{4e00}-\u{9fa5}]+·[\u{4e00}-\u{9fa5}]+)与.+"#, in: working) {
            let base = match.groups[0].trimmingCharacters(in: trimPunctuation)
            if isValidSeriesBase(base) {
                return MovieSeriesSignature(canonicalKey: normalizeKey(base), baseTitle: base, partHint: partHint)
            }
        }
        if let match = firstMatch(pattern: #"^([\u{4e00}-\u{9fa5}]{3,10})之.+"#, in: working) {
            let base = match.groups[0].trimmingCharacters(in: trimPunctuation)
            return MovieSeriesSignature(canonicalKey: normalizeKey(base), baseTitle: base, partHint: partHint)
        }

        // 4. Trailing sequel numbers (Arabic 1..20 / Roman II..X / Chinese 一..十)
        let (stripped, trailingPart) = stripTrailingSequelNumber(from: working)
        let finalPart = partHint ?? trailingPart
        return MovieSeriesSignature(
            canonicalKey: normalizeKey(stripped),
            baseTitle: stripped.isEmpty ? trimmed : stripped,
            partHint: finalPart
        )
    }

    private static func stripTrailingSequelNumber(from text: String) -> (base: String, part: Int?) {
        let trimmed = text.trimmingCharacters(in: trimPunctuation)

        // Trailing Arabic 1..20
        if let match = lastMatch(pattern: #"^(.*?)[\s._\-]*([1-9]|1[0-9]|20)$"#, in: trimmed) {
            let prefix = match.groups[0].trimmingCharacters(in: trimPunctuation)
            if isValidSeriesBase(prefix), let num = Int(match.groups[1]) {
                return (prefix, num)
            }
        }

        // Trailing Roman II..X or Unicode Roman
        if let match = lastMatch(pattern: #"^(.*?)[\s._\-]+(II|III|IV|V|VI|VII|VIII|IX|X|[ⅡⅢⅣⅤⅥⅦⅧⅨⅩ])$"#, in: trimmed) {
            let prefix = match.groups[0].trimmingCharacters(in: trimPunctuation)
            if isValidSeriesBase(prefix), let num = parseNumberToken(match.groups[1]) {
                return (prefix, num)
            }
        }
        if let match = lastMatch(pattern: #"^(.*?)([ⅡⅢⅣⅤⅥⅦⅧⅨⅩ])$"#, in: trimmed) {
            let prefix = match.groups[0].trimmingCharacters(in: trimPunctuation)
            if isValidSeriesBase(prefix), let num = parseNumberToken(match.groups[1]) {
                return (prefix, num)
            }
        }

        // Trailing Chinese numeral 一..十 (requires at least 2 CJK chars before it, and exclude words like 唯一/统一/之一)
        if let match = lastMatch(pattern: #"^([\s\S]*[\u{4e00}-\u{9fa5}][\s\S]*?)[\s._\-]*([一二三四五六七八九十])$"#, in: trimmed) {
            let prefix = match.groups[0].trimmingCharacters(in: trimPunctuation)
            let numeral = match.groups[1]
            let protectedSuffixes = ["唯", "统", "之", "第", "合", "归", "万", "千", "百", "十"]
            if hasAtLeastTwoCJK(prefix),
               !(numeral == "一" && protectedSuffixes.contains(where: { prefix.hasSuffix($0) })),
               let num = parseNumberToken(numeral) {
                return (prefix, num)
            }
        }

        return (trimmed, nil)
    }

    /// Builds poster-wall display items: merges 2+ movies in the same series into one master entry while preserving standalone movies.
    static func buildDisplayItems(from rawItems: [MediaItem], mergeEnabled: Bool) -> [MediaItem] {
        guard mergeEnabled else { return rawItems }

        var nonMovies: [MediaItem] = []
        var movies: [MediaItem] = []
        for item in rawItems {
            if item.type == .movie {
                movies.append(item)
            } else {
                nonMovies.append(item)
            }
        }

        guard movies.count > 1 else { return rawItems }

        // Pass 1: register TMDB collection names -> collection group keys so unscraped siblings can join them
        var nameToTMDBKey: [String: String] = [:]
        for movie in movies {
            if let colID = movie.collectionID, let colName = movie.collectionName, !colName.isEmpty {
                let clean = cleanCollectionName(colName)
                let norm = normalizeKey(clean)
                if !norm.isEmpty {
                    nameToTMDBKey[norm] = "tmdb_col_\(colID)"
                }
            }
        }

        // Pass 2: group movies
        struct GroupedMovie {
            let movie: MediaItem
            let baseTitle: String
            let partHint: Int?
        }

        var groups: [String: [GroupedMovie]] = [:]
        var orderedGroupKeys: [String] = []

        for movie in movies {
            let fallbackSig = extractMovieSeriesSignature(title: movie.title)
            let groupKey: String
            let displayBaseTitle: String

            if let colID = movie.collectionID {
                groupKey = "tmdb_col_\(colID)"
                if let colName = movie.collectionName, !colName.isEmpty {
                    displayBaseTitle = cleanCollectionName(colName)
                } else {
                    displayBaseTitle = fallbackSig.baseTitle
                }
            } else if movie.isManualMatch {
                // Respect manual match: never group by loose title-stem heuristics
                groupKey = "solo_\(movie.id)"
                displayBaseTitle = movie.title
            } else if let mappedTMDBKey = nameToTMDBKey[fallbackSig.canonicalKey] {
                groupKey = mappedTMDBKey
                displayBaseTitle = fallbackSig.baseTitle
            } else if !fallbackSig.canonicalKey.isEmpty {
                groupKey = "title_\(fallbackSig.canonicalKey)"
                displayBaseTitle = fallbackSig.baseTitle
            } else {
                groupKey = "solo_\(movie.id)"
                displayBaseTitle = movie.title
            }

            if groups[groupKey] == nil {
                orderedGroupKeys.append(groupKey)
                groups[groupKey] = []
            }
            groups[groupKey]?.append(GroupedMovie(movie: movie, baseTitle: displayBaseTitle, partHint: fallbackSig.partHint))
        }

        // Pass 3: emit master series entry when count >= 2, else original standalone movie
        var resultMovies: [MediaItem] = []
        for key in orderedGroupKeys {
            guard let entries = groups[key], !entries.isEmpty else { continue }
            if entries.count == 1 {
                resultMovies.append(entries[0].movie)
                continue
            }

            let hasMissingYear = entries.contains { $0.movie.year == nil }
            let distinctParts = Set(entries.compactMap(\.partHint))
            let preferPartOrder = hasMissingYear && distinctParts.count >= max(2, entries.count - 1)

            let sortedEntries = entries.sorted { lhs, rhs in
                if preferPartOrder {
                    let lp = lhs.partHint ?? 999
                    let rp = rhs.partHint ?? 999
                    if lp != rp { return lp < rp }
                }
                let ly = lhs.movie.year ?? 9999
                let ry = rhs.movie.year ?? 9999
                if ly != ry { return ly < ry }
                let lp = lhs.partHint ?? 999
                let rp = rhs.partHint ?? 999
                if lp != rp { return lp < rp }
                return lhs.movie.title.localizedStandardCompare(rhs.movie.title) == .orderedAscending
            }

            let sortedMovies = sortedEntries.map(\.movie)
            let first = sortedMovies[0]

            // Pick cleanest master title: prefer TMDB collectionName, else shortest clean baseTitle
            let masterTitle: String
            if let colName = sortedMovies.compactMap(\.collectionName).first(where: { !$0.isEmpty }) {
                masterTitle = cleanCollectionName(colName)
            } else {
                masterTitle = sortedEntries.map(\.baseTitle).min(by: { $0.count < $1.count }) ?? first.title
            }

            let posterURL = sortedMovies.compactMap(\.collectionPosterURL).first
                ?? sortedMovies.compactMap(\.posterURL).first
            let backdropURL = sortedMovies.compactMap(\.collectionBackdropURL).first
                ?? sortedMovies.compactMap(\.backdropURL).first
                ?? posterURL

            let ratings = sortedMovies.compactMap(\.rating).filter { $0 > 0 }
            let avgRating: Double? = ratings.isEmpty ? nil : (ratings.reduce(0, +) / Double(ratings.count))

            var genres: [String] = []
            var cast: [String] = []
            var qualityTags: [String] = []
            for m in sortedMovies {
                for g in m.genres where !genres.contains(g) { genres.append(g) }
                for c in m.cast where !cast.contains(c) { cast.append(c) }
                for t in m.qualityTags where !qualityTags.contains(t) { qualityTags.append(t) }
            }

            let totalSize = sortedMovies.compactMap(\.fileSize).reduce(Int64(0), +)
            let latestAddedAt = sortedMovies.map(\.addedAt).max() ?? first.addedAt
            let anyFavorite = sortedMovies.contains(where: \.isFavorite)
            let partSummary = sortedMovies.map(\.title).joined(separator: "、")
            let overview = "系列合集（共 \(sortedMovies.count) 部）：\(partSummary)。\n\n\(first.overview)"

            let seriesItem = MediaItem(
                id: "series_\(key)",
                type: .movie,
                title: masterTitle,
                originalTitle: first.originalTitle,
                overview: overview,
                year: sortedMovies.compactMap(\.year).min(),
                rating: avgRating,
                genres: Array(genres.prefix(6)),
                runtimeMinutes: nil,
                tmdbID: nil,
                posterURL: posterURL,
                backdropURL: backdropURL,
                tagline: "系列合集 · 共 \(sortedMovies.count) 部影片",
                cast: Array(cast.prefix(10)),
                sourceID: first.sourceID,
                filePath: nil,
                fsId: nil,
                fileSize: totalSize > 0 ? totalSize : nil,
                qualityTags: Array(qualityTags.prefix(4)),
                episodes: [],
                addedAt: latestAddedAt,
                isFavorite: anyFavorite,
                collectionID: sortedMovies.compactMap(\.collectionID).first,
                collectionName: masterTitle,
                collectionPosterURL: sortedMovies.compactMap(\.collectionPosterURL).first,
                collectionBackdropURL: sortedMovies.compactMap(\.collectionBackdropURL).first,
                seriesInstallments: sortedMovies,
                directStreamURL: nil,
                director: sortedMovies.compactMap(\.director).first,
                isManualMatch: false
            )
            resultMovies.append(seriesItem)
        }

        return nonMovies + resultMovies
    }

    // MARK: - String & Regex Helpers

    private static let trimPunctuation = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "-._:：()（）[]【】"))

    static func normalizeKey(_ text: String) -> String {
        let lower = text.lowercased()
        let filtered = lower.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || (0x4E00...0x9FFF).contains(scalar.value)
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private static func isValidSeriesBase(_ text: String) -> Bool {
        hasAtLeastTwoCJK(text) || hasAtLeastThreeASCII(text)
    }

    private static func hasAtLeastTwoCJK(_ text: String) -> Bool {
        let count = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        return count >= 2
    }

    private static func hasAtLeastThreeASCII(_ text: String) -> Bool {
        let count = text.unicodeScalars.filter { CharacterSet.letters.contains($0) && $0.isASCII }.count
        return count >= 3
    }

    private static func hasAtLeastFourASCII(_ text: String) -> Bool {
        let count = text.unicodeScalars.filter { CharacterSet.letters.contains($0) && $0.isASCII }.count
        return count >= 4
    }

    private struct RegexResult {
        let range: Range<String.Index>
        let groups: [String]
    }

    private static func firstMatch(pattern: String, in text: String) -> RegexResult? {
        allMatches(pattern: pattern, in: text).first
    }

    private static func lastMatch(pattern: String, in text: String) -> RegexResult? {
        allMatches(pattern: pattern, in: text).last
    }

    private static func allMatches(pattern: String, in text: String) -> [RegexResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match in
            guard let fullRange = Range(match.range, in: text) else { return nil }
            var groups: [String] = []
            for idx in 1..<match.numberOfRanges {
                if let r = Range(match.range(at: idx), in: text) {
                    groups.append(String(text[r]))
                }
            }
            return RegexResult(range: fullRange, groups: groups)
        }
    }
}
