import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    var onOpenSources: () -> Void

    @State private var heroIndex = 0

    private var featuredItems: [MediaItem] {
        Array(store.recentlyAdded.prefix(5))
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
        .background(CineTheme.bgPrimary.ignoresSafeArea())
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
        .frame(height: 360)
        .padding(.top, 8)
    }

    private func heroCard(for item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtworkImage(
                urlString: item.backdropURL ?? item.posterURL,
                fallbackIcon: "sparkles.tv"
            )
            .frame(maxWidth: .infinity, maxHeight: 360)

            LinearGradient(
                colors: [
                    .clear,
                    CineTheme.bgPrimary.opacity(0.45),
                    CineTheme.bgPrimary.opacity(0.95)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [CineTheme.bgPrimary.opacity(0.85), .clear],
                startPoint: .leading,
                endPoint: .center
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(item.type.displayName)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(CineTheme.accent, in: Capsule())

                    if let year = item.year {
                        Text("\(year)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }

                    if let rating = item.formattedRating {
                        Label(rating, systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CineTheme.gold)
                    }

                    ForEach(item.qualityTags.prefix(2), id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.15), in: Capsule())
                    }
                }

                Text(item.title)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(item.overview)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(2)
                    .frame(maxWidth: 620, alignment: .leading)

                HStack(spacing: 12) {
                    Button {
                        Task { await store.play(item: item) }
                    } label: {
                        Label("立即播放", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 11)
                            .background(.white, in: Capsule())
                            .foregroundStyle(.black)
                    }

                    NavigationLink(value: item) {
                        Label("查看详情", systemImage: "info.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(.white.opacity(0.16), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .padding(.top, 4)
            }
            .padding(28)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        )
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
                                progress: store.progressMap[item.id]
                            )
                            .frame(width: 162)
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
                        .background(CineTheme.accent, in: Capsule())
                        .foregroundStyle(.white)
                }

                Button {
                    store.loadDemoCatalog()
                } label: {
                    Label("加载演示海报墙", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 120)
    }
}
