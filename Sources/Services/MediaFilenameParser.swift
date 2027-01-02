import Foundation

struct ParsedMediaInfo {
    let mediaType: MediaType
    let cleanTitle: String
    let year: Int?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let qualityTags: [String]
}

enum MediaFilenameParser {
    private static let qualityMatchers: [(pattern: String, label: String)] = [
        (#"(?i)\b(2160p|4k|uhd)\b"#, "4K"),
        (#"(?i)\b1080p\b"#, "1080P"),
        (#"(?i)\b720p\b"#, "720P"),
        (#"(?i)\bimax\b"#, "IMAX"),
        (#"(?i)\b(dovi|dolby[\s._-]?vision|\bdv\b)\b"#, "Dolby Vision"),
        (#"(?i)\b(hdr10\+|hdr10|hdr)\b"#, "HDR"),
        (#"(?i)\b(60fps|60帧)\b"#, "60FPS"),
        (#"(?i)\bremux\b"#, "REMUX"),
        (#"(?i)\b(blu[\s._-]?ray|bdrip|bdremux)\b"#, "BluRay"),
        (#"(?i)\b(web[\s._-]?dl|webrip)\b"#, "WEB-DL"),
        (#"(?i)\b(10[\s._-]?bit|hi10p?)\b"#, "10bit"),
        (#"(?i)\b(x265|h\.?265|hevc)\b"#, "HEVC"),
        (#"(?i)\b(atmos|truehd|dts[\s._-]?hd)\b"#, "全景声"),
        (#"(?i)\bdts(?:[\s._-]?x)?\b"#, "DTS"),
        (#"(?i)\bflac\b"#, "FLAC"),
        (#"(?i)\bhq\b"#, "HQ"),
        (#"(?i)\baac\b"#, "AAC")
    ]

    private static let noiseCutPattern = #"(?i)(?:^|[\s._\-\[\(（【])(2160p|1080p|720p|480p|360p|4k|uhd|imax|hdr10\+?|hdr|dv|dovi|hlg|sdr|60fps|120fps|remux|blu[\s._-]?ray|bdrip|bdremux|web[\s._-]?dl|webrip|hdtv|x264|x265|h\.?264|h\.?265|hevc|avc|10[\s._-]?bit|8[\s._-]?bit|hi10p?|hq|aac|ac3|eac3|ddp?5?\.?1?|dd5\.1|dts[\s._-]?hd|dts[\s._-]?x|dts|truehd|atmos|flac|mp3|opus|chs|cht|gb|big5|jpsc|jptc|subbed|dubbed|proper|repack|extended|uncut|directors?[\s._-]?cut|国英双语|中英双字|中文字幕|双语字幕|简繁内封|内封字幕|内嵌字幕|特效字幕|未删减|加长版|导剪版|导演剪辑版|高码率?)(?:$|[\s._\-\]\)）】].*)"#

    private static let excludedEpisodeNumbers: Set<Int> = [
        240, 360, 480, 540, 720, 1080, 1440, 2160, 4320, 264, 265
    ]

    private static let cjkReleaseNoiseTokens: Set<String> = [
        "国语", "粤语", "中字", "双语", "双字", "简中", "繁中", "中英", "国英",
        "国英双语", "中英双字", "中文字幕", "双语字幕", "特效字幕", "简繁", "内封", "内嵌",
        "外挂", "字幕", "无删减", "未删减", "加长版", "导剪版", "导演剪辑版", "高码", "高码率",
        "重制", "修复", "修正", "完整版", "公映版", "蓝光", "高清", "杜比", "无水印",
        "珍藏版", "收藏版", "典藏版", "合集", "全集", "60帧", "高帧率", "纯净版"
    ]

    static func parse(filePath: String) -> ParsedMediaInfo {
        let nsPath = filePath as NSString
        let filename = (nsPath.lastPathComponent as NSString).deletingPathExtension
        let parentFolder = ((nsPath.deletingLastPathComponent as NSString).lastPathComponent)
        let grandParentFolder = (((nsPath.deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).lastPathComponent)

        let qualityTags = extractQualityTags(from: filename)
        let parentSeason = extractSeasonFromFolder(parentFolder)
        let grandSeason = extractSeasonFromFolder(grandParentFolder)
        let folderSeason = parentSeason ?? grandSeason

        // 1. Check explicit TV / Special / Variety / Anime fansub episode patterns
        if let parsedEp = extractTVEpisode(from: filename, parentFolder: parentFolder) {
            let cleanedPrefix = cleanRawTitle(parsedEp.titlePrefix)
            let rawCandidateTitle: String
            if cleanedPrefix.count >= 2 || hasCJK(cleanedPrefix) {
                rawCandidateTitle = cleanedPrefix
            } else if parentSeason != nil, !isGenericFolder(grandParentFolder) {
                rawCandidateTitle = cleanRawTitle(grandParentFolder)
            } else if !isGenericFolder(parentFolder) {
                rawCandidateTitle = cleanRawTitle(parentFolder)
            } else {
                rawCandidateTitle = cleanRawTitle(filename)
            }

            let tvSig = MediaSeriesGrouping.extractTVSeriesSignature(title: rawCandidateTitle)
            let resolvedSeason = resolveSeasonNumber(
                explicitSeason: parsedEp.season,
                folderSeason: folderSeason,
                titleSeason: tvSig.seasonHint
            )

            let year = parsedEp.yearHint
                ?? extractYear(from: filename)
                ?? extractYear(from: parentFolder)
                ?? extractYear(from: grandParentFolder)

            return ParsedMediaInfo(
                mediaType: .tvShow,
                cleanTitle: tvSig.cleanTitle.isEmpty ? filename : tvSig.cleanTitle,
                year: year,
                seasonNumber: resolvedSeason,
                episodeNumber: parsedEp.episode,
                qualityTags: qualityTags
            )
        }

        // 1b. Pure-number episode files inside a season/series/specials folder (e.g. "01.mp4", "[02].mkv", "05v2.mp4")
        let strippedNumericStem = replacing(pattern: #"\[[^\]]*\]|【[^】]*】"#, in: filename, with: " ")
        let compactStem = replacing(pattern: noiseCutPattern, in: strippedNumericStem, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let epNum = extractPureNumericEpisode(from: compactStem) ?? extractPureNumericEpisode(from: filename),
           !isGenericFolder(parentFolder) {
            let rawFolderTitle: String
            if parentSeason != nil, !isGenericFolder(grandParentFolder) {
                rawFolderTitle = cleanRawTitle(grandParentFolder)
            } else {
                rawFolderTitle = cleanRawTitle(parentFolder)
            }
            let tvSig = MediaSeriesGrouping.extractTVSeriesSignature(title: rawFolderTitle)
            let resolvedSeason = resolveSeasonNumber(
                explicitSeason: nil,
                folderSeason: folderSeason,
                titleSeason: tvSig.seasonHint
            )
            let year = extractYear(from: parentFolder) ?? extractYear(from: grandParentFolder)

            return ParsedMediaInfo(
                mediaType: .tvShow,
                cleanTitle: tvSig.cleanTitle.isEmpty ? rawFolderTitle : tvSig.cleanTitle,
                year: year,
                seasonNumber: resolvedSeason,
                episodeNumber: epNum,
                qualityTags: qualityTags
            )
        }

        // 2. Movie fallback
        let year = extractYear(from: filename) ?? extractYear(from: parentFolder)
        var title = cleanRawTitle(filename)
        if title.count < 2 && !hasCJK(title), !isGenericFolder(parentFolder) {
            title = cleanRawTitle(parentFolder)
        }

        return ParsedMediaInfo(
            mediaType: .movie,
            cleanTitle: title.isEmpty ? filename : title,
            year: year,
            seasonNumber: nil,
            episodeNumber: nil,
            qualityTags: qualityTags
        )
    }

    // MARK: - Season Resolution

    private static func resolveSeasonNumber(
        explicitSeason: Int?,
        folderSeason: Int?,
        titleSeason: Int?
    ) -> Int {
        // Explicit season 0 (S00 / OVA / OAD / SP / 特别篇 / 番外) always wins
        if explicitSeason == 0 { return 0 }
        if let s = explicitSeason, s > 1 { return s }
        if let hint = folderSeason ?? titleSeason {
            if hint == 0 { return 0 }
            if hint > 1 { return hint }
        }
        return explicitSeason ?? folderSeason ?? titleSeason ?? 1
    }

    // MARK: - Episode Extractors

    private struct EpisodeMatch {
        let season: Int?
        let episode: Int
        let titlePrefix: String
        let yearHint: Int?

        init(season: Int?, episode: Int, titlePrefix: String, yearHint: Int? = nil) {
            self.season = season
            self.episode = episode
            self.titlePrefix = titlePrefix
            self.yearHint = yearHint
        }
    }

    private static func extractTVEpisode(from text: String, parentFolder: String) -> EpisodeMatch? {
        // Pattern A: S01E02 / S00E01 / S1E02 / S01.E02
        if let match = firstMatch(pattern: #"(?i)(?:^|[\s._\-\[\(（【])[sS](\d{1,2})[\s._-]*[eE][pP]?(\d{1,4})(?:$|[\s._\-\]\)）】vV])"#, in: text),
           match.groups.count >= 2,
           let season = Int(match.groups[0]),
           let episode = Int(match.groups[1]) {
            let prefix = String(text[..<match.range.lowerBound])
            return EpisodeMatch(season: season, episode: episode, titlePrefix: prefix)
        }

        // Pattern B: 1x02
        if let match = firstMatch(pattern: #"(?i)\b(\d{1,2})x(\d{1,3})\b"#, in: text),
           match.groups.count >= 2,
           let season = Int(match.groups[0]),
           let episode = Int(match.groups[1]) {
            let prefix = String(text[..<match.range.lowerBound])
            return EpisodeMatch(season: season, episode: episode, titlePrefix: prefix)
        }

        // Pattern C: 第05集 / 第5话 / 第03期
        if let match = firstMatch(pattern: #"第\s*(\d{1,4})\s*[集话期]"#, in: text),
           let firstGroup = match.groups.first,
           let episode = Int(firstGroup) {
            let prefix = String(text[..<match.range.lowerBound])
            return EpisodeMatch(season: nil, episode: episode, titlePrefix: prefix)
        }

        // Pattern D: Chinese variety show date episodes (e.g. 20240512期, 2024.05.12, 2024-05-12)
        if let variety = extractVarietyDateEpisode(from: text, parentFolder: parentFolder) {
            return variety
        }

        // Pattern E: Anime bracketed fansub pattern `[组名][片名][05][1080P]` or `[SubGroup][Title][SP01][1080p]`
        // Run before generic Special matching so `[Group][Title][SP02]` preserves `Title`.
        if let bracketFansub = extractBracketedFansubEpisode(from: text) {
            return bracketFansub
        }

        // Pattern F: Specials (OVA / OAD / SP / 特别篇 / 番外 / 番外篇) -> season 0
        if let special = extractSpecialEpisode(from: text) {
            return special
        }

        // Pattern G: EP05 / E05 (standalone)
        if let match = firstMatch(pattern: #"(?i)(?:^|[\s._\-\[\(（【])(?:EP|E)(\d{1,3})(?:$|[\s._\-\]\)）】vV])"#, in: text),
           let firstGroup = match.groups.first,
           let episode = Int(firstGroup),
           !isExcludedEpisodeNumber(episode) {
            let prefix = String(text[..<match.range.lowerBound])
            return EpisodeMatch(season: nil, episode: episode, titlePrefix: prefix)
        }

        // Pattern H: Dash-separated fansub episode `[SubGroup] Title - 05 [1080p]` or `Title - 05 [1080p]`
        if let dashFansub = extractDashFansubEpisode(from: text) {
            return dashFansub
        }

        return nil
    }

    private static func extractVarietyDateEpisode(from text: String, parentFolder: String) -> EpisodeMatch? {
        // Explicit "期" marker: e.g. 20240512期, 2024.05.12期, 2024-05-12期
        if let match = firstMatch(pattern: #"(?:^|[\s._\-\[\(（【])((?:19|20)\d{2})[.\-_]?([01]\d)[.\-_]?([0-3]\d)\s*期"#, in: text),
           match.groups.count >= 3,
           let ep = validDateEpisodeNumber(yearStr: match.groups[0], monthStr: match.groups[1], dayStr: match.groups[2]) {
            let prefix = String(text[..<match.range.lowerBound])
            return EpisodeMatch(season: nil, episode: ep.number, titlePrefix: prefix, yearHint: ep.year)
        }

        // Date without "期" inside a non-generic show folder: e.g. 2024.05.12 / 2024-05-12 / 2024_05_12
        if !isGenericFolder(parentFolder) {
            if let match = firstMatch(pattern: #"(?:^|[\s._\-\[\(（【])((?:19|20)\d{2})[.\-_]([01]\d)[.\-_]([0-3]\d)(?:$|[\s._\-\]\)）】期])"#, in: text),
               match.groups.count >= 3,
               let ep = validDateEpisodeNumber(yearStr: match.groups[0], monthStr: match.groups[1], dayStr: match.groups[2]) {
                let prefix = String(text[..<match.range.lowerBound])
                return EpisodeMatch(season: nil, episode: ep.number, titlePrefix: prefix, yearHint: ep.year)
            }
            if let match = firstMatch(pattern: #"(?:^|[\s._\-\[\(（【])((?:19|20)\d{2})([01]\d)([0-3]\d)(?:$|[\s._\-\]\)）】期])"#, in: text),
               match.groups.count >= 3,
               let ep = validDateEpisodeNumber(yearStr: match.groups[0], monthStr: match.groups[1], dayStr: match.groups[2]) {
                let prefix = String(text[..<match.range.lowerBound])
                return EpisodeMatch(season: nil, episode: ep.number, titlePrefix: prefix, yearHint: ep.year)
            }
        }
        return nil
    }

    private static func validDateEpisodeNumber(yearStr: String, monthStr: String, dayStr: String) -> (year: Int, number: Int)? {
        guard let y = Int(yearStr), (1990...2035).contains(y),
              let m = Int(monthStr), (1...12).contains(m),
              let d = Int(dayStr), (1...31).contains(d) else {
            return nil
        }
        return (y, y * 10000 + m * 100 + d)
    }

    private static func extractSpecialEpisode(from text: String) -> EpisodeMatch? {
        // Bracketed or standalone OVA / OAD / SP / 特别篇 / 番外(篇) with optional number
        let patterns: [String] = [
            #"(?i)(?:^|[\s._\-\[\(（【])(OVA|OAD|SP)[\s._-]*(\d{1,3})(?:v\d)?(?:$|[\s._\-\]\)）】])"#,
            #"(?:^|[\s._\-\[\(（【])(特别篇|番外篇?)[\s._-]*(\d{1,3})?(?:$|[\s._\-\]\)）】])"#,
            #"(?i)(?:^|[\s._\-\[\(（【])(OVA|OAD|SP)(?:$|[\s._\-\]\)）】])"#
        ]

        for pattern in patterns {
            if let match = firstMatch(pattern: pattern, in: text) {
                let epNum: Int
                if match.groups.count >= 2, let parsed = Int(match.groups[1]), parsed > 0 {
                    epNum = parsed
                } else {
                    epNum = 1
                }
                let prefix = String(text[..<match.range.lowerBound])
                return EpisodeMatch(season: 0, episode: epNum, titlePrefix: prefix)
            }
        }
        return nil
    }

    private static func extractBracketedFansubEpisode(from text: String) -> EpisodeMatch? {
        let tokenMatches = allMatches(pattern: #"\[([^\[\]]+)\]|【([^【】]+)】"#, in: text)
        guard tokenMatches.count >= 2 else { return nil }

        let tokens: [String] = tokenMatches.compactMap { m in
            let raw = m.groups.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.isEmpty ? nil : raw
        }
        guard tokens.count >= 2 else { return nil }

        // Look for an episode token like "05", "05v2", "05 END", "SP01", "OVA02"
        var episodeIndex: Int?
        var parsedSeason: Int?
        var parsedEpisode: Int?

        for (idx, token) in tokens.enumerated() {
            if let sp = firstMatch(pattern: #"(?i)^(OVA|OAD|SP)[\s._-]*(\d{1,3})?(?:v\d)?$"#, in: token) {
                episodeIndex = idx
                parsedSeason = 0
                parsedEpisode = (sp.groups.count >= 2 ? Int(sp.groups[1]) : nil) ?? 1
                break
            }
            if let m = firstMatch(pattern: #"(?i)^(\d{1,3})(?:v\d)?(?:\s*(?:END|FIN|完))?$"#, in: token),
               let num = Int(m.groups[0]),
               (1...999).contains(num),
               !isExcludedEpisodeNumber(num),
               !isLikelyYear(num) {
                // Skip if it's the very first token and looks like a subgroup index when title follows later
                if idx == 0 && tokens.count >= 3 { continue }
                episodeIndex = idx
                parsedEpisode = num
                break
            }
        }

        guard let epIdx = episodeIndex, let epNum = parsedEpisode else { return nil }

        // Collect candidate title tokens before episode index (skip subgroup at index 0 when >= 2 tokens before ep)
        let preTokens = Array(tokens[..<epIdx]).filter { !isTechnicalBracketToken($0) }
        guard !preTokens.isEmpty else { return nil }

        let titleToken: String
        if preTokens.count >= 2 {
            // [Group][Title][05][1080P] -> skip [Group] at index 0
            titleToken = preTokens[1]
        } else {
            // [Title][05][1080P]
            titleToken = preTokens[0]
        }

        guard !titleToken.isEmpty, !isTechnicalBracketToken(titleToken) else { return nil }
        return EpisodeMatch(season: parsedSeason, episode: epNum, titlePrefix: titleToken)
    }

    private static func extractDashFansubEpisode(from text: String) -> EpisodeMatch? {
        // Matches: `[SubGroup] Title - 05 [1080p]`, `Title - 05v2 [HEVC]`, `Title - 12 (WEB)`, `Title - 05`
        let hasBracketTag = firstMatch(pattern: #"^\[[^\]]+\]|^【[^】]+】"#, in: text) != nil
        let matches = allMatches(
            pattern: #"(?i)\s[-–—]\s(\d{1,3})(?:v\d)?(?:\s*(?:END|FIN|完))?(?=$|[\s._\-\[\(（【])"#,
            in: text
        )
        guard let match = matches.last,
              let numStr = match.groups.first,
              let epNum = Int(numStr),
              (1...999).contains(epNum),
              !isExcludedEpisodeNumber(epNum),
              !isLikelyYear(numStr) else {
            return nil
        }

        let after = String(text[match.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let isZeroPadded = numStr.count >= 2 && numStr.hasPrefix("0")
        let followedByBracketOrSpec = after.hasPrefix("[") || after.hasPrefix("【") || after.hasPrefix("(")
            || firstMatch(pattern: #"(?i)^(end|fin|完|\d{3,4}p|hevc|x26[45]|web|bd|flac|aac)\b"#, in: after) != nil

        // Guard against movie titles like "Spider-Man - 2"
        guard hasBracketTag || isZeroPadded || followedByBracketOrSpec else {
            return nil
        }

        let prefix = String(text[..<match.range.lowerBound])
        return EpisodeMatch(season: nil, episode: epNum, titlePrefix: prefix)
    }

    private static func extractPureNumericEpisode(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = firstMatch(pattern: #"^[\[\(【]?(\d{1,3})(?:[vV]\d)?[\]\)】]?$"#, in: trimmed),
              let num = Int(match.groups[0]),
              (1...999).contains(num),
              !isExcludedEpisodeNumber(num) else {
            return nil
        }
        return num
    }

    private static func isExcludedEpisodeNumber(_ num: Int) -> Bool {
        excludedEpisodeNumbers.contains(num)
    }

    private static func isLikelyYear(_ num: Int) -> Bool {
        (1920...2035).contains(num)
    }

    private static func isLikelyYear(_ text: String) -> Bool {
        if let num = Int(text), text.count == 4 {
            return isLikelyYear(num)
        }
        return false
    }

    private static func isTechnicalBracketToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLikelyYear(trimmed) { return true }
        if let n = Int(trimmed), isExcludedEpisodeNumber(n) { return true }
        let pattern = #"(?i)^(2160p|1080p|720p|480p|4k|uhd|x264|x265|h\.?264|h\.?265|hevc|avc|10bit|8bit|hi10p?|flac|aac|ac3|dts|atmos|truehd|web[\s._-]?dl|webrip|bdrip|remux|blu[\s._-]?ray|hdr10\+?|hdr|dv|dovi|chs|cht|gb|big5|jpsc|jptc|sc|tc|eng|jpn|sub|raw|mp4|mkv|60fps|hq|imax|end|fin|complete|batch|合集|全集|简日|繁日|简繁|内封|内嵌|外挂|双语)$"#
        return firstMatch(pattern: pattern, in: trimmed) != nil
    }

    private static func extractSeasonFromFolder(_ folder: String) -> Int? {
        MediaSeriesGrouping.extractSeasonHint(from: folder)
    }

    private static func extractYear(from text: String) -> Int? {
        let matches = allMatches(pattern: #"(?:^|[\s._\-\(\[（【])((?:19|20)\d{2})(?:$|[\s._\-\)\]）】])"#, in: text)
        for m in matches.reversed() {
            if let year = Int(m.groups[0]), (1920...2030).contains(year) {
                return year
            }
        }
        return nil
    }

    private static func extractQualityTags(from text: String) -> [String] {
        var tags: [String] = []
        for matcher in qualityMatchers {
            if firstMatch(pattern: matcher.pattern, in: text) != nil {
                // Avoid redundant "DTS" pill when "全景声" already captured DTS-HD / Atmos / TrueHD
                if matcher.label == "DTS", tags.contains("全景声") {
                    continue
                }
                if !tags.contains(matcher.label) {
                    tags.append(matcher.label)
                }
            }
        }
        return Array(tags.prefix(5))
    }

    // MARK: - Title Cleaning (including Bilingual CJK + English)

    private static func cleanRawTitle(_ raw: String) -> String {
        var text = raw

        // Remove bracketed release group / tech tags like [SubGroup], 【字幕组】
        text = replacing(pattern: #"\[[^\]]*\]|【[^】]*】"#, in: text, with: " ")

        // Strip everything from technical specs onward
        text = replacing(pattern: noiseCutPattern, in: text, with: "")

        // Strip trailing year e.g. (2024) or .2024
        text = replacing(pattern: #"[\(\[（]?\b(19|20)\d{2}\b[\)\]）]?.*$"#, in: text, with: "")

        // Replace dots/underscores with spaces while preserving clean word spacing
        text = text.replacingOccurrences(of: ".", with: " ")
        text = text.replacingOccurrences(of: "_", with: " ")
        text = replacing(pattern: #"\s*-\s*$"#, in: text, with: "")
        text = replacing(pattern: #"\s{2,}"#, in: text, with: " ")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-._()（）")))

        // Resolve bilingual CJK + English titles cleanly (e.g. "流浪地球2 The Wandering Earth II" -> "流浪地球2")
        text = resolveBilingualTitle(text)

        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-._()（）")))
    }

    private static func resolveBilingualTitle(_ title: String) -> String {
        // Case 1: CJK primary title followed by an English subtitle/alias (2+ words or 5+ ASCII letters)
        // e.g. "流浪地球2 The Wandering Earth II" -> "流浪地球2"
        if let match = firstMatch(
            pattern: #"^([\s\S]*[\u{4e00}-\u{9fa5}][\u{4e00}-\u{9fa5}0-9A-Za-z·:：\s]*?)\s+([A-Za-z][A-Za-z0-9\s:,'&\-]*)$"#,
            in: title
        ), match.groups.count >= 2 {
            let cjkPart = match.groups[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let engPart = match.groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let engWords = engPart.split(whereSeparator: \.isWhitespace)
            let engLetterCount = engPart.unicodeScalars.filter { CharacterSet.letters.contains($0) && $0.isASCII }.count
            let cjkCount = cjkPart.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count

            // Only split if left clearly has a CJK title and right looks like a full English alias (not "S02" / "M26" / "II")
            let isRomanOrSeasonOnly = firstMatch(pattern: #"(?i)^(?:season\s*\d+|s\d+|part\s*\d+|pt\.?\s*\d+|vol\.?\s*\d+|m\d+|i|ii|iii|iv|v|vi|vii|viii|ix|x)$"#, in: engPart) != nil
            if cjkCount >= 2 && !isRomanOrSeasonOnly && (engWords.count >= 2 || engLetterCount >= 5) {
                return cjkPart
            }
        }

        // Case 2: English title followed by CJK alias (ignoring release-note tags like 中英双字 / 国语)
        // e.g. "The Wandering Earth II 流浪地球2" -> "流浪地球2"
        if let match = firstMatch(
            pattern: #"^([A-Za-z][A-Za-z0-9\s:,'&\-]+?)\s+([\u{4e00}-\u{9fa5}][\u{4e00}-\u{9fa5}0-9·:：\s]*)$"#,
            in: title
        ), match.groups.count >= 2 {
            let cjkPart = match.groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let cjkCount = cjkPart.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
            if cjkCount >= 2 && !cjkReleaseNoiseTokens.contains(cjkPart) {
                return cjkPart
            }
        }

        return title
    }

    private static func hasCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func isGenericFolder(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let generics: Set<String> = [
            "", "/", "movies", "movie", "films", "tv", "tv shows", "series",
            "video", "videos", "media", "download", "downloads", "anime",
            "电影", "剧集", "电视剧", "动漫", "影视", "综艺"
        ]
        return generics.contains(lower)
    }

    // MARK: - Regex Helpers

    private struct RegexResult {
        let range: Range<String.Index>
        let groups: [String]
    }

    private static func firstMatch(pattern: String, in text: String) -> RegexResult? {
        allMatches(pattern: pattern, in: text).first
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

    private static func replacing(pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let nsRange = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: template)
    }
}
