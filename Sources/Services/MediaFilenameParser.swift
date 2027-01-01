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
        (#"(?i)\b(dovi|dolby[\s._-]?vision|\bdv\b)\b"#, "Dolby Vision"),
        (#"(?i)\b(hdr10\+|hdr10|hdr)\b"#, "HDR"),
        (#"(?i)\bremux\b"#, "REMUX"),
        (#"(?i)\b(blu[\s._-]?ray|bdrip|bdremux)\b"#, "BluRay"),
        (#"(?i)\b(web[\s._-]?dl|webrip)\b"#, "WEB-DL"),
        (#"(?i)\b(x265|h\.?265|hevc)\b"#, "HEVC"),
        (#"(?i)\b(atmos|truehd|dts[\s._-]?hd)\b"#, "全景声")
    ]

    private static let noiseCutPattern = #"(?i)\b(2160p|1080p|720p|480p|4k|uhd|hdr10\+?|hdr|dv|dovi|remux|blu[\s._-]?ray|bdrip|web[\s._-]?dl|webrip|hdtv|x264|x265|h\.?264|h\.?265|hevc|avc|10bit|aac|ac3|ddp|dts|truehd|atmos|flac|mp3|chs|cht|gb|big5|subbed|dubbed|proper|repack|extended|uncut|directors?[\s._-]?cut)\b.*"#

    static func parse(filePath: String) -> ParsedMediaInfo {
        let nsPath = filePath as NSString
        let filename = (nsPath.lastPathComponent as NSString).deletingPathExtension
        let parentFolder = ((nsPath.deletingLastPathComponent as NSString).lastPathComponent)
        let grandParentFolder = (((nsPath.deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).lastPathComponent)

        let qualityTags = extractQualityTags(from: filename)

        // 1. Check TV episode patterns
        if let (season, episode, titlePrefix) = extractTVEpisode(from: filename) {
            let folderSeason = extractSeasonFromFolder(parentFolder)
                ?? extractSeasonFromFolder(grandParentFolder)

            let rawCandidateTitle: String
            let cleanedPrefix = cleanRawTitle(titlePrefix)
            if cleanedPrefix.count >= 2 {
                rawCandidateTitle = cleanedPrefix
            } else if folderSeason != nil, !isGenericFolder(grandParentFolder) {
                rawCandidateTitle = cleanRawTitle(grandParentFolder)
            } else if !isGenericFolder(parentFolder) {
                rawCandidateTitle = cleanRawTitle(parentFolder)
            } else {
                rawCandidateTitle = cleanRawTitle(filename)
            }

            let tvSig = MediaSeriesGrouping.extractTVSeriesSignature(title: rawCandidateTitle)
            let titleSeason = tvSig.seasonHint
            let hintedSeason = folderSeason ?? titleSeason
            let resolvedSeason: Int
            if let s = season, s > 1 {
                resolvedSeason = s
            } else if let hint = hintedSeason, hint > 1 {
                resolvedSeason = hint
            } else {
                resolvedSeason = season ?? hintedSeason ?? 1
            }

            let year = extractYear(from: filename)
                ?? extractYear(from: parentFolder)
                ?? extractYear(from: grandParentFolder)

            return ParsedMediaInfo(
                mediaType: .tvShow,
                cleanTitle: tvSig.cleanTitle.isEmpty ? filename : tvSig.cleanTitle,
                year: year,
                seasonNumber: resolvedSeason,
                episodeNumber: episode,
                qualityTags: qualityTags
            )
        }

        // 1b. Pure-number episode files inside a season/series folder (e.g. "01.mp4", "[02].mkv")
        let strippedNumericStem = replacing(pattern: #"\[[^\]]*\]|【[^】]*】"#, in: filename, with: " ")
        let compactStem = replacing(pattern: noiseCutPattern, in: strippedNumericStem, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let epNum = extractPureNumericEpisode(from: compactStem) ?? extractPureNumericEpisode(from: filename),
           !isGenericFolder(parentFolder) {
            let parentSeason = extractSeasonFromFolder(parentFolder)
            let grandSeason = extractSeasonFromFolder(grandParentFolder)
            let rawFolderTitle: String
            if parentSeason != nil, !isGenericFolder(grandParentFolder) {
                rawFolderTitle = cleanRawTitle(grandParentFolder)
            } else {
                rawFolderTitle = cleanRawTitle(parentFolder)
            }
            let tvSig = MediaSeriesGrouping.extractTVSeriesSignature(title: rawFolderTitle)
            let resolvedSeason = parentSeason ?? grandSeason ?? tvSig.seasonHint ?? 1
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
        if title.count < 2, !isGenericFolder(parentFolder) {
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

    // MARK: - Extractors

    private static func extractTVEpisode(from text: String) -> (season: Int?, episode: Int, titlePrefix: String)? {
        // Pattern A: S01E02 / S1E02 / S01.E02
        if let match = firstMatch(pattern: #"(?i)[sS](\d{1,2})[\s._-]*[eE][pP]?(\d{1,4})"#, in: text),
           match.groups.count >= 2,
           let season = Int(match.groups[0]),
           let episode = Int(match.groups[1]) {
            let prefix = String(text[..<match.range.lowerBound])
            return (season, episode, prefix)
        }

        // Pattern B: 1x02
        if let match = firstMatch(pattern: #"(?i)\b(\d{1,2})x(\d{1,3})\b"#, in: text),
           match.groups.count >= 2,
           let season = Int(match.groups[0]),
           let episode = Int(match.groups[1]) {
            let prefix = String(text[..<match.range.lowerBound])
            return (season, episode, prefix)
        }

        // Pattern C: 第05集 / 第5话
        if let match = firstMatch(pattern: #"第\s*(\d{1,4})\s*[集话期]"#, in: text),
           let firstGroup = match.groups.first,
           let episode = Int(firstGroup) {
            let prefix = String(text[..<match.range.lowerBound])
            return (nil, episode, prefix)
        }

        // Pattern D: EP05 / E05 (standalone)
        if let match = firstMatch(pattern: #"(?i)(?:^|[\s._\-\[\(])(?:EP|E)(\d{1,3})(?:$|[\s._\-\]\)])"#, in: text),
           let firstGroup = match.groups.first,
           let episode = Int(firstGroup) {
            let prefix = String(text[..<match.range.lowerBound])
            return (nil, episode, prefix)
        }

        return nil
    }

    private static func extractPureNumericEpisode(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = firstMatch(pattern: #"^[\[\(]?(\d{1,3})(?:[vV]\d)?[\]\)]?$"#, in: trimmed),
              let num = Int(match.groups[0]),
              (1...999).contains(num) else {
            return nil
        }
        // Exclude common resolution labels mistaken as episode numbers
        let excluded: Set<Int> = [240, 360, 480, 720]
        guard !excluded.contains(num) else { return nil }
        return num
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
                if !tags.contains(matcher.label) {
                    tags.append(matcher.label)
                }
            }
        }
        return Array(tags.prefix(4))
    }

    private static func cleanRawTitle(_ raw: String) -> String {
        var text = raw

        // Remove bracketed release group tags like [SubGroup], 【字幕组】
        text = replacing(pattern: #"\[[^\]]*\]|【[^】]*】"#, in: text, with: " ")

        // Strip everything from technical specs onward
        text = replacing(pattern: noiseCutPattern, in: text, with: "")

        // Strip trailing year e.g. (2024) or .2024
        text = replacing(pattern: #"[\(\[（]?\b(19|20)\d{2}\b[\)\]）]?.*$"#, in: text, with: "")

        // Replace dots/underscores with spaces
        text = text.replacingOccurrences(of: ".", with: " ")
        text = text.replacingOccurrences(of: "_", with: " ")
        text = replacing(pattern: #"\s*-\s*$"#, in: text, with: "")
        text = replacing(pattern: #"\s{2,}"#, in: text, with: " ")

        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-._()（）")))
    }

    private static func isGenericFolder(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let generics: Set<String> = [
            "", "/", "movies", "movie", "films", "tv", "tv shows", "series",
            "video", "videos", "media", "download", "downloads", "电影", "剧集", "电视剧", "动漫", "影视"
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
