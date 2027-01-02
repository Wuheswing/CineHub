import SwiftUI

// MARK: - Shared Player Overlay Enums & Models

enum PlayerAspectPreset: String, CaseIterable, Identifiable, Hashable {
    case fit = "fit"
    case fill = "fill"
    case r16x9 = "16:9"
    case r4x3 = "4:3"
    case r21x9 = "21:9"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fit: return "自适应"
        case .fill: return "铺满"
        case .r16x9: return "16:9"
        case .r4x3: return "4:3"
        case .r21x9: return "21:9"
        }
    }

    func vlcAspectRatioString(for bounds: CGSize) -> String? {
        switch self {
        case .fit:
            return nil
        case .fill:
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            return "\(Int(bounds.width.rounded())):\(Int(bounds.height.rounded()))"
        case .r16x9, .r4x3, .r21x9:
            return rawValue
        }
    }
}

enum SleepTimerOption: String, CaseIterable, Identifiable, Hashable {
    case off = "off"
    case min15 = "15m"
    case min30 = "30m"
    case min60 = "60m"
    case endOfEpisode = "end_of_episode"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "关闭"
        case .min15: return "15分钟"
        case .min30: return "30分钟"
        case .min60: return "60分钟"
        case .endOfEpisode: return "本集播完"
        }
    }

    var durationSeconds: Int? {
        switch self {
        case .off, .endOfEpisode: return nil
        case .min15: return 15 * 60
        case .min30: return 30 * 60
        case .min60: return 60 * 60
        }
    }
}

enum PlayerPlaylistMode: Equatable {
    case tvEpisodes(itemID: String)
    case movieSeries(itemID: String)
    case rawFolder

    var drawerTitle: String {
        switch self {
        case .tvEpisodes: return "剧集选集"
        case .movieSeries: return "系列合集"
        case .rawFolder: return "目录列表"
        }
    }

    var buttonTitle: String {
        switch self {
        case .tvEpisodes: return "选集"
        case .movieSeries: return "系列"
        case .rawFolder: return "列表"
        }
    }

    var systemImage: String {
        switch self {
        case .tvEpisodes: return "list.bullet.rectangle"
        case .movieSeries: return "film.stack"
        case .rawFolder: return "folder.fill"
        }
    }
}

// MARK: - 340pt Trailing Slide-Over Playlist Drawer ("选集 / 系列 / 目录列表")

struct PlayerPlaylistDrawer: View {
    @EnvironmentObject private var store: LibraryStore

    let mode: PlayerPlaylistMode
    let request: PlaybackRequest
    let onClose: () -> Void
    let onSelectEpisode: (EpisodeItem) -> Void
    let onSelectMovie: (MediaItem) -> Void
    let onSelectRawFile: (RemoteFileItem) -> Void

    @State private var selectedSeason: Int = 1

    private var tvEpisodes: [EpisodeItem] {
        guard case .tvEpisodes(let itemID) = mode else { return [] }
        return store.allEpisodes(for: itemID)
    }

    private var sortedSeasons: [Int] {
        let unique = Array(Set(tvEpisodes.map(\.seasonNumber)))
        return unique.sorted { lhs, rhs in
            let lOrder = lhs == 0 ? Int.max : lhs
            let rOrder = rhs == 0 ? Int.max : rhs
            return lOrder < rOrder
        }
    }

    private var episodesInSelectedSeason: [EpisodeItem] {
        tvEpisodes
            .filter { $0.seasonNumber == selectedSeason }
            .sorted { lhs, rhs in
                if lhs.episodeNumber != rhs.episodeNumber {
                    return lhs.episodeNumber < rhs.episodeNumber
                }
                return lhs.title < rhs.title
            }
    }

    private var seriesMovies: [MediaItem] {
        guard case .movieSeries(let itemID) = mode else { return [] }
        return store.seriesSiblings(for: itemID)
    }

    private var rawVideoFiles: [RemoteFileItem] {
        let videos = request.rawSiblingFiles.filter(\.isVideoFile)
        return videos.isEmpty ? request.rawSiblingFiles : videos
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.36)
                .ignoresSafeArea()
                .onTapGesture {
                    onClose()
                }

