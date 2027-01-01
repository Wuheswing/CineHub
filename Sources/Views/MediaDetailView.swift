import SwiftUI

struct MediaDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    @State private var selectedSeason: Int = 1

    private var currentItem: MediaItem {
        store.resolvedItem(for: item)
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
        return currentItem.seasonNumbers.first ?? 1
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
        .onAppear {
            if let firstSeason = currentItem.seasonNumbers.first {
                selectedSeason = firstSeason
            }
        }
    }

    // MARK: - Backdrop Hero

    private var backdropHero: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtworkImage(
                urlString: currentItem.backdropURL ?? currentItem.posterURL,
                fallbackIcon: currentItem.isMovieSeries ? "square.stack.fill" : "film"
            )
            .frame(maxWidth: .infinity)
            .frame(height: 390)

            LinearGradient(
                colors: [.clear, CineTheme.bgPrimary.opacity(0.45), CineTheme.bgPrimary.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 24) {
                RemoteArtworkImage(
                    urlString: currentItem.posterURL ?? currentItem.backdropURL,
                    fallbackIcon: currentItem.isMovieSeries ? "square.stack.fill" : (currentItem.type == .tvShow ? "tv" : "film"),
                    titleOverlay: currentItem.title
                )
                .frame(width: 152, height: 228)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1.1)
                )
                .shadow(color: .black.opacity(0.55), radius: 20, y: 10)

                VStack(alignment: .leading, spacing: 11) {
                    Text(currentItem.title)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)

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
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))

                    // Genres & Quality Tags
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
                                Text(genre)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                    }

                    // Liquid Glass Action Buttons
                    HStack(spacing: 12) {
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
                            store.toggleFavorite(for: currentItem.id)
                        } label: {
                            Label(
                                currentItem.isFavorite ? "已收藏" : "收藏",
                                systemImage: currentItem.isFavorite ? "heart.fill" : "heart"
                            )
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .foregroundStyle(currentItem.isFavorite ? .pink : .white)
                            .liquidGlassPill(prominent: false, interactive: true)
                        }

                        Menu {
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
                            Image(systemName: "ellipsis")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 42, height: 42)
                                .foregroundStyle(.white)
                                .liquidGlassCircle(interactive: true)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Overview & Cast (Liquid Glass Card)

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

            if !currentItem.cast.isEmpty {
                Divider()
                    .overlay(.white.opacity(0.12))

                VStack(alignment: .leading, spacing: 10) {
                    Text("演职员")
                        .font(.headline)
                        .foregroundStyle(.white)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(currentItem.cast, id: \.self) { person in
                                HStack(spacing: 6) {
                                    Image(systemName: "person.circle.fill")
                                        .foregroundStyle(CineTheme.accentCyan.opacity(0.85))
                                    Text(person)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.92))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("系列影片")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("共 \(installments.count) 部")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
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
                            if prog?.isCompleted == true {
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
                        store.toggleFavorite(for: movie.id)
                    } label: {
                        Label(movie.isFavorite ? "取消收藏该部" : "收藏该部", systemImage: movie.isFavorite ? "heart.slash" : "heart")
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
    }

    // MARK: - Episodes (TV Shows with Liquid Glass Season Selector)

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("选集播放")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                if currentItem.seasonNumbers.count > 1 {
                    Text("共 \(currentItem.seasonNumbers.count) 季")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CineTheme.accentCyan)
                }
            }

            if currentItem.seasonNumbers.count > 1 {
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
                                Text("第 \(season) 季 (\(count))")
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

            LazyVStack(spacing: 12) {
                ForEach(currentItem.episodes(forSeason: effectiveSelectedSeason)) { ep in
                    episodeRow(ep)
                }
            }
        }
    }

    private func episodeRow(_ ep: EpisodeItem) -> some View {
        let prog = store.progressMap[ep.id]
        return Button {
            Task { await store.play(item: currentItem, episode: ep) }
        } label: {
            HStack(spacing: 16) {
                ZStack(alignment: .bottom) {
                    RemoteArtworkImage(
                        urlString: ep.stillURL ?? currentItem.backdropURL,
                        fallbackIcon: "play.rectangle"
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
                                        .fill(prog.isCompleted ? AnyShapeStyle(Color.green) : AnyShapeStyle(CineTheme.accentFluidGradient))
                                        .frame(width: geo.size.width * prog.progressRatio, height: 4)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .frame(width: 176, height: 100)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(ep.shortCode) · \(ep.title)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        if prog?.isCompleted == true {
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
            .liquidGlassCard(cornerRadius: 18)
        }
        .buttonStyle(.plain)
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
