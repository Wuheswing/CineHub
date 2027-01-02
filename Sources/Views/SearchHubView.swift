import SwiftUI

enum SearchHubScope: String, CaseIterable, Identifiable {
    case all = "全部"
    case movies = "电影"
    case tvShows = "剧集"
    case uhdHDR = "4K·HDR"
    case unwatched = "未看"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "sparkles"
        case .movies: return "film"
        case .tvShows: return "tv"
        case .uhdHDR: return "4k.tv"
        case .unwatched: return "eye.slash"
        }
    }
}

struct SearchHubView: View {
    @EnvironmentObject private var store: LibraryStore

    let initialQuery: String
    @State private var query: String
    @State private var selectedScope: SearchHubScope = .all
    @State private var matchingItem: MediaItem?
    @FocusState private var isOmniboxFocused: Bool

    init(initialQuery: String = "") {
        self.initialQuery = initialQuery
        _query = State(initialValue: initialQuery)
    }

    private var gridColumns: [GridItem] {
        let density = store.settings.posterDensity
        return [
            GridItem(.adaptive(minimum: density.minColumnWidth, maximum: density.maxColumnWidth), spacing: 20)
        ]
    }

    private var popularQuickTags: [String] {
        var counts: [String: Int] = [:]
        for item in store.displayItems {
            for genre in item.genres {
                counts[genre, default: 0] += 2
            }
            for tag in item.qualityTags where tag != "演示" && tag != "剧集演示" {
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
            .prefix(14)
            .map(\.key)
    }

    private var filteredResults: [MediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        return store.displayItems.filter { item in
            switch selectedScope {
            case .all:
                break
            case .movies:
                guard item.type == .movie else { return false }
            case .tvShows:
                guard item.type == .tvShow else { return false }
            case .uhdHDR:
                guard Self.isUHDOrHDR(item) else { return false }
            case .unwatched:
                guard !store.isItemWatched(item) else { return false }
            }

            guard !tokens.isEmpty else { return true }
            return tokens.allSatisfy { token in
                Self.matchesToken(token, in: item)
            }
        }
        .sorted { lhs, rhs in
            if !tokens.isEmpty {
                let lhsExact = lhs.title.localizedCaseInsensitiveContains(trimmed)
                let rhsExact = rhs.title.localizedCaseInsensitiveContains(trimmed)
                if lhsExact != rhsExact { return lhsExact }
            }
            return lhs.addedAt > rhs.addedAt
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScanningBannerView()

                omniboxCard

                categoryPillsBar

                if !popularQuickTags.isEmpty {
                    quickTagsSection
                }

                resultsSection
            }
            .padding(.top, 12)
            .padding(.bottom, 44)
        }
        .background(CineLiquidBackground())
        .navigationTitle("全局搜索")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: MediaItem.self) { item in
            MediaDetailView(item: item)
        }
        .sheet(item: $matchingItem) { target in
            TMDBMatchSheet(item: target)
                .environmentObject(store)
        }
        .onAppear {
            if initialQuery.isEmpty && query.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    isOmniboxFocused = true
                }
            }
        }
    }

    // MARK: - Omnibox

    private var omniboxCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.title3.weight(.semibold))
                .foregroundStyle(CineTheme.accentCyan)

            TextField("搜索片名、原名、导演、演员、类型、画质或剧情简介...", text: $query)
                .font(.body)
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isOmniboxFocused)
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.62))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .liquidGlassCard(cornerRadius: 20, tint: CineTheme.accent, tintOpacity: 0.10)
        .padding(.horizontal, 20)
    }

    // MARK: - Category Scope Pills

    private var categoryPillsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(SearchHubScope.allCases) { scope in
                    let isSelected = (selectedScope == scope)
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            selectedScope = scope
                        }
                    } label: {
                        Label(scope.rawValue, systemImage: scope.icon)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: isSelected, tint: CineTheme.accent, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Popular Quick-Tag Chips

    private var quickTagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("热门类型与画质速选", systemImage: "tag.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CineTheme.textSecondary)
                Spacer()
                if !query.isEmpty || selectedScope != .all {
                    Button("重置筛选") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            query = ""
                            selectedScope = .all
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CineTheme.accentCyan)
                }
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(popularQuickTags, id: \.self) { tag in
                        let isSelected = (query.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(tag) == .orderedSame)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isSelected {
                                    query = ""
                                } else {
                                    query = tag
                                }
                            }
                        } label: {
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .foregroundStyle(.white)
                                .liquidGlassPill(prominent: isSelected, tint: CineTheme.accentViolet, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Results Grid

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "媒体库纵览" : "匹配结果")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("共 \(filteredResults.count) 项")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(CineTheme.accentCyan)
                    .liquidGlassPill(prominent: false, interactive: false)
                Spacer()
            }
            .padding(.horizontal, 20)

            if filteredResults.isEmpty {
                ContentUnavailableView(
                    "未找到匹配影片",
                    systemImage: "magnifyingglass",
                    description: Text("试试换个关键词，或者切换上方分类标签。")
                )
                .padding(.top, 56)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 24) {
                    ForEach(filteredResults) { item in
                        let watched = store.isItemWatched(item)
                        NavigationLink(value: item) {
                            PosterCardView(
                                item: item,
                                progress: store.displayProgress(for: item),
                                isWatched: watched
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                Task { await store.play(item: item) }
                            } label: {
                                Label("立即播放", systemImage: "play.fill")
                            }

                            Button {
                                matchingItem = item
                            } label: {
                                Label("手动匹配 TMDB", systemImage: "wand.and.stars")
                            }

                            Button {
                                store.markItemWatched(item, watched: !watched)
                            } label: {
                                Label(
                                    watched ? "标为未看" : "标记已看",
                                    systemImage: watched ? "arrow.uturn.backward.circle" : "checkmark.circle"
                                )
                            }

                            Button {
                                store.toggleFavorite(for: item.id)
                            } label: {
                                Label(
                                    item.isFavorite ? "取消收藏" : "收藏",
                                    systemImage: item.isFavorite ? "heart.slash" : "heart"
                                )
                            }

                            Button {
                                Task { await store.refreshMetadata(for: item) }
                            } label: {
                                Label("刷新元数据", systemImage: "arrow.clockwise")
                            }

                            Divider()

                            Button(role: .destructive) {
                                store.removeItem(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Search Predicates

    private static func isUHDOrHDR(_ item: MediaItem) -> Bool {
        let checkTags: ([String]) -> Bool = { tags in
            tags.contains { tag in
                let upper = tag.uppercased()
                return upper == "4K" || upper.contains("HDR") || upper.contains("DOLBY VISION")
            }
        }
        if checkTags(item.qualityTags) { return true }
        if let installments = item.seriesInstallments {
            return installments.contains { checkTags($0.qualityTags) }
        }
        return false
    }

    private static func matchesToken(_ token: String, in item: MediaItem) -> Bool {
        if matchesSingleItem(token, item: item) {
            return true
        }
        if let installments = item.seriesInstallments {
            return installments.contains { matchesSingleItem(token, item: $0) }
        }
        return false
    }

    private static func matchesSingleItem(_ token: String, item: MediaItem) -> Bool {
        if item.title.lowercased().contains(token) { return true }
        if let orig = item.originalTitle?.lowercased(), orig.contains(token) { return true }
        if let dir = item.director?.lowercased(), dir.contains(token) { return true }
        if item.cast.contains(where: { $0.lowercased().contains(token) }) { return true }
        if item.genres.contains(where: { $0.lowercased().contains(token) }) { return true }
        if item.qualityTags.contains(where: { $0.lowercased().contains(token) }) { return true }
        if item.overview.lowercased().contains(token) { return true }
        if let year = item.year, "\(year)".contains(token) { return true }
        return false
    }
}
