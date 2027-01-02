import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    var onOpenSources: () -> Void
    var onOpenSearch: (() -> Void)? = nil

    @State private var heroIndex = 0
    @State private var isViewVisible = false
    @State private var isUserDraggingHero = false
    @State private var lastHeroManualTouch: Date = .distantPast
    @State private var selectedGenreFilter: String? = nil
    @State private var matchingItem: MediaItem?

    private let heroTimer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    private var featuredItems: [MediaItem] {
        Array(store.recentlyAdded.prefix(6))
    }

    private var currentHeroArtworkURL: String? {
        guard !featuredItems.isEmpty else { return nil }
        let safeIndex = min(max(heroIndex, 0), featuredItems.count - 1)
        return featuredItems[safeIndex].backdropURL ?? featuredItems[safeIndex].posterURL
    }

    private var topGenres: [String] {
        var counts: [String: Int] = [:]
        for item in store.displayItems {
            for g in item.genres {
                counts[g, default: 0] += 1
            }
        }
        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
            .prefix(12)
            .map(\.key)
    }

    private var baseFilteredDisplayItems: [MediaItem] {
        guard let genre = selectedGenreFilter else { return store.displayItems }
        return store.displayItems.filter { $0.genres.contains(genre) }
    }

    private var filteredRecentlyAdded: [MediaItem] {
        baseFilteredDisplayItems.sorted { $0.addedAt > $1.addedAt }
    }

    private var topRatedItems: [MediaItem] {
        baseFilteredDisplayItems
            .filter { ($0.rating ?? 0) >= 8.0 }
            .sorted { lhs, rhs in
                let lr = lhs.rating ?? 0
                let rr = rhs.rating ?? 0
                if lr != rr { return lr > rr }
                return lhs.addedAt > rhs.addedAt
            }
    }

    private var uhdHDRItems: [MediaItem] {
        baseFilteredDisplayItems
            .filter { Self.hasUHDOrHDRTag($0) }
            .sorted { $0.addedAt > $1.addedAt }
    }

    private var filteredMovies: [MediaItem] {
        baseFilteredDisplayItems
            .filter { $0.type == .movie }
            .sorted { $0.addedAt > $1.addedAt }
    }

    private var filteredTVShows: [MediaItem] {
        baseFilteredDisplayItems
            .filter { $0.type == .tvShow }
            .sorted { $0.addedAt > $1.addedAt }
    }

    private static func hasUHDOrHDRTag(_ item: MediaItem) -> Bool {
        let matches: ([String]) -> Bool = { tags in
            tags.contains { tag in
                let upper = tag.uppercased()
                return upper == "4K" || upper.contains("HDR") || upper.contains("DOLBY VISION")
            }
        }
        if matches(item.qualityTags) { return true }
        if let installments = item.seriesInstallments {
            return installments.contains { matches($0.qualityTags) }
        }
        return false
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ScanningBannerView()

                if store.items.isEmpty {
                    emptyWelcomeView
                } else {
                    if !featuredItems.isEmpty {
                        heroCarousel
                    }

                    if !topGenres.isEmpty {
                        genreQuickFilterBar
                    }

                    if selectedGenreFilter == nil && !store.continueWatching.isEmpty {
                        continueWatchingShelf
                    }

                    if let genre = selectedGenreFilter {
                        selectedGenreBanner(genre: genre, matchedItems: baseFilteredDisplayItems)
                    }

                    if !filteredRecentlyAdded.isEmpty {
                        posterShelf(
                            title: selectedGenreFilter == nil ? "最近添加" : "最近添加 · \(selectedGenreFilter!)",
                            items: Array(filteredRecentlyAdded.prefix(16))
                        )
                    }

                    if !topRatedItems.isEmpty {
                        posterShelf(
                            title: "高分佳作",
                            subtitle: "TMDB 8.0+",
                            items: Array(topRatedItems.prefix(16))
                        )
                    }

                    if !uhdHDRItems.isEmpty {
                        posterShelf(
                            title: "4K / HDR 臻彩专区",
                            subtitle: "杜比视界 · 原盘超清",
                            items: Array(uhdHDRItems.prefix(16))
                        )
                    }

                    if !filteredMovies.isEmpty {
                        posterShelf(title: "精选电影", items: Array(filteredMovies.prefix(16)))
                    }

                    if !filteredTVShows.isEmpty {
                        posterShelf(title: "热门剧集", items: Array(filteredTVShows.prefix(16)))
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .background(CineLiquidBackground(artworkURL: currentHeroArtworkURL))
        .navigationTitle("首页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let onOpenSearch {
                    Button {
                        onOpenSearch()
                    } label: {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
                }

                Button {
                    Task { await store.scanAllSources() }
                } label: {
                    Label("刷新海报墙", systemImage: "arrow.clockwise")
                }
                .disabled(store.isScanning)

                Button {
                    onOpenSources()
                } label: {
                    Label("添加片源", systemImage: "plus.circle.fill")
                }
            }
        }
        .navigationDestination(for: MediaItem.self) { item in
            MediaDetailView(item: item)
        }
        .sheet(item: $matchingItem) { target in
            TMDBMatchSheet(item: target)
                .environmentObject(store)
        }
        .onAppear {
            isViewVisible = true
            if heroIndex >= featuredItems.count {
                heroIndex = 0
            }
        }
        .onDisappear {
            isViewVisible = false
            isUserDraggingHero = false
        }
        .onChange(of: featuredItems.count) { _, newCount in
            if newCount == 0 {
                heroIndex = 0
            } else if heroIndex >= newCount {
                heroIndex = 0
            }
        }
        .onReceive(heroTimer) { _ in
            guard isViewVisible,
                  !isUserDraggingHero,
                  featuredItems.count > 1,
                  Date().timeIntervalSince(lastHeroManualTouch) >= 4.5 else {
                return
            }
            withAnimation(.easeInOut(duration: 0.55)) {
                heroIndex = (heroIndex + 1) % featuredItems.count
            }
        }
    }

    // MARK: - Hero Banner

    private var heroCarousel: some View {
        TabView(selection: $heroIndex) {
            ForEach(Array(featuredItems.enumerated()), id: \.element.id) { index, item in
                heroCard(for: item)
                    .tag(index)
                    .padding(.horizontal, 20)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 390)
        .padding(.top, 8)
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { _ in
                    isUserDraggingHero = true
                    lastHeroManualTouch = Date()
                }
                .onEnded { _ in
                    isUserDraggingHero = false
                    lastHeroManualTouch = Date()
                }
        )
    }

    private func heroCard(for item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtworkImage(
                urlString: item.backdropURL ?? item.posterURL,
                fallbackIcon: "sparkles.tv",
                maxPixelSize: 1400
            )
            .frame(maxWidth: .infinity, maxHeight: 390)

            LinearGradient(
                colors: [
                    .clear,
                    CineTheme.bgPrimary.opacity(0.32),
                    CineTheme.bgPrimary.opacity(0.88)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [CineTheme.bgPrimary.opacity(0.72), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    if item.isMovieSeries {
                        Label("电影合集 · 共 \(item.installmentCount) 部", systemImage: "square.stack.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: false)
                    } else if item.type == .tvShow && item.seasonNumbers.count > 1 {
                        Label("剧集 · 共 \(item.seasonNumbers.count) 季", systemImage: "tv.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accentViolet, interactive: false)
                    } else {
                        Text(item.type.displayName)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: false)
                    }

                    if let span = item.yearSpanText {
                        Text(span)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }

                    if let rating = item.formattedRating {
                        Label(rating, systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CineTheme.gold)
                    }

                    ForEach(item.qualityTags.prefix(2), id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
                    }
                }

                Text(item.title)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(item.overview)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
                    .frame(maxWidth: 600, alignment: .leading)

                HStack(spacing: 12) {
                    Button {
                        Task { await store.play(item: item) }
                    } label: {
                        Label(item.isMovieSeries ? "播放系列" : "立即播放", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 11)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                    }

                    NavigationLink(value: item) {
                        Label(item.isMovieSeries ? "查看全部 \(item.installmentCount) 部" : "查看详情", systemImage: "info.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                }
                .padding(.top, 2)
            }
            .padding(22)
            .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1.1)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 12)
    }

    // MARK: - Genre Quick-Filter Row

    private var genreQuickFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        selectedGenreFilter = nil
                    }
                } label: {
                    Label("全部类型", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8.5)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: selectedGenreFilter == nil, tint: CineTheme.accent, interactive: true)
                }
                .buttonStyle(.plain)

                ForEach(topGenres, id: \.self) { genre in
                    let isSelected = (selectedGenreFilter == genre)
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            selectedGenreFilter = isSelected ? nil : genre
                        }
                    } label: {
                        Text(genre)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8.5)
                            .foregroundStyle(.white)
                            .liquidGlassPill(prominent: isSelected, tint: CineTheme.accent, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func selectedGenreBanner(genre: String, matchedItems: [MediaItem]) -> some View {
        HStack(spacing: 12) {
            Label("当前筛选：\(genre)（共 \(matchedItems.count) 项）", systemImage: "line.3.horizontal.decrease.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            Spacer()

            NavigationLink {
                MediaGridView(
                    title: genre,
                    items: store.displayItems,
                    initialGenre: genre,
                    registersNavigationDestination: false
                )
            } label: {
                HStack(spacing: 4) {
                    Text("网格查看全部")
                    Image(systemName: "chevron.right")
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .foregroundStyle(.white)
                .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedGenreFilter = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(.white.opacity(0.85))
                    .liquidGlassCircle(interactive: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassCard(cornerRadius: 18, tint: CineTheme.accent, tintOpacity: 0.10)
        .padding(.horizontal, 20)
    }

    // MARK: - Shelves

    private var continueWatchingShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("继续观看")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(store.continueWatching, id: \.progress.mediaKey) { entry in
                        Button {
                            Task { await store.play(item: entry.item, episode: entry.episode) }
                        } label: {
                            ContinueWatchingCardView(
                                item: entry.item,
                                episode: entry.episode,
                                progress: entry.progress
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            NavigationLink(value: store.resolvedItem(for: entry.item)) {
                                Label("查看详情", systemImage: "info.circle")
                            }

                            Button {
                                if let ep = entry.episode {
                                    store.markEpisodeWatched(ep, in: entry.item, watched: true)
                                } else {
                                    store.markItemWatched(entry.item, watched: true)
                                }
                            } label: {
                                Label("标记已看完", systemImage: "checkmark.circle")
                            }

                            Divider()

                            Button(role: .destructive) {
                                store.removeProgress(forMediaKey: entry.progress.mediaKey)
                            } label: {
                                Label("移除观看记录", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func posterShelf(title: String, subtitle: String? = nil, items: [MediaItem]) -> some View {
        let cardWidth = store.settings.posterDensity.shelfCardWidth

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CineTheme.accentCyan)
                }
                Spacer()
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(items) { item in
                        let watched = store.isItemWatched(item)
                        NavigationLink(value: item) {
                            PosterCardView(
                                item: item,
                                progress: store.displayProgress(for: item),
                                isWatched: watched
                            )
                            .frame(width: cardWidth)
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
                                Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.slash" : "heart")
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
                                Label("从海报墙删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Empty State

    private var emptyWelcomeView: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles.tv.fill")
                .font(.system(size: 56))
                .foregroundStyle(CineTheme.accent)
            Text("欢迎来到 CineHub")
                .font(.title.weight(.bold))
            Text("添加你的 WebDAV（AList / OpenList / NAS）或百度网盘，自动刮削精美的 iPad 海报墙。")
                .font(.subheadline)
                .foregroundStyle(CineTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 14) {
                Button {
                    onOpenSources()
                } label: {
                    Label("添加媒体源", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                }

                Button {
                    store.loadDemoCatalog()
                } label: {
                    Label("加载演示海报墙", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: false, interactive: true)
                }
            }
            .padding(.top, 8)
        }
        .padding(.vertical, 52)
        .padding(.horizontal, 36)
        .liquidGlassCard(cornerRadius: 28, tint: CineTheme.accent, tintOpacity: 0.08)
        .padding(.horizontal, 28)
        .padding(.vertical, 72)
    }
}
