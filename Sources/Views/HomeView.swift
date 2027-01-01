import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    var onOpenSources: () -> Void

    @State private var heroIndex = 0

    private var featuredItems: [MediaItem] {
        Array(store.recentlyAdded.prefix(5))
    }

    private var currentHeroArtworkURL: String? {
        guard !featuredItems.isEmpty else { return nil }
        let safeIndex = min(max(heroIndex, 0), featuredItems.count - 1)
        return featuredItems[safeIndex].backdropURL ?? featuredItems[safeIndex].posterURL
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ScanningBannerView()

                if store.items.isEmpty {
                    emptyWelcomeView
                } else {
                    if !featuredItems.isEmpty {
                        heroCarousel
                    }

                    if !store.continueWatching.isEmpty {
                        continueWatchingShelf
                    }

                    if !store.recentlyAdded.isEmpty {
                        posterShelf(title: "最近添加", items: Array(store.recentlyAdded.prefix(14)))
                    }

                    if !store.movies.isEmpty {
                        posterShelf(title: "精选电影", items: Array(store.movies.prefix(14)))
                    }

                    if !store.tvShows.isEmpty {
                        posterShelf(title: "热门剧集", items: Array(store.tvShows.prefix(14)))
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
    }

    private func heroCard(for item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtworkImage(
                urlString: item.backdropURL ?? item.posterURL,
                fallbackIcon: "sparkles.tv"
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
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func posterShelf(title: String, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(items) { item in
                        NavigationLink(value: item) {
                            PosterCardView(
                                item: item,
                                progress: store.displayProgress(for: item)
                            )
                            .frame(width: 164)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                Task { await store.play(item: item) }
                            } label: {
                                Label("立即播放", systemImage: "play.fill")
                            }
                            Button {
                                store.toggleFavorite(for: item.id)
                            } label: {
                                Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.slash" : "heart")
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
