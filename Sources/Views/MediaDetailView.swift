import SwiftUI

struct MediaDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    @State private var selectedSeason: Int = 1

    private var currentItem: MediaItem {
        store.items.first(where: { $0.id == item.id }) ?? item
    }

    private var sourceName: String {
        store.sources.first(where: { $0.id == currentItem.sourceID })?.name ?? "未知片源"
    }

    private var activeProgress: PlaybackProgress? {
        if currentItem.type == .tvShow {
            if let ep = store.nextEpisodeToPlay(for: currentItem) {
                return store.progressMap[ep.id]
            }
            return nil
        }
        return store.progressMap[currentItem.id]
    }

    private var playButtonLabel: String {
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                backdropHero

                VStack(alignment: .leading, spacing: 22) {
                    overviewSection

                    if !currentItem.cast.isEmpty {
                        castSection
                    }

                    if currentItem.type == .tvShow {
                        episodesSection
                    }

                    fileInfoSection
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 50)
            }
        }
        .background(CineTheme.bgPrimary.ignoresSafeArea())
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
                fallbackIcon: "film"
            )
            .frame(maxWidth: .infinity)
            .frame(height: 380)

            LinearGradient(
                colors: [.clear, CineTheme.bgPrimary.opacity(0.6), CineTheme.bgPrimary],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 24) {
                RemoteArtworkImage(
                    urlString: currentItem.posterURL ?? currentItem.backdropURL,
                    fallbackIcon: currentItem.type == .tvShow ? "tv" : "film",
                    titleOverlay: currentItem.title
                )
                .frame(width: 150, height: 225)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 10) {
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
                        if let year = currentItem.year {
                            Text("\(year)")
                        }
                        if let runtime = currentItem.formattedRuntime {
                            Text(runtime)
                        }
                        if currentItem.type == .tvShow {
                            Text("共 \(currentItem.seasonNumbers.count) 季 · \(currentItem.episodes.count) 集")
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))

                    // Genres & Quality Tags
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(currentItem.qualityTags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(CineTheme.accent.opacity(0.28), in: Capsule())
                                    .overlay(Capsule().strokeBorder(CineTheme.accent.opacity(0.6), lineWidth: 1))
                                    .foregroundStyle(.white)
                            }
                            ForEach(currentItem.genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(.white.opacity(0.12), in: Capsule())
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                        }
                    }

                    // Action Buttons
                    HStack(spacing: 12) {
                        Button {
                            Task { await store.play(item: currentItem) }
                        } label: {
                            Label(playButtonLabel, systemImage: "play.fill")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background(CineTheme.accent, in: Capsule())
                                .foregroundStyle(.white)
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
                            .background(.white.opacity(0.14), in: Capsule())
                            .foregroundStyle(currentItem.isFavorite ? .pink : .white)
                        }

                        Menu {
                            Button(role: .destructive) {
                                store.removeItem(currentItem)
                                dismiss()
                            } label: {
                                Label("从海报墙移除", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.subheadline.weight(.bold))
                                .padding(13)
                                .background(.white.opacity(0.14), in: Circle())
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Overview & Cast

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let tagline = currentItem.tagline, !tagline.isEmpty {
                Text("「\(tagline)」")
                    .font(.subheadline.italic())
                    .foregroundStyle(CineTheme.accent)
            }
            Text("剧情简介")
                .font(.headline)
                .foregroundStyle(.white)
            Text(currentItem.overview)
                .font(.body)
                .foregroundStyle(.white.opacity(0.84))
                .lineSpacing(5)
        }
    }

    private var castSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("演职员")
                .font(.headline)
                .foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(currentItem.cast, id: \.self) { person in
                        HStack(spacing: 6) {
                            Image(systemName: "person.circle.fill")
                                .foregroundStyle(CineTheme.textSecondary)
                            Text(person)
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(CineTheme.bgCard, in: Capsule())
                    }
                }
            }
        }
    }

    // MARK: - Episodes (TV Shows)

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("选集播放")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if currentItem.seasonNumbers.count > 1 {
                    Picker("季", selection: $selectedSeason) {
                        ForEach(currentItem.seasonNumbers, id: \.self) { s in
                            Text("第 \(s) 季").tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }
            }

            LazyVStack(spacing: 12) {
                ForEach(currentItem.episodes(forSeason: selectedSeason)) { ep in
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
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.9))
                    )

                    if let prog, prog.progressRatio > 0.02 {
                        ProgressView(value: prog.progressRatio)
                            .tint(prog.isCompleted ? .green : CineTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)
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
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.1), in: Capsule())
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(CineTheme.textSecondary)
                }

                Spacer()
            }
            .padding(12)
            .background(CineTheme.bgElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Technical Info

    private var fileInfoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("片源信息")
                .font(.headline)
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("数据来源", value: sourceName)
                if let path = currentItem.filePath {
                    LabeledContent("文件路径", value: path)
                }
                if let size = currentItem.fileSize, size > 0 {
                    LabeledContent("文件大小", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let tmdbID = currentItem.tmdbID {
                    LabeledContent("TMDB ID", value: "\(tmdbID)")
                }
            }
            .font(.caption)
            .foregroundStyle(CineTheme.textSecondary)
            .padding(14)
            .background(CineTheme.bgElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