            VStack(alignment: .leading, spacing: 14) {
                drawerHeader

                switch mode {
                case .tvEpisodes:
                    tvEpisodesContent
                case .movieSeries:
                    movieSeriesContent
                case .rawFolder:
                    rawFolderContent
                }
            }
            .padding(18)
            .frame(width: 340)
            .frame(maxHeight: .infinity)
            .liquidGlassCard(cornerRadius: 24, tint: CineTheme.bgElevated, tintOpacity: 0.52)
            .padding(.trailing, 14)
            .padding(.vertical, 14)
        }
        .onAppear {
            syncSelectedSeasonToActiveEpisode()
        }
        .onChange(of: request.id) { _, _ in
            syncSelectedSeasonToActiveEpisode()
        }
    }

    private var drawerHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: mode.systemImage)
                .font(.headline.weight(.semibold))
                .foregroundStyle(CineTheme.accentCyan)

            VStack(alignment: .leading, spacing: 2) {
                Text(mode.drawerTitle)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)

                Text(itemCountSubtitle)
                    .font(.caption2)
                    .foregroundStyle(CineTheme.textSecondary)
            }

            Spacer()

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(width: 32, height: 32)
                    .liquidGlassCircle(interactive: true)
            }
            .tint(.white)
        }
    }

    private var itemCountSubtitle: String {
        switch mode {
        case .tvEpisodes:
            return "共 \(tvEpisodes.count) 集"
        case .movieSeries:
            return "系列共 \(seriesMovies.count) 部"
        case .rawFolder:
            return "当前目录共 \(rawVideoFiles.count) 个视频"
        }
    }

    // MARK: - TV Episodes Content

    private var tvEpisodesContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sortedSeasons.count > 1 || sortedSeasons.first == 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sortedSeasons, id: \.self) { season in
                            let isSelected = season == selectedSeason
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    selectedSeason = season
                                }
                            } label: {
                                Text(seasonLabel(for: season))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlassPill(
                                        prominent: isSelected,
                                        tint: CineTheme.accent,
                                        interactive: true
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(episodesInSelectedSeason) { ep in
                            let isActive = ep.id == request.episodeID
                            let prog = store.progressMap[ep.id]
                            episodeRow(ep: ep, isActive: isActive, progress: prog)
                                .id(ep.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    if let activeID = request.episodeID {
                        DispatchQueue.main.async {
                            proxy.scrollTo(activeID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func episodeRow(
        ep: EpisodeItem,
        isActive: Bool,
        progress: PlaybackProgress?
    ) -> some View {
        let isWatched = progress?.isCompleted == true
        let ratio = (progress != nil && !isWatched) ? progress!.progressRatio : 0

        return Button {
            guard !isActive else { return }
            onSelectEpisode(ep)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack(alignment: .bottomLeading) {
                        RemoteArtworkImage(
                            urlString: ep.stillURL,
                            fallbackIcon: "play.rectangle.fill",
                            maxPixelSize: 280
                        )
                        .frame(width: 84, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                        Text(ep.seasonNumber == 0 ? String(format: "SP%02d", ep.episodeNumber) : ep.shortCode)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.66), in: Capsule())
                            .padding(4)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(ep.title)
                                .font(.subheadline.weight(isActive ? .bold : .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if isActive {
                                activePlayingBadge
                            } else if isWatched {
                                watchedBadge
                            }
                        }

                        HStack(spacing: 6) {
                            if let mins = ep.runtimeMinutes, mins > 0 {
                                Text("\(mins) 分钟")
                            }
                            if let tag = ep.qualityTags.first {
                                Text(tag)
                                    .foregroundStyle(CineTheme.accentCyan.opacity(0.9))
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(CineTheme.textSecondary)
                        .lineLimit(1)
                    }
                }

                if ratio > 0.02 {
                    drawerProgressBar(ratio: ratio)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isActive ? CineTheme.accent.opacity(0.24) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isActive ? CineTheme.accentCyan.opacity(0.75) : .white.opacity(0.10),
                        lineWidth: isActive ? 1.2 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Movie Series Content

    private var movieSeriesContent: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    ForEach(seriesMovies) { movie in
                        let isActive = movie.id == request.mediaItemID
                        let prog = store.progressMap[movie.id]
                        movieInstallmentRow(movie: movie, isActive: isActive, progress: prog)
                            .id(movie.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                if let activeID = request.mediaItemID {
                    DispatchQueue.main.async {
                        proxy.scrollTo(activeID, anchor: .center)
                    }
                }
            }
        }
    }

    private func movieInstallmentRow(
        movie: MediaItem,
        isActive: Bool,
        progress: PlaybackProgress?
    ) -> some View {
        let isWatched = progress?.isCompleted == true
        let ratio = (progress != nil && !isWatched) ? progress!.progressRatio : 0

        return Button {
            guard !isActive else { return }
            onSelectMovie(movie)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    RemoteArtworkImage(
                        urlString: movie.posterURL ?? movie.backdropURL,
                        fallbackIcon: "film",
                        maxPixelSize: 220
                    )
                    .frame(width: 46, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(movie.title)
                                .font(.subheadline.weight(isActive ? .bold : .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            if isActive {
                                activePlayingBadge
                            } else if isWatched {
                                watchedBadge
                            }
                        }

                        HStack(spacing: 8) {
                            if let year = movie.year {
                                Text(String(year))
                            }
                            if let rating = movie.formattedRating {
                                HStack(spacing: 2) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(CineTheme.gold)
                                    Text(rating)
                                }
                            }
                            if let tag = movie.qualityTags.first {
                                Text(tag)
                                    .foregroundStyle(CineTheme.accentCyan.opacity(0.9))
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(CineTheme.textSecondary)
                    }
                }

                if ratio > 0.02 {
                    drawerProgressBar(ratio: ratio)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isActive ? CineTheme.accent.opacity(0.24) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isActive ? CineTheme.accentCyan.opacity(0.75) : .white.opacity(0.10),
                        lineWidth: isActive ? 1.2 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Raw Folder Sibling Files Content

    private var rawFolderContent: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 9) {
                    ForEach(rawVideoFiles) { file in
                        let rawKey = "raw_\(file.id)"
                        let isActive = (file.path == request.currentRawFilePath) || (rawKey == request.mediaKey)
                        let prog = store.progressMap[rawKey]
                        rawFileRow(file: file, isActive: isActive, progress: prog)
                            .id(file.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                if let activeFile = rawVideoFiles.first(where: {
                    ($0.path == request.currentRawFilePath) || ("raw_\($0.id)" == request.mediaKey)
                }) {
                    DispatchQueue.main.async {
                        proxy.scrollTo(activeFile.id, anchor: .center)
                    }
                }
            }
        }
    }

    private func rawFileRow(
        file: RemoteFileItem,
        isActive: Bool,
        progress: PlaybackProgress?
    ) -> some View {
        let isWatched = progress?.isCompleted == true
        let ratio = (progress != nil && !isWatched) ? progress!.progressRatio : 0

        return Button {
            guard !isActive else { return }
            onSelectRawFile(file)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: isActive ? "play.circle.fill" : "film")
                        .font(.title3)
                        .foregroundStyle(isActive ? CineTheme.accentCyan : .white.opacity(0.68))
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(file.name)
                                .font(.subheadline.weight(isActive ? .bold : .medium))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            if isActive {
                                activePlayingBadge
                            } else if isWatched {
                                watchedBadge
                            }
                        }

                        HStack(spacing: 8) {
                            Text(file.fileExtension.uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CineTheme.accentCyan)
                            if file.size > 0 {
                                Text(file.formattedSize)
                                    .font(.caption2)
                                    .foregroundStyle(CineTheme.textSecondary)
                            }
                        }
                    }
                }

                if ratio > 0.02 {
                    drawerProgressBar(ratio: ratio)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isActive ? CineTheme.accent.opacity(0.24) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isActive ? CineTheme.accentCyan.opacity(0.75) : .white.opacity(0.10),
                        lineWidth: isActive ? 1.2 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shared Subviews & Helpers

    private var activePlayingBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "waveform")
                .font(.system(size: 9, weight: .bold))
            Text("播放中")
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(CineTheme.accentFluidGradient, in: Capsule())
    }

    private var watchedBadge: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(Color.green)
    }

    private func drawerProgressBar(ratio: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.16))
                    .frame(height: 4)
                Capsule()
                    .fill(CineTheme.accentFluidGradient)
                    .frame(width: max(6, geo.size.width * min(max(ratio, 0), 1)), height: 4)
            }
        }
        .frame(height: 4)
    }

    private func seasonLabel(for season: Int) -> String {
        season == 0 ? "特别篇" : "第 \(season) 季"
    }

    private func syncSelectedSeasonToActiveEpisode() {
        guard case .tvEpisodes = mode else { return }
        if let activeEpID = request.episodeID,
           let activeEp = tvEpisodes.first(where: { $0.id == activeEpID }) {
            selectedSeason = activeEp.seasonNumber
        } else if let firstSeason = sortedSeasons.first {
            selectedSeason = firstSeason
        }
    }
}

// MARK: - Liquid Glass Floating Player Settings Panel (Sync / Aspect / Boost / Sleep Timer)

struct PlayerSettingsPopover: View {
    @Binding var subtitleDelaySeconds: Double
    @Binding var audioDelaySeconds: Double
    @Binding var aspectPreset: PlayerAspectPreset
    @Binding var volumeBoostPercent: Int
    let sleepTimerOption: SleepTimerOption
    let sleepRemainingSeconds: Int?
    let supportsVLCEnhancements: Bool
    let onSelectSleepTimer: (SleepTimerOption) -> Void
    let onClose: () -> Void

    private let volumeBoostOptions: [Int] = [100, 125, 150, 200]

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.30)
                .ignoresSafeArea()
                .onTapGesture {
                    onClose()
                }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    headerRow

                    if supportsVLCEnhancements {
                        aspectRatioSection
                        Divider().overlay(.white.opacity(0.12))
                        subtitleDelaySection
                        Divider().overlay(.white.opacity(0.12))
                        audioDelaySection
                        Divider().overlay(.white.opacity(0.12))
                        volumeBoostSection
                        Divider().overlay(.white.opacity(0.12))
                    }

                    sleepTimerSection
                }
                .padding(20)
            }
            .frame(width: 376)
            .frame(maxHeight: 520)
            .liquidGlassCard(cornerRadius: 24, tint: CineTheme.bgElevated, tintOpacity: 0.54)
            .padding(.top, 74)
            .padding(.trailing, 24)
        }
    }

    private var headerRow: some View {
        HStack {
            Label("播放高级调节", systemImage: "slider.horizontal.3")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)

            Spacer()

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(width: 30, height: 30)
                    .liquidGlassCircle(interactive: true)
            }
            .tint(.white)
        }
    }

    // MARK: - Aspect Ratio Chips

    private var aspectRatioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("画面比例")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))

            HStack(spacing: 7) {
                ForEach(PlayerAspectPreset.allCases) { preset in
                    let isSelected = aspectPreset == preset
                    Button {
                        aspectPreset = preset
                    } label: {
                        Text(preset.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassPill(
                                prominent: isSelected,
                                tint: CineTheme.accent,
                                interactive: true
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Subtitle Delay (-10.0s ... +10.0s, 0.5s step)

    private var subtitleDelaySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("字幕延迟")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))

                Spacer()

                Text(formatSignedSeconds(subtitleDelaySeconds, decimals: 1))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(abs(subtitleDelaySeconds) > 0.01 ? CineTheme.accentCyan : CineTheme.textSecondary)

                Button("重置") {
                    subtitleDelaySeconds = 0.0
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .liquidGlassPill(prominent: false, interactive: true)
                .opacity(abs(subtitleDelaySeconds) > 0.01 ? 1.0 : 0.5)
                .disabled(abs(subtitleDelaySeconds) <= 0.01)
            }

            HStack(spacing: 10) {
                stepAdjustButton(label: "-0.5s") {
                    subtitleDelaySeconds = clampedStep(subtitleDelaySeconds - 0.5, step: 0.5)
                }

                Slider(
                    value: Binding(
                        get: { subtitleDelaySeconds },
                        set: { subtitleDelaySeconds = clampedStep($0, step: 0.5) }
                    ),
                    in: -10.0...10.0,
                    step: 0.5
                )
                .tint(CineTheme.accentCyan)

                stepAdjustButton(label: "+0.5s") {
                    subtitleDelaySeconds = clampedStep(subtitleDelaySeconds + 0.5, step: 0.5)
                }
            }
        }
    }

    // MARK: - Audio Delay (-10.0s ... +10.0s, 0.25s step)

    private var audioDelaySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("音频延迟")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))

                Spacer()

                Text(formatSignedSeconds(audioDelaySeconds, decimals: 2))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(abs(audioDelaySeconds) > 0.01 ? CineTheme.accentCyan : CineTheme.textSecondary)

                Button("重置") {
                    audioDelaySeconds = 0.0
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .liquidGlassPill(prominent: false, interactive: true)
                .opacity(abs(audioDelaySeconds) > 0.01 ? 1.0 : 0.5)
                .disabled(abs(audioDelaySeconds) <= 0.01)
            }

            HStack(spacing: 10) {
                stepAdjustButton(label: "-0.25s") {
                    audioDelaySeconds = clampedStep(audioDelaySeconds - 0.25, step: 0.25)
                }

                Slider(
                    value: Binding(
                        get: { audioDelaySeconds },
                        set: { audioDelaySeconds = clampedStep($0, step: 0.25) }
                    ),
                    in: -10.0...10.0,
                    step: 0.25
                )
                .tint(CineTheme.accentCyan)

                stepAdjustButton(label: "+0.25s") {
                    audioDelaySeconds = clampedStep(audioDelaySeconds + 0.25, step: 0.25)
                }
            }
        }
    }

    // MARK: - VLC Audio Volume Boost (100% / 125% / 150% / 200%)

    private var volumeBoostSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("音量增益")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text("\(volumeBoostPercent)%")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(volumeBoostPercent > 100 ? CineTheme.gold : CineTheme.textSecondary)
            }

            HStack(spacing: 8) {
                ForEach(volumeBoostOptions, id: \.self) { pct in
                    let isSelected = volumeBoostPercent == pct
                    Button {
                        volumeBoostPercent = pct
                    } label: {
                        Text("\(pct)%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassPill(
                                prominent: isSelected,
                                tint: pct > 100 ? CineTheme.accentViolet : CineTheme.accent,
                                interactive: true
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Sleep Timer

    private var sleepTimerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("睡眠定时", systemImage: "moon.zzz.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))

                Spacer()

                if sleepTimerOption == .endOfEpisode {
                    Text("本集播完即停")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CineTheme.accentCyan)
                } else if let remaining = sleepRemainingSeconds, remaining > 0 {
                    Text("剩余 \(formatPlayerClock(Double(remaining)))")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(CineTheme.accentCyan)
                }
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                ForEach(SleepTimerOption.allCases) { option in
                    let isSelected = sleepTimerOption == option
                    Button {
                        onSelectSleepTimer(option)
                    } label: {
                        Text(option.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .liquidGlassPill(
                                prominent: isSelected,
                                tint: CineTheme.accent,
                                interactive: true
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Helpers

    private func stepAdjustButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .liquidGlassPill(prominent: false, interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func clampedStep(_ raw: Double, step: Double) -> Double {
        let stepped = (raw / step).rounded() * step
        return min(max(stepped, -10.0), 10.0)
    }

    private func formatSignedSeconds(_ value: Double, decimals: Int) -> String {
        if abs(value) < 0.005 {
            return String(format: "%.*fs", decimals, 0.0)
        }
        let sign = value > 0 ? "+" : ""
        return sign + String(format: "%.*fs", decimals, value)
    }
}
