import SwiftUI
import UIKit

enum EpisodeDisplayMode: String, CaseIterable, Identifiable {
    case horizontalStillList = "横向剧照列表"
    case compactNumberGrid = "紧凑数字选集"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .horizontalStillList: return "rectangle.grid.1x2.fill"
        case .compactNumberGrid: return "square.grid.3x3.fill"
        }
    }
}

struct MediaDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    @State private var selectedSeason: Int = 1
    @State private var episodeDisplayMode: EpisodeDisplayMode = .horizontalStillList
    @State private var episodeAscending: Bool = true
    @State private var matchingTargetItem: MediaItem?
    @State private var isRefreshingMetadata = false
    @State private var isLaunchingExternal = false

    private static let externalPlayers: [(name: String, scheme: String, icon: String)] = [
        ("Infuse", "infuse", "play.tv.fill"),
        ("VLC", "vlc", "cone.fill"),
        ("nPlayer", "nplayer", "play.circle.fill"),
        ("SenPlayer", "senplayer", "sparkles.tv.fill"),
        ("Fileball", "fileball", "externaldrive.fill")
    ]

    private var currentItem: MediaItem {
        store.resolvedItem(for: item)
    }

    private var isCurrentWatched: Bool {
        store.isItemWatched(currentItem)
    }

    private var sourceName: String {
        store.sources.first(where: { $0.id == currentItem.sourceID })?.name ?? "未知片源"
    }

    private var activeProgress: PlaybackProgress? {
        store.displayProgress(for: currentItem)
    }

    private var playButtonLabel: String {
        if currentItem.isMovieSeries, let nextMovie = store.nextInstallmentToPlay(for: currentItem) {
            if let prog = store.progressMap[nextMovie.id], prog.positionSeconds > 10, !prog.isCompleted {
                return "继续播放 · \(nextMovie.title)"
            }
            return "播放 \(nextMovie.title)"
        }
        if currentItem.type == .tvShow, let ep = store.nextEpisodeToPlay(for: currentItem) {
            if let prog = store.progressMap[ep.id], prog.positionSeconds > 10, !prog.isCompleted {
                return "继续播放 \(ep.shortCode) (\(formatTime(prog.positionSeconds)))"
            }
            return "播放 \(ep.shortCode)"
        }
        if let prog = activeProgress, prog.positionSeconds > 10, !prog.isCompleted {
            return "继续播放 (\(formatTime(prog.positionSeconds)))"
        }
        return "立即播放"
    }

    private var effectiveSelectedSeason: Int {
        if currentItem.seasonNumbers.contains(selectedSeason) {
            return selectedSeason
        }
        if let nonZeroFirst = currentItem.seasonNumbers.first(where: { $0 > 0 }) {
            return nonZeroFirst
        }
        return currentItem.seasonNumbers.first ?? 1
    }

    private var tvWatchedEpisodeCount: Int {
        currentItem.episodes.filter { store.progressMap[$0.id]?.isCompleted == true }.count
    }

    private var displayedSeasonEpisodes: [EpisodeItem] {
        let base = currentItem.episodes(forSeason: effectiveSelectedSeason)
        return episodeAscending ? base : Array(base.reversed())
    }

    private func seasonDisplayTitle(_ season: Int) -> String {
        season == 0 ? "特别篇" : "第 \(season) 季"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                backdropHero

                VStack(alignment: .leading, spacing: 22) {
                    overviewAndCastCard

                    if currentItem.isMovieSeries, let installments = currentItem.seriesInstallments {
                        movieSeriesSection(installments: installments)
                    }

                    if currentItem.type == .tvShow {
                        episodesSection
                    }

                    fileInfoSection
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 56)
            }
        }
        .background(CineLiquidBackground(artworkURL: currentItem.backdropURL ?? currentItem.posterURL))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $matchingTargetItem) { target in
            TMDBMatchSheet(item: target)
                .environmentObject(store)
        }
        .onAppear {
            if let firstNonZero = currentItem.seasonNumbers.first(where: { $0 > 0 }) {
                selectedSeason = firstNonZero
            } else if let firstSeason = currentItem.seasonNumbers.first {
                selectedSeason = firstSeason
            }
        }
    }

    // MARK: - Backdrop Hero

    private var backdropHero: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtworkImage(
                urlString: currentItem.backdropURL ?? currentItem.posterURL,
                fallbackIcon: currentItem.isMovieSeries ? "square.stack.fill" : "film",
                maxPixelSize: 1400
            )
            .frame(maxWidth: .infinity)
            .frame(height: 410)

            LinearGradient(
                colors: [.clear, CineTheme.bgPrimary.opacity(0.45), CineTheme.bgPrimary.opacity(0.94)],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 24) {
                RemoteArtworkImage(
                    urlString: currentItem.posterURL ?? currentItem.backdropURL,
                    fallbackIcon: currentItem.isMovieSeries ? "square.stack.fill" : (currentItem.type == .tvShow ? "tv" : "film"),
                    titleOverlay: currentItem.title
                )
                .frame(width: 156, height: 234)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1.1)
                )
                .shadow(color: .black.opacity(0.55), radius: 20, y: 10)

                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 10) {
                        Text(currentItem.title)
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        if currentItem.isManualMatch {
                            Label("手动匹配", systemImage: "checkmark.seal.fill")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(CineTheme.accent.opacity(0.28), in: Capsule())
                                .foregroundStyle(CineTheme.accentCyan)
                        }
                    }

                    if let original = currentItem.originalTitle, !original.isEmpty, original != currentItem.title {
                        Text(original)
                            .font(.subheadline)
                            .foregroundStyle(CineTheme.textSecondary)
                    }

                    HStack(spacing: 12) {
                        if let rating = currentItem.formattedRating {
                            Label(rating, systemImage: "star.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(CineTheme.gold)
                        }
                        if let span = currentItem.yearSpanText {
                            Text(span)
                        }
                        if let runtime = currentItem.formattedRuntime {
                            Text(runtime)
                        }
                        if currentItem.isMovieSeries {
                            Text("共 \(currentItem.installmentCount) 部影片")
                                .foregroundStyle(CineTheme.accentCyan)
                        } else if currentItem.type == .tvShow {
                            Text("共 \(currentItem.seasonNumbers.count) 季 · \(currentItem.episodes.count) 集")
                                .foregroundStyle(CineTheme.accentCyan)
                            Text("已看 \(tvWatchedEpisodeCount) / \(currentItem.episodes.count) 集")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(.white.opacity(0.12), in: Capsule())
                                .foregroundStyle(tvWatchedEpisodeCount == currentItem.episodes.count && !currentItem.episodes.isEmpty ? .green : .white)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))

                    // Quality Tags & Clickable Genre Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(currentItem.qualityTags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .foregroundStyle(.white)
                                    .liquidGlassPill(prominent: false, interactive: false)
                            }
                            ForEach(currentItem.genres, id: \.self) { genre in
                                NavigationLink {
                                    MediaGridView(
                                        title: "类型：\(genre)",
                                        items: store.displayItems,
                                        initialGenre: genre,
                                        registersNavigationDestination: false
                                    )
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(genre)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 8, weight: .bold))
                                            .opacity(0.75)
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.75))
                                    .foregroundStyle(.white.opacity(0.95))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Liquid Glass Action Buttons
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 11) {
                            Button {
                                Task { await store.play(item: currentItem) }
                            } label: {
                                Label(playButtonLabel, systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 12)
                                    .foregroundStyle(.white)
                                    .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                            }

                            Button {
                                store.markItemWatched(currentItem, watched: !isCurrentWatched)
                            } label: {
                                Label(
                                    isCurrentWatched ? "已看" : "标记已看",
                                    systemImage: isCurrentWatched ? "checkmark.circle.fill" : "checkmark.circle"
                                )
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .foregroundStyle(isCurrentWatched ? .green : .white)
                                .liquidGlassPill(prominent: false, interactive: true)
                            }

                            Button {
                                store.toggleFavorite(for: currentItem.id)
                            } label: {
                                Label(
                                    currentItem.isFavorite ? "已收藏" : "收藏",
                                    systemImage: currentItem.isFavorite ? "heart.fill" : "heart"
                                )
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .foregroundStyle(currentItem.isFavorite ? .pink : .white)
                                .liquidGlassPill(prominent: false, interactive: true)
                            }

                            Button {
                                matchingTargetItem = currentItem
                            } label: {
                                Label("手动匹配 TMDB", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .foregroundStyle(.white)
                                    .liquidGlassPill(prominent: false, interactive: true)
                            }

                            externalPlayerQuickMenu

                            moreActionsMenu
                        }
                        .padding(.vertical, 2)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)
        }
    }

    private var externalPlayerQuickMenu: some View {
        Menu {
            Section("调用外部播放器打开") {
                ForEach(Self.externalPlayers, id: \.scheme) { player in
                    Button {
                        launchExternalPlayer(scheme: player.scheme, for: currentItem, episode: nil)
                    } label: {
                        Label("使用 \(player.name) 播放", systemImage: player.icon)
                    }
                }
            }
            Button {
                copyResolvedStreamLink(for: currentItem, episode: nil)
            } label: {
                Label("复制直链播放地址", systemImage: "doc.on.doc")
            }
        } label: {
            Group {
                if isLaunchingExternal {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Label("外部播放器", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .liquidGlassPill(prominent: false, interactive: true)
        }
    }

    private var moreActionsMenu: some View {
        Menu {
            Button {
                matchingTargetItem = currentItem
            } label: {
                Label("手动匹配 TMDB", systemImage: "wand.and.stars")
            }

            Button {
                Task {
                    isRefreshingMetadata = true
                    await store.refreshMetadata(for: currentItem)
                    isRefreshingMetadata = false
                }
            } label: {
                Label("刷新元数据", systemImage: "arrow.clockwise")
            }

            Button {
                store.markItemWatched(currentItem, watched: !isCurrentWatched)
            } label: {
                Label(
                    isCurrentWatched ? "标为未看" : "标记已看",
                    systemImage: isCurrentWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
                )
            }

            Divider()

            Button(role: .destructive) {
                store.removeItem(currentItem)
                dismiss()
            } label: {
                Label(
                    currentItem.isMovieSeries ? "移除整套系列合集" : "从海报墙移除",
                    systemImage: "trash"
                )
            }
        } label: {
            Group {
                if isRefreshingMetadata {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                }
            }
            .frame(width: 42, height: 42)
            .foregroundStyle(.white)
            .liquidGlassCircle(interactive: true)
        }
    }

    // MARK: - Overview, Director & Clickable Cast Card

    private var overviewAndCastCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let tagline = currentItem.tagline, !tagline.isEmpty {
                Text("「\(tagline)」")
                    .font(.subheadline.italic())
                    .foregroundStyle(CineTheme.accentCyan)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("剧情简介")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(currentItem.overview)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineSpacing(5)
            }

            if (currentItem.director != nil && !(currentItem.director?.isEmpty ?? true)) || !currentItem.cast.isEmpty {
                Divider()
                    .overlay(.white.opacity(0.12))

                VStack(alignment: .leading, spacing: 12) {
                    if let director = currentItem.director, !director.isEmpty {
                        HStack(spacing: 10) {
                            Text("导演")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(CineTheme.textSecondary)

                            NavigationLink {
                                MediaGridView(
                                    title: "导演：\(director)",
                                    items: store.displayItems,
                                    personFilter: director,
                                    registersNavigationDestination: false
                                )
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "megaphone.fill")
                                        .font(.caption)
                                        .foregroundStyle(CineTheme.gold)
                                    Text(director)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !currentItem.cast.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("演职员")
                                .font(.headline)
                                .foregroundStyle(.white)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(currentItem.cast, id: \.self) { person in
                                        NavigationLink {
                                            MediaGridView(
                                                title: person,
                                                items: store.displayItems,
                                                personFilter: person,
                                                registersNavigationDestination: false
                                            )
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "person.circle.fill")
                                                    .foregroundStyle(CineTheme.accentCyan.opacity(0.85))
                                                Text(person)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(.white.opacity(0.94))
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(.white.opacity(0.55))
                                            }
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.75))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 22)
    }

    // MARK: - Movie Series Installments

    private func movieSeriesSection(installments: [MediaItem]) -> some View {
        let watchedCount = installments.filter { store.isItemWatched($0) }.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("系列影片")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("共 \(installments.count) 部 · 已看 \(watchedCount) 部")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(CineTheme.accentCyan)
                    .liquidGlassPill(prominent: false, interactive: false)
                Spacer()
            }

            LazyVStack(spacing: 12) {
                ForEach(Array(installments.enumerated()), id: \.element.id) { index, movie in
                    movieInstallmentRow(index: index + 1, movie: movie)
                }
            }
        }
    }

    private func movieInstallmentRow(index: Int, movie: MediaItem) -> some View {
        let prog = store.progressMap[movie.id]
        let isMovieWatched = store.isItemWatched(movie)

        return HStack(spacing: 16) {
            Button {
                Task { await store.play(item: movie) }
            } label: {
                HStack(spacing: 16) {
                    ZStack(alignment: .topLeading) {
                        RemoteArtworkImage(
                            urlString: movie.posterURL ?? movie.backdropURL ?? currentItem.posterURL,
                            fallbackIcon: "film",
                            titleOverlay: movie.title
                        )
                        .frame(width: 74, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(CineTheme.glassRimGradient, lineWidth: 0.9)
                        )

                        Text("第 \(index) 部")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.7))
                            .foregroundStyle(.white)
                            .padding(5)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(movie.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if isMovieWatched {
                                Label("已看完", systemImage: "checkmark.circle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 10) {
                            if let y = movie.year { Text("\(y)") }
                            if let r = movie.formattedRating {
                                Label(r, systemImage: "star.fill")
                                    .foregroundStyle(CineTheme.gold)
                            }
                            if let rt = movie.formattedRuntime { Text(rt) }
                            if let dir = movie.director, !dir.isEmpty {
                                Text("导演：\(dir)")
                                    .lineLimit(1)
                            }
                            if let size = movie.fileSize, size > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))

                        if !movie.qualityTags.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(movie.qualityTags.prefix(3), id: \.self) { tag in
                                    Text(tag)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(.white.opacity(0.10), in: Capsule())
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                            }
                        }

                        if !movie.overview.isEmpty {
                            Text(movie.overview)
                                .font(.caption)
                                .foregroundStyle(CineTheme.textSecondary)
                                .lineLimit(2)
                        }

                        if let prog, prog.progressRatio > 0.02, !prog.isCompleted {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.18)).frame(height: 4)
                                    Capsule()
                                        .fill(CineTheme.accentFluidGradient)
                                        .frame(width: max(6, geo.size.width * prog.progressRatio), height: 4)
                                }
                            }
                            .frame(height: 4)
                        }
                    }

                    Spacer(minLength: 8)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button {
                    Task { await store.play(item: movie) }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(.white)
                        .liquidGlassCircle(interactive: true)
                }

                Menu {
                    Button {
                        Task { await store.play(item: movie) }
                    } label: {
                        Label("播放该部", systemImage: "play.fill")
                    }

                    Button {
                        matchingTargetItem = movie
                    } label: {
                        Label("手动匹配 TMDB", systemImage: "wand.and.stars")
                    }

                    Button {
                        store.markItemWatched(movie, watched: !isMovieWatched)
                    } label: {
                        Label(
                            isMovieWatched ? "标为未看" : "标记已看",
                            systemImage: isMovieWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
                        )
                    }

                    Button {
                        store.toggleFavorite(for: movie.id)
                    } label: {
                        Label(movie.isFavorite ? "取消收藏该部" : "收藏该部", systemImage: movie.isFavorite ? "heart.slash" : "heart")
                    }

                    Button {
                        Task { await store.refreshMetadata(for: movie) }
                    } label: {
                        Label("刷新该部元数据", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.removeItem(movie)
                    } label: {
                        Label("从海报墙移除该部", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.bold))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(.white.opacity(0.85))
                        .liquidGlassCircle(interactive: true)
                }
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 18)
        .contextMenu {
            Button {
                Task { await store.play(item: movie) }
            } label: {
                Label("播放该部", systemImage: "play.fill")
            }
            Button {
                matchingTargetItem = movie
            } label: {
                Label("手动匹配 TMDB", systemImage: "wand.and.stars")
            }
            Button {
                store.markItemWatched(movie, watched: !isMovieWatched)
            } label: {
                Label(
                    isMovieWatched ? "标为未看" : "标记已看",
                    systemImage: isMovieWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
                )
            }
        }
    }

    // MARK: - Episodes (TV Shows with View Mode Switcher, Season 0, Watched Controls & Sort Order)

    private var episodesSection: some View {
        let seasonEps = currentItem.episodes(forSeason: effectiveSelectedSeason)
        let seasonWatchedCount = seasonEps.filter { store.progressMap[$0.id]?.isCompleted == true }.count
        let isSeasonAllWatched = !seasonEps.isEmpty && seasonWatchedCount == seasonEps.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("选集播放")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                Text("已看 \(tvWatchedEpisodeCount) / \(currentItem.episodes.count) 集")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(tvWatchedEpisodeCount == currentItem.episodes.count && !currentItem.episodes.isEmpty ? .green : CineTheme.accentCyan)
                    .liquidGlassPill(prominent: false, interactive: false)

                Spacer()

                // Season watched toggle
                if !seasonEps.isEmpty {
                    Button {
                        store.markSeasonWatched(
                            season: effectiveSelectedSeason,
                            in: currentItem,
                            watched: !isSeasonAllWatched
                        )
                    } label: {
                        Label(
                            isSeasonAllWatched ? "本季标为未看" : "本季标为已看",
                            systemImage: isSeasonAllWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7.5)
                        .foregroundStyle(isSeasonAllWatched ? .green : .white)
                        .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .buttonStyle(.plain)
                }

                // Ascending / Descending toggle
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        episodeAscending.toggle()
                    }
                } label: {
                    Label(
                        episodeAscending ? "正序" : "倒序",
                        systemImage: episodeAscending ? "arrow.down.to.line.compact" : "arrow.up.to.line.compact"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .foregroundStyle(.white)
                    .liquidGlassPill(prominent: false, interactive: true)
                }
                .buttonStyle(.plain)

                // View Mode Switcher (Horizontal Still List vs Compact Number Grid)
                HStack(spacing: 4) {
                    ForEach(EpisodeDisplayMode.allCases) { mode in
                        let selected = (episodeDisplayMode == mode)
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                episodeDisplayMode = mode
                            }
                        } label: {
                            Image(systemName: mode.icon)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .foregroundStyle(selected ? .white : .white.opacity(0.62))
                                .background(
                                    selected ? CineTheme.accent.opacity(0.85) : .clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .help(mode.rawValue)
                    }
                }
                .padding(3)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.75))
            }

            if currentItem.seasonNumbers.count > 1 || currentItem.seasonNumbers.first == 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(currentItem.seasonNumbers, id: \.self) { season in
                            let count = currentItem.episodes(forSeason: season).count
                            let isSelected = (season == effectiveSelectedSeason)
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    selectedSeason = season
                                }
                            } label: {
                                Text("\(seasonDisplayTitle(season)) (\(count))")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(.white)
                                    .liquidGlassPill(prominent: isSelected, tint: CineTheme.accent, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            switch episodeDisplayMode {
            case .horizontalStillList:
                LazyVStack(spacing: 12) {
                    ForEach(displayedSeasonEpisodes) { ep in
                        episodeStillRow(ep)
                    }
                }
            case .compactNumberGrid:
                let compactColumns = [
                    GridItem(.adaptive(minimum: 104, maximum: 136), spacing: 12)
                ]
                LazyVGrid(columns: compactColumns, spacing: 12) {
                    ForEach(displayedSeasonEpisodes) { ep in
                        episodeCompactTile(ep)
                    }
                }
            }
        }
    }

    private func episodeStillRow(_ ep: EpisodeItem) -> some View {
        let prog = store.progressMap[ep.id]
        let isWatched = (prog?.isCompleted == true)
        let isNextUp = (store.nextEpisodeToPlay(for: currentItem)?.id == ep.id)

        return Button {
            Task { await store.play(item: currentItem, episode: ep) }
        } label: {
            HStack(spacing: 16) {
                ZStack(alignment: .bottom) {
                    RemoteArtworkImage(
                        urlString: ep.stillURL ?? currentItem.backdropURL,
                        fallbackIcon: "play.rectangle",
                        maxPixelSize: 480
                    )
                    .frame(width: 176, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        Image(systemName: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .liquidGlassCircle(interactive: false)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(CineTheme.glassRimGradient, lineWidth: 0.85)
                    )

                    if let prog, prog.progressRatio > 0.02 {
                        GeometryReader { geo in
                            VStack {
                                Spacer()
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.black.opacity(0.55)).frame(height: 4)
                                    Rectangle()
                                        .fill(isWatched ? AnyShapeStyle(Color.green) : AnyShapeStyle(CineTheme.accentFluidGradient))
                                        .frame(width: geo.size.width * prog.progressRatio, height: 4)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .frame(width: 176, height: 100)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("\(ep.shortCode) · \(ep.title)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if isNextUp && !isWatched {
                            Text("待播")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(CineTheme.accent.opacity(0.35), in: Capsule())
                                .foregroundStyle(CineTheme.accentCyan)
                        }

                        Spacer()

                        if isWatched {
                            Label("已看完", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }

                    if let overview = ep.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.caption)
                            .foregroundStyle(CineTheme.textSecondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 10) {
                        if let runtime = ep.runtimeMinutes {
                            Text("\(runtime) 分钟")
                        }
                        if let airDate = ep.airDate, !airDate.isEmpty {
                            Text(airDate)
                        }
                        if let size = ep.fileSize, size > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        }
                        ForEach(ep.qualityTags.prefix(2), id: \.self) { tag in
                            Text(tag)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.10), in: Capsule())
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(CineTheme.textSecondary)
                }

                Spacer()
            }
            .padding(12)
            .liquidGlassCard(
                cornerRadius: 18,
                tint: isNextUp ? CineTheme.accent : .white,
                tintOpacity: isNextUp ? 0.10 : 0.05
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            episodeContextMenu(ep, isWatched: isWatched)
        }
    }

    private func episodeCompactTile(_ ep: EpisodeItem) -> some View {
        let prog = store.progressMap[ep.id]
        let isWatched = (prog?.isCompleted == true)
        let isNextUp = (store.nextEpisodeToPlay(for: currentItem)?.id == ep.id)

        return Button {
            Task { await store.play(item: currentItem, episode: ep) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(ep.seasonNumber == 0 ? "SP \(ep.episodeNumber)" : "第 \(ep.episodeNumber) 集")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    if isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if isNextUp {
                        Image(systemName: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(CineTheme.accentCyan)
                    }
                }

                Text(ep.title)
                    .font(.caption2)
                    .foregroundStyle(CineTheme.textSecondary)
                    .lineLimit(1)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.12))
                            .frame(height: 3.5)
                        if let prog, prog.progressRatio > 0.02 {
                            Capsule()
                                .fill(isWatched ? AnyShapeStyle(Color.green) : AnyShapeStyle(CineTheme.accentFluidGradient))
                                .frame(width: max(6, geo.size.width * prog.progressRatio), height: 3.5)
                        }
                    }
                }
                .frame(height: 3.5)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .liquidGlassCard(
                cornerRadius: 15,
                tint: isNextUp ? CineTheme.accent : (isWatched ? .green : .white),
                tintOpacity: isNextUp ? 0.16 : (isWatched ? 0.08 : 0.05)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            episodeContextMenu(ep, isWatched: isWatched)
        }
    }

    @ViewBuilder
    private func episodeContextMenu(_ ep: EpisodeItem, isWatched: Bool) -> some View {
        Button {
            Task { await store.play(item: currentItem, episode: ep) }
        } label: {
            Label("立即播放 \(ep.shortCode)", systemImage: "play.fill")
        }

        Button {
            store.markEpisodeWatched(ep, in: currentItem, watched: !isWatched)
        } label: {
            Label(
                isWatched ? "标为未看" : "标记已看",
                systemImage: isWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
            )
        }

        Menu("使用外部播放器打开") {
            ForEach(Self.externalPlayers, id: \.scheme) { player in
                Button("使用 \(player.name) 播放") {
                    launchExternalPlayer(scheme: player.scheme, for: currentItem, episode: ep)
                }
            }
        }
    }

    // MARK: - Technical Info

    private var fileInfoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("片源信息")
                .font(.headline)
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("数据来源", value: sourceName)
                if currentItem.isMovieSeries {
                    LabeledContent("包含影片", value: "\(currentItem.installmentCount) 部")
                } else if let path = currentItem.filePath {
                    LabeledContent("文件路径", value: path)
                } else if let sampleEpPath = currentItem.episodes.first?.filePath {
                    LabeledContent("首集路径", value: sampleEpPath)
                }
                if let size = currentItem.fileSize, size > 0 {
                    LabeledContent(
                        currentItem.isMovieSeries ? "合集总大小" : "文件大小",
                        value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                    )
                }
                if let tmdbID = currentItem.tmdbID {
                    LabeledContent("TMDB ID", value: "\(tmdbID)")
                } else if let colID = currentItem.collectionID {
                    LabeledContent("TMDB 系列 ID", value: "\(colID)")
                }
            }
            .font(.caption)
            .foregroundStyle(CineTheme.textSecondary)
            .padding(16)
            .liquidGlassCard(cornerRadius: 18)
        }
    }

    // MARK: - External Player Helpers

    private func launchExternalPlayer(scheme: String, for targetItem: MediaItem, episode: EpisodeItem?) {
        isLaunchingExternal = true
        Task {
            defer { isLaunchingExternal = false }
            if let req = await store.resolvePlaybackRequest(for: targetItem, episode: episode) {
                store.openInExternalPlayer(scheme: scheme, request: req)
            }
        }
    }

    private func copyResolvedStreamLink(for targetItem: MediaItem, episode: EpisodeItem?) {
        isLaunchingExternal = true
        Task {
            defer { isLaunchingExternal = false }
            if let req = await store.resolvePlaybackRequest(for: targetItem, episode: episode) {
                UIPasteboard.general.string = req.url.absoluteString
                store.alertMessage = "已将直链播放地址复制到剪贴板。"
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
