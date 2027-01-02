import SwiftUI
import UIKit
import AVKit
import AVFoundation
import MediaPlayer

#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

// MARK: - Next Playable Target & Sleep Control Commands

private enum NextPlayableTarget {
    case episode(MediaItem, EpisodeItem)
    case movieInstallment(MediaItem)
    case rawFile(RemoteFileItem, [RemoteFileItem], MediaSource)

    var buttonLabel: String {
        switch self {
        case .episode(_, let ep):
            return "下一集 \(ep.shortCode)"
        case .movieInstallment(let movie):
            return "下一部 \(Self.compactTitle(movie.title))"
        case .rawFile(let file, _, _):
            return "下一项 \(Self.compactTitle(file.baseNameWithoutExtension))"
        }
    }

    private static func compactTitle(_ raw: String, limit: Int = 12) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}

#if !canImport(MobileVLCKit)
private struct ExternalSeekCommand: Equatable {
    let id = UUID()
    let targetSeconds: Double
}
#endif

// MARK: - Unified MPNowPlayingInfoCenter & MPRemoteCommandCenter Bridge

@MainActor
private final class PlayerRemoteCommandBridge {
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onTogglePlayPause: (() -> Void)?
    var onSkip: ((Double) -> Void)?
    var onSeek: ((Double) -> Void)?
    var onNextTrack: (() -> Void)?

    private var registeredTargets: [(MPRemoteCommand, Any)] = []
    private var isActivated = false

    func activate(hasNextTrack: Bool) {
        let center = MPRemoteCommandCenter.shared()
        guard !isActivated else {
            center.nextTrackCommand.isEnabled = hasNextTrack
            return
        }
        isActivated = true

        center.playCommand.isEnabled = true
        let playToken = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onPlay?()
            }
            return .success
        }
        registeredTargets.append((center.playCommand, playToken))

        center.pauseCommand.isEnabled = true
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onPause?()
            }
            return .success
        }
        registeredTargets.append((center.pauseCommand, pauseToken))

        center.togglePlayPauseCommand.isEnabled = true
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onTogglePlayPause?()
            }
            return .success
        }
        registeredTargets.append((center.togglePlayPauseCommand, toggleToken))

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: 15)]
        let forwardToken = center.skipForwardCommand.addTarget { [weak self] event in
            let delta = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor [weak self] in
                self?.onSkip?(delta)
            }
            return .success
        }
        registeredTargets.append((center.skipForwardCommand, forwardToken))

        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: 15)]
        let backwardToken = center.skipBackwardCommand.addTarget { [weak self] event in
            let delta = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor [weak self] in
                self?.onSkip?(-delta)
            }
            return .success
        }
        registeredTargets.append((center.skipBackwardCommand, backwardToken))

        center.changePlaybackPositionCommand.isEnabled = true
        let seekToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = posEvent.positionTime
            Task { @MainActor [weak self] in
                self?.onSeek?(position)
            }
            return .success
        }
        registeredTargets.append((center.changePlaybackPositionCommand, seekToken))

        center.nextTrackCommand.isEnabled = hasNextTrack
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onNextTrack?()
            }
            return .success
        }
        registeredTargets.append((center.nextTrackCommand, nextToken))
    }

    func setNextTrackEnabled(_ enabled: Bool) {
        guard isActivated else { return }
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = enabled
    }

    func updateNowPlaying(
        title: String,
        subtitle: String?,
        elapsed: Double,
        duration: Double,
        rate: Float,
        isPlaying: Bool
    ) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed.isFinite ? elapsed : 0),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let subtitle, !subtitle.isEmpty {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func teardown() {
        let center = MPRemoteCommandCenter.shared()
        for (command, token) in registeredTargets {
            command.removeTarget(token)
        }
        registeredTargets.removeAll()
        if isActivated {
            center.nextTrackCommand.isEnabled = false
            isActivated = false
        }
        onPlay = nil
        onPause = nil
        onTogglePlayPause = nil
        onSkip = nil
        onSeek = nil
        onNextTrack = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

// MARK: - PlayerContainerView

struct PlayerContainerView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let request: PlaybackRequest

    @State private var currentPlaybackTime: Double = 0
    @State private var totalDuration: Double = 0
    @State private var trackedRequest: PlaybackRequest?

    // Shared Sleep Timer & Overlays State (persists across seamless episode switches)
    @State private var sleepTimerOption: SleepTimerOption = .off
    @State private var sleepRemainingSeconds: Int?
    @State private var sleepTimerTask: Task<Void, Never>?
    @State private var showSleepExpiredNotice = false
    @State private var pausePlaybackTrigger = UUID()
    @State private var resumePlaybackTrigger = UUID()

    #if !canImport(MobileVLCKit)
    // Lite build overlay states
    @State private var liteShowPlaylistDrawer = false
    @State private var liteShowSettingsPopover = false
    @State private var liteSkipIntroDismissed = false
    @State private var liteSeekCommand: ExternalSeekCommand?
    @State private var litePlaceholderSubtitleDelay: Double = 0
    @State private var litePlaceholderAudioDelay: Double = 0
    @State private var litePlaceholderAspect: PlayerAspectPreset = .fit
    @State private var litePlaceholderBoost: Int = 100
    #endif

    #if canImport(MobileVLCKit)
    private var fullTitle: String {
        if let sub = request.subtitle, !sub.isEmpty {
            return "\(request.title) · \(sub)"
        }
        return request.title
    }
    #endif

    private var nextTarget: NextPlayableTarget? {
        // 1. TV Show next episode
        if let itemID = request.mediaItemID,
           let epID = request.episodeID,
           let parentItem = resolveMediaItem(id: itemID) {
            let nextEp = store.nextEpisode(after: epID, in: itemID) ?? {
                let all = store.allEpisodes(for: itemID)
                guard let idx = all.firstIndex(where: { $0.id == epID }), idx + 1 < all.count else {
                    return nil
                }
                return all[idx + 1]
            }()
            if let nextEp {
                return .episode(parentItem, nextEp)
            }
        }

        // 2. Movie Series next installment
        if let itemID = request.mediaItemID,
           request.episodeID == nil,
           let nextMovie = store.nextMovieInstallment(after: itemID) {
            return .movieInstallment(nextMovie)
        }

        // 3. Raw Folder next video file
        let videos = request.rawSiblingFiles.filter(\.isVideoFile)
        if !videos.isEmpty,
           let idx = videos.firstIndex(where: {
               ($0.path == request.currentRawFilePath) || ("raw_\($0.id)" == request.mediaKey)
           }),
           idx + 1 < videos.count {
            let nextFile = videos[idx + 1]
            let sourceID = request.rawSourceID ?? nextFile.sourceID
            if let source = store.sources.first(where: { $0.id == sourceID }) {
                return .rawFile(nextFile, videos, source)
            }
        }

        return nil
    }

    private var playlistMode: PlayerPlaylistMode? {
        if let itemID = request.mediaItemID {
            if !store.allEpisodes(for: itemID).isEmpty {
                return .tvEpisodes(itemID: itemID)
            }
            if store.seriesSiblings(for: itemID).count > 1 {
                return .movieSeries(itemID: itemID)
            }
        }
        let rawVideos = request.rawSiblingFiles.filter(\.isVideoFile)
        if !rawVideos.isEmpty {
            return .rawFolder
        }
        return nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            #if canImport(MobileVLCKit)
            VLCFullPlayerView(
                request: request,
                title: fullTitle,
                settings: store.settings,
                nextTargetLabel: nextTarget?.buttonLabel,
                playlistMode: playlistMode,
                sleepTimerOption: sleepTimerOption,
                sleepRemainingSeconds: sleepRemainingSeconds,
                pauseTrigger: pausePlaybackTrigger,
                resumeTrigger: resumePlaybackTrigger,
                onDismiss: { dismissPlayer() },
                onNextItem: { playNextTarget() },
                onSelectEpisode: { ep in switchToEpisode(ep) },
                onSelectMovie: { movie in switchToMovie(movie) },
                onSelectRawFile: { file in switchToRawFile(file) },
                onSelectSleepTimer: { option in applySleepTimer(option) },
                onOpenExternal: { scheme in
                    store.openInExternalPlayer(scheme: scheme, request: request)
                },
                onProgress: { req, position, duration in
                    if req.id == request.id {
                        currentPlaybackTime = position
                        totalDuration = duration
                        trackedRequest = req
                    }
                    persistProgress(for: req, position: position, duration: duration)
                },
                onEnded: {
                    handlePlaybackEnded()
                }
            )
            #else
            NativeAVPlayerView(
                request: request,
                defaultRate: Float(store.settings.defaultPlaybackRate),
                hasNextItem: nextTarget != nil,
                pauseTrigger: pausePlaybackTrigger,
                resumeTrigger: resumePlaybackTrigger,
                seekCommand: liteSeekCommand,
                onTimeUpdate: { req, position, duration in
                    if req.id == request.id {
                        currentPlaybackTime = position
                        totalDuration = duration
                        trackedRequest = req
                    }
                },
                onProgress: { req, position, duration in
                    if req.id == request.id {
                        currentPlaybackTime = position
                        totalDuration = duration
                        trackedRequest = req
                    }
                    persistProgress(for: req, position: position, duration: duration)
                },
                onEnded: {
                    handlePlaybackEnded()
                },
                onNextItem: {
                    playNextTarget()
                }
            )
            .ignoresSafeArea()
            .onChange(of: request.id) { _, _ in
                liteSkipIntroDismissed = false
                currentPlaybackTime = request.startTime
                totalDuration = 0
                trackedRequest = request
            }

            liteTopOverlayBar
                .padding(.horizontal, 20)
                .padding(.top, 16)

            if liteShowSettingsPopover {
                PlayerSettingsPopover(
                    subtitleDelaySeconds: $litePlaceholderSubtitleDelay,
                    audioDelaySeconds: $litePlaceholderAudioDelay,
                    aspectPreset: $litePlaceholderAspect,
                    volumeBoostPercent: $litePlaceholderBoost,
                    sleepTimerOption: sleepTimerOption,
                    sleepRemainingSeconds: sleepRemainingSeconds,
                    supportsVLCEnhancements: false,
                    onSelectSleepTimer: { option in applySleepTimer(option) },
                    onClose: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            liteShowSettingsPopover = false
                        }
                    }
                )
                .transition(.opacity)
            }

            if liteShowPlaylistDrawer, let mode = playlistMode {
                PlayerPlaylistDrawer(
                    mode: mode,
                    request: request,
                    onClose: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            liteShowPlaylistDrawer = false
                        }
                    },
                    onSelectEpisode: { ep in
                        liteShowPlaylistDrawer = false
                        switchToEpisode(ep)
                    },
                    onSelectMovie: { movie in
                        liteShowPlaylistDrawer = false
                        switchToMovie(movie)
                    },
                    onSelectRawFile: { file in
                        liteShowPlaylistDrawer = false
                        switchToRawFile(file)
                    }
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            #endif

            if showSleepExpiredNotice {
                sleepExpiredModal
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .statusBarHidden(true)
        #if !canImport(MobileVLCKit)
        .overlay(alignment: .bottomLeading) {
            if shouldShowLiteSkipIntro {
                skipIntroPillButton(skipSeconds: store.settings.skipIntroSeconds) {
                    liteSkipIntroDismissed = true
                    let target = min(
                        currentPlaybackTime + Double(store.settings.skipIntroSeconds),
                        max(totalDuration - 1.0, 0)
                    )
                    liteSeekCommand = ExternalSeekCommand(targetSeconds: target)
                } onDismissPill: {
                    liteSkipIntroDismissed = true
                }
                .padding(.leading, 24)
                .padding(.bottom, 92)
            }
        }
        #endif
        .onAppear {
            trackedRequest = request
            currentPlaybackTime = request.startTime
            configureAudioSession()
        }
        .onDisappear {
            sleepTimerTask?.cancel()
            sleepTimerTask = nil
            let finalReq = trackedRequest ?? request
            if totalDuration > 10 && currentPlaybackTime > 0 {
                persistProgress(for: finalReq, position: currentPlaybackTime, duration: totalDuration)
            }
        }
    }

    #if !canImport(MobileVLCKit)
    // MARK: - Lite Mode Top Bar & Skip Intro Helpers

    private var shouldShowLiteSkipIntro: Bool {
        let skipSec = store.settings.skipIntroSeconds
        guard !liteSkipIntroDismissed, skipSec > 0, totalDuration > 300 else { return false }
        let upper = max(120.0, Double(skipSec) + 60.0)
        return currentPlaybackTime >= 3.0 && currentPlaybackTime <= upper
    }

    private var liteTopOverlayBar: some View {
        HStack(spacing: 10) {
            Button {
                dismissPlayer()
            } label: {
                Label("返回", systemImage: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassPill(prominent: false, interactive: true)
            }
            .tint(.white)

            if let remaining = sleepRemainingSeconds, remaining > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.caption2)
                    Text(formatPlayerClock(Double(remaining)))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                .foregroundStyle(CineTheme.accentCyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassPill(prominent: false, interactive: false)
                .allowsHitTesting(false)
            }

            Spacer()

            if let nextTarget {
                Button {
                    playNextTarget()
                } label: {
                    Label(nextTarget.buttonLabel, systemImage: "forward.end.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .liquidGlassPill(prominent: false, interactive: true)
                }
                .tint(.white)
            }

            if let mode = playlistMode {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        liteShowSettingsPopover = false
                        liteShowPlaylistDrawer.toggle()
                    }
                } label: {
                    Label(mode.buttonTitle, systemImage: mode.systemImage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .liquidGlassPill(prominent: false, interactive: true)
                }
                .tint(.white)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    liteShowPlaylistDrawer = false
                    liteShowSettingsPopover.toggle()
                }
            } label: {
                Image(systemName: sleepTimerOption == .off ? "moon.zzz" : "moon.zzz.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(sleepTimerOption == .off ? .white : CineTheme.accentCyan)
                    .frame(width: 38, height: 38)
                    .liquidGlassCircle(interactive: true)
            }
            .tint(.white)

            externalPlayerMenu
        }
    }

    private var externalPlayerMenu: some View {
        Menu {
            Section("调用外部播放器") {
                Button("使用 Infuse 播放") {
                    store.openInExternalPlayer(scheme: "infuse", request: request)
                }
                Button("使用 VLC 播放") {
                    store.openInExternalPlayer(scheme: "vlc", request: request)
                }
                Button("使用 SenPlayer 播放") {
                    store.openInExternalPlayer(scheme: "senplayer", request: request)
                }
                Button("使用 Fileball 播放") {
                    store.openInExternalPlayer(scheme: "fileball", request: request)
                }
                Button("使用 nPlayer 播放") {
                    store.openInExternalPlayer(scheme: "nplayer", request: request)
                }
            }
            Button("复制播放链接") {
                UIPasteboard.general.string = request.url.absoluteString
            }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.title3)
                .frame(width: 38, height: 38)
                .liquidGlassCircle(interactive: true)
        }
        .tint(.white)
    }
    #endif

    private var sleepExpiredModal: some View {
        ZStack {
            Color.black.opacity(0.48)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(CineTheme.accentCyan)

                Text("睡眠定时已结束")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)

                Text("已为你自动暂停播放并保存当前观看进度。")
                    .font(.subheadline)
                    .foregroundStyle(CineTheme.textSecondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showSleepExpiredNotice = false
                        }
                        resumePlaybackTrigger = UUID()
                    } label: {
                        Text("继续观看")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showSleepExpiredNotice = false
                        dismissPlayer()
                    } label: {
                        Text("退出播放器")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(26)
            .frame(maxWidth: 360)
            .liquidGlassCard(cornerRadius: 24, tint: CineTheme.bgElevated, tintOpacity: 0.55)
        }
    }

    // MARK: - Actions & Seamless Switching

    private func resolveMediaItem(id: String) -> MediaItem? {
        if let raw = store.items.first(where: { $0.id == id }) {
            return raw
        }
        return store.displayItems.first(where: { $0.id == id })
    }

    private func persistProgress(for req: PlaybackRequest, position: Double, duration: Double) {
        guard duration > 10, position > 0 else { return }
        let effectiveItemID = req.mediaItemID ?? (req.mediaKey.hasPrefix("raw_") ? req.mediaKey : nil)
        store.saveProgress(
            mediaKey: req.mediaKey,
            mediaItemID: effectiveItemID,
            episodeID: req.episodeID,
            position: position,
            duration: duration
        )
    }

    private func flushActiveProgressBeforeSwitch() {
        let activeReq = trackedRequest ?? request
        if totalDuration > 10 && currentPlaybackTime > 0 {
            persistProgress(for: activeReq, position: currentPlaybackTime, duration: totalDuration)
        }
    }

    private func dismissPlayer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        flushActiveProgressBeforeSwitch()
        store.activePlayback = nil
        dismiss()
    }

    private func playNextTarget() {
        guard let target = nextTarget else { return }
        flushActiveProgressBeforeSwitch()
        Task {
            switch target {
            case .episode(let item, let nextEp):
                await store.play(item: item, episode: nextEp)
            case .movieInstallment(let nextMovie):
                await store.play(item: nextMovie, episode: nil)
            case .rawFile(let nextFile, let siblings, let source):
                await store.playRemoteFile(nextFile, inFolderFiles: siblings, from: source)
            }
        }
    }

    private func switchToEpisode(_ ep: EpisodeItem) {
        guard let itemID = request.mediaItemID,
              let parentItem = resolveMediaItem(id: itemID) else {
            return
        }
        flushActiveProgressBeforeSwitch()
        Task {
            await store.play(item: parentItem, episode: ep)
        }
    }

    private func switchToMovie(_ movie: MediaItem) {
        flushActiveProgressBeforeSwitch()
        Task {
            await store.play(item: movie, episode: nil)
        }
    }

    private func switchToRawFile(_ file: RemoteFileItem) {
        let sourceID = request.rawSourceID ?? file.sourceID
        guard let source = store.sources.first(where: { $0.id == sourceID }) else { return }
        let videos = request.rawSiblingFiles.filter(\.isVideoFile)
        let siblings = videos.isEmpty ? request.rawSiblingFiles : videos
        flushActiveProgressBeforeSwitch()
        Task {
            await store.playRemoteFile(file, inFolderFiles: siblings, from: source)
        }
    }

    private func handlePlaybackEnded() {
        if sleepTimerOption == .endOfEpisode {
            sleepTimerOption = .off
            sleepRemainingSeconds = nil
            dismissPlayer()
            return
        }
        guard store.settings.autoPlayNextEpisode else { return }
        playNextTarget()
    }

    private func applySleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        showSleepExpiredNotice = false
        sleepTimerOption = option

        guard let durationSecs = option.durationSeconds else {
            sleepRemainingSeconds = nil
            return
        }

        sleepRemainingSeconds = durationSecs
        sleepTimerTask = Task { @MainActor in
            var remaining = durationSecs
            while remaining > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                remaining -= 1
                sleepRemainingSeconds = remaining
            }
            guard !Task.isCancelled else { return }
            sleepTimerOption = .off
            sleepRemainingSeconds = nil
            flushActiveProgressBeforeSwitch()
            pausePlaybackTrigger = UUID()
            withAnimation(.easeInOut(duration: 0.22)) {
                showSleepExpiredNotice = true
            }
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}

// MARK: - Shared Skip Intro Pill Subview

private func skipIntroPillButton(
    skipSeconds: Int,
    onSkip: @escaping () -> Void,
    onDismissPill: @escaping () -> Void
) -> some View {
    HStack(spacing: 2) {
        Button(action: onSkip) {
            HStack(spacing: 6) {
                Image(systemName: "forward.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CineTheme.accentCyan)
                Text("跳过片头 +\(skipSeconds)s")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)

        Button(action: onDismissPill) {
            Image(systemName: "xmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.trailing, 14)
                .padding(.leading, 6)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }
    .liquidGlassPill(prominent: false, interactive: true)
}

#if canImport(MobileVLCKit)
// MARK: - MobileVLCKit Full Codec Engine (MKV / HDR / ASS / Multi-Audio)
private struct TrackOption: Identifiable, Hashable {
    let id: Int32
    let name: String
}

@MainActor
private final class VLCPlayerController: NSObject, ObservableObject {
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var isBufferStalled = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var audioTracks: [TrackOption] = []
    @Published var subtitleTracks: [TrackOption] = []
    @Published var selectedAudioTrack: Int32 = -1
    @Published var selectedSubtitleTrack: Int32 = -1
    @Published var aspectPreset: PlayerAspectPreset = .fit
    @Published var subtitleDelaySeconds: Double = 0.0
    @Published var audioDelaySeconds: Double = 0.0
    @Published var volumeBoostPercent: Int = 100
    @Published var errorMessage: String?

    let player = VLCMediaPlayer()

    private let remoteBridge = PlayerRemoteCommandBridge()

    private var pendingStartTime: Double = 0
    private var didSeekInitialTime = false
    private var didRefreshTracksOnce = false
    private var didSecondaryTrackRefresh = false
    private var didReportEndedForActiveRequest = false
    private var lastSavedTick: Double = -10
    private var lastTimeUIUpdate: Date = .distantPast
    private var lastSeekTimestamp: Date = .distantPast
    private var pendingSeekTarget: Double?
    private var seekWatchdogTask: Task<Void, Never>?
    private var isStopped = false
    private var mediaGeneration: UInt64 = 0

    private var isTemporaryBoostActive = false
    private var activeBoostRate: Float = 2.0
    private var savedRateBeforeBoost: Float = 1.0
    private var lastViewportBounds: CGSize = .zero

    private var activeRequest: PlaybackRequest?
    private var activeSettings: AppSettings?
    private weak var activeDrawable: UIView?
    private var onProgress: ((PlaybackRequest, Double, Double) -> Void)?
    private var onEnded: (() -> Void)?
    private var onNextTrackCommand: (() -> Void)?

    override init() {
        super.init()
        player.delegate = self
    }

    private var effectivePlaybackRate: Float {
        isTemporaryBoostActive ? activeBoostRate : playbackRate
    }

    func start(
        request: PlaybackRequest,
        settings: AppSettings,
        drawable: UIView,
        hasNextItem: Bool,
        onProgress: @escaping (PlaybackRequest, Double, Double) -> Void,
        onEnded: @escaping () -> Void,
        onNextTrackCommand: @escaping () -> Void
    ) {
        self.isStopped = false
        self.mediaGeneration &+= 1
        self.activeRequest = request
        self.activeSettings = settings
        self.activeDrawable = drawable
        self.onProgress = onProgress
        self.onEnded = onEnded
        self.onNextTrackCommand = onNextTrackCommand
        self.didReportEndedForActiveRequest = false
        self.pendingStartTime = request.startTime
        self.didSeekInitialTime = request.startTime <= 5
        self.didRefreshTracksOnce = false
        self.didSecondaryTrackRefresh = false
        self.lastSavedTick = -10
        self.lastTimeUIUpdate = .distantPast
        self.lastSeekTimestamp = .distantPast
        self.pendingSeekTarget = nil
        self.isBufferStalled = false
        self.isBuffering = true
        self.errorMessage = nil
        self.currentTime = request.startTime > 5 ? request.startTime : 0
        self.duration = 0
        self.isTemporaryBoostActive = false
        self.playbackRate = Float(settings.defaultPlaybackRate)
        self.savedRateBeforeBoost = self.playbackRate

        configureRemoteCommands(hasNextItem: hasNextItem)
        syncNowPlaying()

        player.drawable = drawable
        loadMedia(request: request, settings: settings, startTime: request.startTime)
        startSeekWatchdog()
    }

    func switchMedia(
        request newRequest: PlaybackRequest,
        settings: AppSettings,
        hasNextItem: Bool,
        onProgress: @escaping (PlaybackRequest, Double, Double) -> Void,
        onEnded: @escaping () -> Void,
        onNextTrackCommand: @escaping () -> Void
    ) {
        guard !isStopped else { return }
        guard activeRequest?.id != newRequest.id else {
            updateCallbacks(
                hasNextItem: hasNextItem,
                onProgress: onProgress,
                onEnded: onEnded,
                onNextTrackCommand: onNextTrackCommand
            )
            return
        }

        // Persist previous item progress before replacing activeRequest
        if let prevReq = activeRequest,
           !didReportEndedForActiveRequest,
           duration > 10,
           currentTime > 0 {
            self.onProgress?(prevReq, currentTime, duration)
        }

        cancelSeekWatchdog()
        mediaGeneration &+= 1
        let generation = mediaGeneration

        self.activeRequest = newRequest
        self.activeSettings = settings
        self.onProgress = onProgress
        self.onEnded = onEnded
        self.onNextTrackCommand = onNextTrackCommand
        self.didReportEndedForActiveRequest = false
        self.pendingStartTime = newRequest.startTime
        self.didSeekInitialTime = newRequest.startTime <= 5
        self.didRefreshTracksOnce = false
        self.didSecondaryTrackRefresh = false
        self.lastSavedTick = -10
        self.lastTimeUIUpdate = .distantPast
        self.lastSeekTimestamp = .distantPast
        self.pendingSeekTarget = nil
        self.isTemporaryBoostActive = false
        self.currentTime = newRequest.startTime > 5 ? newRequest.startTime : 0
        self.duration = 0
        self.audioTracks = []
        self.subtitleTracks = []
        self.selectedAudioTrack = -1
        self.selectedSubtitleTrack = -1
        self.subtitleDelaySeconds = 0
        self.audioDelaySeconds = 0
        self.errorMessage = nil
        self.isBufferStalled = false
        self.isBuffering = true
        self.isPlaying = false

        remoteBridge.setNextTrackEnabled(hasNextItem)
        syncNowPlaying()

        let mediaPlayer = self.player
        mediaPlayer.delegate = nil
        Task { [weak self] in
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    mediaPlayer.stop()
                    continuation.resume()
                }
            }
            guard let self, !self.isStopped, self.mediaGeneration == generation else { return }
            self.player.delegate = self
            if let drawable = self.activeDrawable {
                self.player.drawable = drawable
            }
            self.loadMedia(request: newRequest, settings: settings, startTime: newRequest.startTime)
            self.startSeekWatchdog()
        }
    }

    func updateCallbacks(
        hasNextItem: Bool,
        onProgress: @escaping (PlaybackRequest, Double, Double) -> Void,
        onEnded: @escaping () -> Void,
        onNextTrackCommand: @escaping () -> Void
    ) {
        self.onProgress = onProgress
        self.onEnded = onEnded
        self.onNextTrackCommand = onNextTrackCommand
        remoteBridge.setNextTrackEnabled(hasNextItem)
    }

    private func configureRemoteCommands(hasNextItem: Bool) {
        remoteBridge.onPlay = { [weak self] in
            self?.playExplicitly()
        }
        remoteBridge.onPause = { [weak self] in
            self?.pauseExplicitly()
        }
        remoteBridge.onTogglePlayPause = { [weak self] in
            self?.togglePlayPause()
        }
        remoteBridge.onSkip = { [weak self] delta in
            self?.skip(by: delta)
        }
        remoteBridge.onSeek = { [weak self] position in
            self?.seek(to: position)
        }
        remoteBridge.onNextTrack = { [weak self] in
            self?.onNextTrackCommand?()
        }
        remoteBridge.activate(hasNextTrack: hasNextItem)
    }

    private func syncNowPlaying() {
        guard let req = activeRequest, !isStopped else { return }
        remoteBridge.updateNowPlaying(
            title: req.title,
            subtitle: req.subtitle,
            elapsed: currentTime,
            duration: duration,
            rate: effectivePlaybackRate,
            isPlaying: isPlaying
        )
    }

    private func loadMedia(request: PlaybackRequest, settings: AppSettings, startTime: Double) {
        let resolvedURL = Self.embedBasicAuthIfNeeded(url: request.url, headers: request.headers)
        let media = VLCMedia(url: resolvedURL)

        let cachingMs = Int(min(max(settings.startupBufferSeconds, 0.8), 8.0) * 1000)
        var options: [String: Any] = [
            "network-caching": cachingMs,
            "http-reconnect": true,
            "clock-jitter": 0
        ]
        if startTime > 5 {
            options["start-time"] = Int(startTime)
        }
        if let ua = request.headers["User-Agent"], !ua.isEmpty {
            options["http-user-agent"] = ua
        }
        if let referer = request.headers["Referer"], !referer.isEmpty {
            options["http-referrer"] = referer
        }
        if settings.hardwareDecode {
            options["videotoolbox"] = true
        }
        media.addOptions(options)

        player.media = media
        player.play()
        if effectivePlaybackRate != 1.0 {
            player.rate = effectivePlaybackRate
        }

        // Attach discovered external subtitles (.srt / .ass / .vtt)
        for (idx, sub) in request.externalSubtitles.enumerated() {
            let subURL = Self.embedBasicAuthIfNeeded(url: sub.url, headers: sub.headers)
            player.addPlaybackSlave(subURL, type: .subtitle, enforce: idx == 0)
        }
    }

    func retryCurrentPosition() {
        guard let request = activeRequest, let settings = activeSettings, !isStopped else { return }
        let resumeAt = max(0, currentTime)
        cancelSeekWatchdog()
        mediaGeneration &+= 1
        let generation = mediaGeneration
        isBufferStalled = false
        isBuffering = true
        errorMessage = nil
        didRefreshTracksOnce = false
        didSecondaryTrackRefresh = false
        pendingStartTime = resumeAt
        didSeekInitialTime = resumeAt <= 5
        pendingSeekTarget = resumeAt > 5 ? resumeAt : nil
        lastSeekTimestamp = Date()

        let mediaPlayer = self.player
        mediaPlayer.delegate = nil
        Task { [weak self] in
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    mediaPlayer.stop()
                    continuation.resume()
                }
            }
            guard let self, !self.isStopped, self.mediaGeneration == generation else { return }
            self.player.delegate = self
            if let drawable = self.activeDrawable {
                self.player.drawable = drawable
            }
            self.loadMedia(request: request, settings: settings, startTime: resumeAt)
            self.startSeekWatchdog()
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        mediaGeneration &+= 1
        cancelSeekWatchdog()
        remoteBridge.teardown()

        if let req = activeRequest,
           !didReportEndedForActiveRequest,
           duration > 10,
           currentTime > 0 {
            onProgress?(req, currentTime, duration)
        }
        onProgress = nil
        onEnded = nil
        onNextTrackCommand = nil
        player.delegate = nil
        player.drawable = nil

        // Stop off the main thread so a stalled network stream never blocks dismissing the player
        let mediaPlayer = self.player
        DispatchQueue.global(qos: .userInitiated).async {
            mediaPlayer.stop()
        }
    }

    func playExplicitly() {
        guard !isStopped else { return }
        if !player.isPlaying {
            player.play()
            if effectivePlaybackRate != 1.0 {
                player.rate = effectivePlaybackRate
            }
            isPlaying = true
            syncNowPlaying()
        }
    }

    func pauseExplicitly() {
        guard !isStopped else { return }
        if player.isPlaying || isPlaying {
            player.pause()
            isPlaying = false
            isBuffering = false
            isBufferStalled = false
            cancelSeekWatchdog()
            syncNowPlaying()
        }
    }

    func togglePlayPause() {
        if player.isPlaying {
            pauseExplicitly()
        } else {
            playExplicitly()
        }
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : max(duration, seconds)
        let clamped = max(0, min(seconds, upper))
        let safeMs = min(clamped * 1000.0, Double(Int32.max - 1000))
        pendingSeekTarget = clamped
        lastSeekTimestamp = Date()
        currentTime = clamped
        isBufferStalled = false

        let shouldShowBuffering = player.isPlaying || isPlaying
        isBuffering = shouldShowBuffering
        player.time = VLCTime(int: Int32(safeMs))
        syncNowPlaying()

        if shouldShowBuffering {
            startSeekWatchdog()
        } else {
            cancelSeekWatchdog()
        }
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        savedRateBeforeBoost = rate
        if !isTemporaryBoostActive {
            player.rate = rate
        }
        syncNowPlaying()
    }

    func setTemporarySpeedBoost(active: Bool, rate: Float) {
        if active {
            guard !isTemporaryBoostActive else { return }
            savedRateBeforeBoost = playbackRate
            activeBoostRate = max(1.25, rate)
            isTemporaryBoostActive = true
            if player.isPlaying || isPlaying {
                player.rate = activeBoostRate
            }
            syncNowPlaying()
        } else {
            guard isTemporaryBoostActive else { return }
            isTemporaryBoostActive = false
            if player.isPlaying || isPlaying {
                player.rate = savedRateBeforeBoost
            }
            syncNowPlaying()
        }
    }

    func selectAudioTrack(_ index: Int32) {
        player.currentAudioTrackIndex = index
        selectedAudioTrack = index
    }

    func selectSubtitleTrack(_ index: Int32) {
        player.currentVideoSubTitleIndex = index
        selectedSubtitleTrack = index
    }

    func setSubtitleDelay(_ seconds: Double) {
        let clamped = min(max(seconds, -10.0), 10.0)
        subtitleDelaySeconds = clamped
        player.currentVideoSubTitleDelay = Int((clamped * 1_000_000.0).rounded())
    }

    func setAudioDelay(_ seconds: Double) {
        let clamped = min(max(seconds, -10.0), 10.0)
        audioDelaySeconds = clamped
        player.currentAudioPlaybackDelay = Int((clamped * 1_000_000.0).rounded())
    }

    func setVolumeBoost(_ percent: Int) {
        let clamped = min(max(percent, 50), 200)
        volumeBoostPercent = clamped
        player.audio?.volume = Int32(clamped)
    }

    func setAspectPreset(_ preset: PlayerAspectPreset, in bounds: CGSize) {
        aspectPreset = preset
        if bounds.width > 0 && bounds.height > 0 {
            lastViewportBounds = bounds
        }
        applyAspectRatio(for: preset, bounds: lastViewportBounds)
    }

    func updateViewportBounds(_ bounds: CGSize) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        lastViewportBounds = bounds
        if aspectPreset == .fill {
            applyAspectRatio(for: .fill, bounds: bounds)
        }
    }

    private func applyAspectRatio(for preset: PlayerAspectPreset, bounds: CGSize) {
        if let ratio = preset.vlcAspectRatioString(for: bounds) {
            ratio.withCString { cStr in
                player.videoAspectRatio = UnsafeMutablePointer(mutating: cStr)
            }
        } else {
            player.videoAspectRatio = nil
        }
    }

    private func reapplyActiveOutputEnhancements() {
        applyAspectRatio(for: aspectPreset, bounds: lastViewportBounds)
        player.audio?.volume = Int32(volumeBoostPercent)
        if abs(subtitleDelaySeconds) > 0.001 {
            player.currentVideoSubTitleDelay = Int((subtitleDelaySeconds * 1_000_000.0).rounded())
        }
        if abs(audioDelaySeconds) > 0.001 {
            player.currentAudioPlaybackDelay = Int((audioDelaySeconds * 1_000_000.0).rounded())
        }
        if abs(effectivePlaybackRate - 1.0) > 0.001 {
            player.rate = effectivePlaybackRate
        }
    }

    func refreshTracks() {
        let audioIds = player.audioTrackIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        let audioNames = player.audioTrackNames.compactMap { $0 as? String }
        if !audioIds.isEmpty {
            audioTracks = zip(audioIds, audioNames).map { TrackOption(id: $0, name: $1) }
            selectedAudioTrack = player.currentAudioTrackIndex
        }

        let subIds = player.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        let subNames = player.videoSubTitlesNames.compactMap { $0 as? String }
        if !subIds.isEmpty {
            subtitleTracks = zip(subIds, subNames).map { TrackOption(id: $0, name: $1) }
            selectedSubtitleTrack = player.currentVideoSubTitleIndex
        }
    }

    private func startSeekWatchdog() {
        cancelSeekWatchdog()
        seekWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !self.isStopped, self.isBuffering, self.errorMessage == nil else { return }
                self.isBufferStalled = true
            }
        }
    }

    private func cancelSeekWatchdog() {
        seekWatchdogTask?.cancel()
        seekWatchdogTask = nil
    }

    private static func embedBasicAuthIfNeeded(url: URL, headers: [String: String]) -> URL {
        guard let auth = headers["Authorization"],
              auth.lowercased().hasPrefix("basic ") else {
            return url
        }
        let encoded = String(auth.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        guard let data = Data(base64Encoded: encoded),
              let decoded = String(data: data, encoding: .utf8),
              let colon = decoded.firstIndex(of: ":") else {
            return url
        }
        let user = String(decoded[..<colon])
        let pass = String(decoded[decoded.index(after: colon)...])
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        comps.user = user
        comps.password = pass
        return comps.url ?? url
    }
}

extension VLCPlayerController: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.isStopped else { return }
            switch self.player.state {
            case .playing:
                self.isPlaying = true
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
                self.errorMessage = nil
                self.reapplyActiveOutputEnhancements()
                if !self.didRefreshTracksOnce {
                    self.didRefreshTracksOnce = true
                    self.refreshTracks()
                }
                if !self.didSeekInitialTime && self.pendingStartTime > 8 {
                    self.didSeekInitialTime = true
                    let pos = Double(self.player.time.intValue) / 1000.0
                    if pos < 3 {
                        self.seek(to: self.pendingStartTime)
                    }
                }
                self.syncNowPlaying()
            case .paused:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
                self.syncNowPlaying()
            case .buffering, .opening:
                self.isBuffering = true
                if self.seekWatchdogTask == nil {
                    self.startSeekWatchdog()
                }
            case .ended:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.isTemporaryBoostActive = false
                self.cancelSeekWatchdog()
                self.didReportEndedForActiveRequest = true
                if self.duration > 10, let req = self.activeRequest {
                    self.onProgress?(req, self.duration, self.duration)
                }
                self.syncNowPlaying()
                self.onEnded?()
            case .error:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
                self.errorMessage = "视频流加载失败，请检查网络、Token 是否过期，或尝试通过右上角菜单调用外部播放器。"
                self.syncNowPlaying()
            default:
                break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.isStopped else { return }
            let now = Date()
            guard now.timeIntervalSince(self.lastTimeUIUpdate) >= 0.25 else { return }

            let posMs = Double(self.player.time.intValue)
            let durMs = Double(self.player.media?.length.intValue ?? 0)
            let pos = max(0, posMs / 1000.0)
            let dur = max(0, durMs / 1000.0)

            // Ignore stale frames emitted shortly after a large seek so the scrubber doesn't snap back
            if let target = self.pendingSeekTarget {
                let elapsedSinceSeek = now.timeIntervalSince(self.lastSeekTimestamp)
                if elapsedSinceSeek < 0.8 && abs(pos - target) > 3.0 {
                    return
                }
                self.pendingSeekTarget = nil
            }

            self.lastTimeUIUpdate = now
            self.currentTime = pos
            let didDiscoverDuration = (self.duration <= 0 && dur > 0)
            if dur > 0 {
                self.duration = dur
            }
            self.isBuffering = false
            self.isBufferStalled = false
            self.cancelSeekWatchdog()

            if !self.didSecondaryTrackRefresh && pos >= 2.0 {
                self.didSecondaryTrackRefresh = true
                if !self.didRefreshTracksOnce || self.audioTracks.isEmpty || self.subtitleTracks.isEmpty {
                    self.didRefreshTracksOnce = true
                    self.refreshTracks()
                }
            }

            if didDiscoverDuration {
                self.syncNowPlaying()
            }

            if self.duration > 10 && abs(pos - self.lastSavedTick) >= 5 {
                self.lastSavedTick = pos
                if let req = self.activeRequest {
                    self.onProgress?(req, pos, self.duration)
                }
                self.syncNowPlaying()
            }
        }
    }
}

private struct VLCVideoSurfaceView: UIViewRepresentable {
    let onSurfaceReady: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        // Critical: prevent MobileVLCKit's internal OpenGL/Metal view from swallowing SwiftUI taps
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async {
            onSurfaceReady(view)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

private struct VLCFullPlayerView: View {
    let request: PlaybackRequest
    let title: String
    let settings: AppSettings
    let nextTargetLabel: String?
    let playlistMode: PlayerPlaylistMode?
    let sleepTimerOption: SleepTimerOption
    let sleepRemainingSeconds: Int?
    let pauseTrigger: UUID
    let resumeTrigger: UUID
    let onDismiss: () -> Void
    let onNextItem: () -> Void
    let onSelectEpisode: (EpisodeItem) -> Void
    let onSelectMovie: (MediaItem) -> Void
    let onSelectRawFile: (RemoteFileItem) -> Void
    let onSelectSleepTimer: (SleepTimerOption) -> Void
    let onOpenExternal: (String) -> Void
    let onProgress: (PlaybackRequest, Double, Double) -> Void
    let onEnded: () -> Void

    @StateObject private var controller = VLCPlayerController()
    @State private var showControls = true
    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var didStart = false
    @State private var hideWorkItem: DispatchWorkItem?

    // Pro Player Enhancements State
    @State private var gestureFeedback: GestureFeedback?
    @State private var isLocked = false
    @State private var showLockedUnlockPill = false
    @State private var lockPillHideWorkItem: DispatchWorkItem?
    @State private var showPlaylistDrawer = false
    @State private var showSettingsPopover = false
    @State private var skipIntroDismissed = false

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    private var hasActiveSettingsAdjustment: Bool {
        controller.aspectPreset != .fit
            || abs(controller.subtitleDelaySeconds) > 0.01
            || abs(controller.audioDelaySeconds) > 0.01
            || controller.volumeBoostPercent != 100
            || sleepTimerOption != .off
    }

    private var shouldShowSkipIntroPill: Bool {
        let skipSec = settings.skipIntroSeconds
        guard !skipIntroDismissed,
              !isLocked,
              !showPlaylistDrawer,
              !showSettingsPopover,
              controller.errorMessage == nil,
              skipSec > 0,
              controller.duration > 300 else {
            return false
        }
        let upperBound = max(120.0, Double(skipSec) + 60.0)
        return controller.currentTime >= 3.0 && controller.currentTime <= upperBound
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                VLCVideoSurfaceView { surface in
                    guard !didStart else { return }
                    didStart = true
                    controller.updateViewportBounds(geo.size)
                    controller.start(
                        request: request,
                        settings: settings,
                        drawable: surface,
                        hasNextItem: nextTargetLabel != nil,
                        onProgress: onProgress,
                        onEnded: onEnded,
                        onNextTrackCommand: onNextItem
                    )
                    scheduleAutoHide()
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)

                // Dedicated UIKit full-screen gesture layer (alpha = 1.0, clear, center-tap regression guarded)
                PlayerGestureView(
                    isLocked: isLocked,
                    isPlaying: controller.isPlaying,
                    currentTime: isScrubbing ? scrubPosition : controller.currentTime,
                    duration: controller.duration,
                    doubleTapSeekSeconds: settings.doubleTapSeekSeconds,
                    longPressRate: settings.longPressPlaybackRate,
                    onSingleTap: {
                        handleSingleTap()
                    },
                    onDoubleTapTogglePlay: {
                        controller.togglePlayPause()
                        if showControls {
                            scheduleAutoHide()
                        }
                    },
                    onDoubleTapSeek: { deltaSeconds in
                        controller.skip(by: deltaSeconds)
                        if showControls {
                            scheduleAutoHide()
                        }
                    },
                    onHorizontalScrubChanged: { targetTime, _ in
                        if !isScrubbing {
                            isScrubbing = true
                            hideWorkItem?.cancel()
                        }
                        scrubPosition = targetTime
                    },
                    onHorizontalScrubEnded: { finalTime in
                        isScrubbing = false
                        controller.seek(to: finalTime)
                        if showControls {
                            scheduleAutoHide()
                        }
                    },
                    onLongPressSpeedChanged: { active in
                        controller.setTemporarySpeedBoost(
                            active: active,
                            rate: Float(settings.longPressPlaybackRate)
                        )
                    },
                    onFeedback: { feedback in
                        gestureFeedback = feedback
                    }
                )
                .ignoresSafeArea()

                // Floating Gesture Feedback HUD (strictly .allowsHitTesting(false))
                PlayerGestureHUDView(feedback: gestureFeedback)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                // Buffering status HUD (strictly .allowsHitTesting(false))
                if controller.isBuffering && controller.errorMessage == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text(controller.isBufferStalled ? "缓冲较慢，可使用上方「重连」或切换外部播放器" : "正在缓冲视频流...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(.center)
                    }
                    .padding(22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .allowsHitTesting(false)
                }

                if let errorMessage = controller.errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.yellow)
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        HStack(spacing: 12) {
                            Button("重试") {
                                controller.retryCurrentPosition()
                                scheduleAutoHide()
                            }
                            .buttonStyle(.bordered)
                            Button("返回") {
                                onDismiss()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if showControls && !isLocked {
                    controlsOverlay(size: geo.size)
                        .transition(.opacity)
                }

                if showSettingsPopover && !isLocked {
                    PlayerSettingsPopover(
                        subtitleDelaySeconds: Binding(
                            get: { controller.subtitleDelaySeconds },
                            set: { controller.setSubtitleDelay($0) }
                        ),
                        audioDelaySeconds: Binding(
                            get: { controller.audioDelaySeconds },
                            set: { controller.setAudioDelay($0) }
                        ),
                        aspectPreset: Binding(
                            get: { controller.aspectPreset },
                            set: { controller.setAspectPreset($0, in: geo.size) }
                        ),
                        volumeBoostPercent: Binding(
                            get: { controller.volumeBoostPercent },
                            set: { controller.setVolumeBoost($0) }
                        ),
                        sleepTimerOption: sleepTimerOption,
                        sleepRemainingSeconds: sleepRemainingSeconds,
                        supportsVLCEnhancements: true,
                        onSelectSleepTimer: onSelectSleepTimer,
                        onClose: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showSettingsPopover = false
                            }
                            scheduleAutoHide()
                        }
                    )
                    .transition(.opacity)
                }

                if showPlaylistDrawer && !isLocked, let mode = playlistMode {
                    PlayerPlaylistDrawer(
                        mode: mode,
                        request: request,
                        onClose: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                showPlaylistDrawer = false
                            }
                            scheduleAutoHide()
                        },
                        onSelectEpisode: { ep in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                showPlaylistDrawer = false
                            }
                            onSelectEpisode(ep)
                        },
                        onSelectMovie: { movie in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                showPlaylistDrawer = false
                            }
                            onSelectMovie(movie)
                        },
                        onSelectRawFile: { file in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                showPlaylistDrawer = false
                            }
                            onSelectRawFile(file)
                        }
                    )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            // Mid-left Screen Lock / Unlock button (tight bounds so center taps stay completely unobstructed)
            .overlay(alignment: .leading) {
                lockScreenButtonOverlay
            }
            // Bottom-leading Skip Intro Pill (tight bounds so center taps stay completely unobstructed)
            .overlay(alignment: .bottomLeading) {
                if shouldShowSkipIntroPill {
                    skipIntroPillButton(
                        skipSeconds: settings.skipIntroSeconds,
                        onSkip: {
                            skipIntroDismissed = true
                            let target = min(
                                controller.currentTime + Double(settings.skipIntroSeconds),
                                max(controller.duration - 1.0, 0)
                            )
                            controller.seek(to: target)
                            if showControls {
                                scheduleAutoHide()
                            }
                        },
                        onDismissPill: {
                            withAnimation(.easeOut(duration: 0.18)) {
                                skipIntroDismissed = true
                            }
                        }
                    )
                    .padding(.leading, 26)
                    .padding(.bottom, showControls ? 124 : 38)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .onChange(of: geo.size) { _, newSize in
                controller.updateViewportBounds(newSize)
            }
            // Seamless in-place item switching without dismissing fullScreenCover
            .onChange(of: request.id) { _, _ in
                skipIntroDismissed = false
                isScrubbing = false
                gestureFeedback = nil
                if didStart {
                    controller.updateViewportBounds(geo.size)
                    controller.switchMedia(
                        request: request,
                        settings: settings,
                        hasNextItem: nextTargetLabel != nil,
                        onProgress: onProgress,
                        onEnded: onEnded,
                        onNextTrackCommand: onNextItem
                    )
                    if showControls && !isLocked {
                        scheduleAutoHide()
                    }
                }
            }
            .onChange(of: nextTargetLabel) { _, updatedLabel in
                controller.updateCallbacks(
                    hasNextItem: updatedLabel != nil,
                    onProgress: onProgress,
                    onEnded: onEnded,
                    onNextTrackCommand: onNextItem
                )
            }
        }
        .onChange(of: pauseTrigger) { _, _ in
            controller.pauseExplicitly()
        }
        .onChange(of: resumeTrigger) { _, _ in
            controller.playExplicitly()
            scheduleAutoHide()
        }
        .onChange(of: controller.isBuffering) { _, buffering in
            if buffering {
                hideWorkItem?.cancel()
            } else if showControls && !isLocked {
                scheduleAutoHide()
            }
        }
        .onChange(of: controller.isBufferStalled) { _, stalled in
            if stalled && !isLocked {
                hideWorkItem?.cancel()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showControls = true
                }
            }
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing && showControls && !controller.isBuffering && !isLocked {
                scheduleAutoHide()
            } else if !playing {
                hideWorkItem?.cancel()
            }
        }
        .onDisappear {
            hideWorkItem?.cancel()
            lockPillHideWorkItem?.cancel()
            isScrubbing = false
            controller.stop()
        }
    }

    // MARK: - Lock Button & Single-Tap Dispatch

    @ViewBuilder
    private var lockScreenButtonOverlay: some View {
        if isLocked {
            if showLockedUnlockPill {
                Button {
                    let impact = UIImpactFeedbackGenerator(style: .light)
                    impact.impactOccurred()
                    lockPillHideWorkItem?.cancel()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isLocked = false
                        showLockedUnlockPill = false
                        showControls = true
                    }
                    scheduleAutoHide()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "lock.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(CineTheme.accentCyan)
                        Text("点击解锁")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .liquidGlassPill(prominent: false, interactive: true)
                }
                .tint(.white)
                .padding(.leading, 24)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        } else if showControls && !showPlaylistDrawer && !showSettingsPopover {
            Button {
                let impact = UIImpactFeedbackGenerator(style: .light)
                impact.impactOccurred()
                hideWorkItem?.cancel()
                withAnimation(.easeInOut(duration: 0.2)) {
                    isLocked = true
                    showControls = false
                    showPlaylistDrawer = false
                    showSettingsPopover = false
                    showLockedUnlockPill = true
                }
                scheduleLockPillAutoHide()
            } label: {
                Image(systemName: "lock.open.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .liquidGlassCircle(interactive: true)
            }
            .tint(.white)
            .padding(.leading, 24)
            .transition(.opacity)
        }
    }

    private func handleSingleTap() {
        if isLocked {
            withAnimation(.easeInOut(duration: 0.18)) {
                showLockedUnlockPill.toggle()
            }
            if showLockedUnlockPill {
                scheduleLockPillAutoHide()
            } else {
                lockPillHideWorkItem?.cancel()
            }
            return
        }

        if showPlaylistDrawer || showSettingsPopover {
            withAnimation(.easeInOut(duration: 0.2)) {
                showPlaylistDrawer = false
                showSettingsPopover = false
            }
            scheduleAutoHide()
            return
        }

        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            controller.refreshTracks()
            scheduleAutoHide()
        } else {
            hideWorkItem?.cancel()
        }
    }

    private func scheduleLockPillAutoHide() {
        lockPillHideWorkItem?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.22)) {
                showLockedUnlockPill = false
            }
        }
        lockPillHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    // MARK: - Main Controls Overlay (Keep empty regions pass-through for center-tap guard)

    private func controlsOverlay(size: CGSize) -> some View {
        VStack {
            // Top bar
            HStack(spacing: 10) {
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.title3.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text("VLC 全能内核 · \(String(format: "%.2gx", controller.playbackRate))")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.76))

                        if sleepTimerOption == .endOfEpisode {
                            Label("播完即停", systemImage: "moon.zzz.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(CineTheme.accentCyan)
                        } else if let remaining = sleepRemainingSeconds, remaining > 0 {
                            Label(formatPlayerClock(Double(remaining)), systemImage: "moon.zzz.fill")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(CineTheme.accentCyan)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let nextTargetLabel {
                    Button {
                        onNextItem()
                    } label: {
                        Label(nextTargetLabel, systemImage: "forward.end.fill")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                if controller.isBufferStalled {
                    Button {
                        controller.retryCurrentPosition()
                    } label: {
                        Label("重连", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                    }
                    .tint(.white)
                }

                if let mode = playlistMode {
                    Button {
                        hideWorkItem?.cancel()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            showSettingsPopover = false
                            showPlaylistDrawer.toggle()
                        }
                    } label: {
                        Label(mode.buttonTitle, systemImage: mode.systemImage)
                            .font(.caption.weight(.semibold))
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                // Speed picker
                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button {
                            controller.setRate(rate)
                        } label: {
                            HStack {
                                Text(String(format: "%.2gx", rate))
                                if abs(controller.playbackRate - rate) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(String(format: "%.2gx", controller.playbackRate))
                        .font(.caption.weight(.bold))
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassPill(prominent: false, interactive: true)
                }
                .tint(.white)

                // Audio track picker
                if !controller.audioTracks.isEmpty {
                    Menu {
                        ForEach(controller.audioTracks) { track in
                            Button {
                                controller.selectAudioTrack(track.id)
                            } label: {
                                HStack {
                                    Text(track.name)
                                    if controller.selectedAudioTrack == track.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("音轨", systemImage: "waveform")
                            .font(.caption.weight(.semibold))
                            .fixedSize()
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                // Subtitle track picker
                if !controller.subtitleTracks.isEmpty {
                    Menu {
                        ForEach(controller.subtitleTracks) { track in
                            Button {
                                controller.selectSubtitleTrack(track.id)
                            } label: {
                                HStack {
                                    Text(track.name)
                                    if controller.selectedSubtitleTrack == track.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("字幕", systemImage: "captions.bubble")
                            .font(.caption.weight(.semibold))
                            .fixedSize()
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                // Quick Fit/Fill toggle
                Button {
                    let nextPreset: PlayerAspectPreset = (controller.aspectPreset == .fit) ? .fill : .fit
                    controller.setAspectPreset(nextPreset, in: size)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: controller.aspectPreset == .fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.white)

                // Pro Settings Popover (Sync Delay / Aspect / Volume Boost / Sleep Timer)
                Button {
                    hideWorkItem?.cancel()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showPlaylistDrawer = false
                        showSettingsPopover.toggle()
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(hasActiveSettingsAdjustment ? CineTheme.accentCyan : .white)
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.white)

                // External player menu (incl. nPlayer)
                Menu {
                    Section("调用外部播放器") {
                        Button("使用 Infuse 播放") { onOpenExternal("infuse") }
                        Button("使用 VLC 播放") { onOpenExternal("vlc") }
                        Button("使用 SenPlayer 播放") { onOpenExternal("senplayer") }
                        Button("使用 Fileball 播放") { onOpenExternal("fileball") }
                        Button("使用 nPlayer 播放") { onOpenExternal("nplayer") }
                    }
                    Button("复制播放链接") {
                        UIPasteboard.general.string = request.url.absoluteString
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.white)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .background(
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            )

            Spacer()

            // Center transport buttons (floating Liquid Glass)
            HStack(spacing: 40) {
                Button {
                    controller.skip(by: -Double(max(1, settings.doubleTapSeekSeconds)))
                    scheduleAutoHide()
                } label: {
                    Image(systemName: skipBackwardSymbolName)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .liquidGlassCircle(interactive: true)
                }

                Button {
                    controller.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .liquidGlassCircle(interactive: true)
                }

                Button {
                    controller.skip(by: Double(max(1, settings.doubleTapSeekSeconds)))
                    scheduleAutoHide()
                } label: {
                    Image(systemName: skipForwardSymbolName)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .liquidGlassCircle(interactive: true)
                }
            }

            Spacer()

            // Bottom floating Liquid Glass timeline dock
            VStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubPosition : controller.currentTime },
                        set: { scrubPosition = $0 }
                    ),
                    in: 0...max(controller.duration, 1),
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing {
                            controller.seek(to: scrubPosition)
                            scheduleAutoHide()
                        } else {
                            hideWorkItem?.cancel()
                        }
                    }
                )
                .tint(CineTheme.accentCyan)

                HStack {
                    Text(formatPlayerClock(isScrubbing ? scrubPosition : controller.currentTime))
                    Spacer()
                    if controller.aspectPreset != .fit {
                        Text("比例 \(controller.aspectPreset.displayName)")
                            .foregroundStyle(CineTheme.accentCyan.opacity(0.9))
                    }
                    if controller.volumeBoostPercent > 100 {
                        Text("增益 \(controller.volumeBoostPercent)%")
                            .foregroundStyle(CineTheme.gold.opacity(0.92))
                    }
                    Spacer()
                    Text("-" + formatPlayerClock(max(0, controller.duration - (isScrubbing ? scrubPosition : controller.currentTime))))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.88))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
            .padding(.horizontal, 24)
            .padding(.bottom, 34)
        }
    }

    private var skipBackwardSymbolName: String {
        switch settings.doubleTapSeekSeconds {
        case 5: return "gobackward.5"
        case 10: return "gobackward.10"
        case 15: return "gobackward.15"
        case 30: return "gobackward.30"
        default: return "gobackward"
        }
    }

    private var skipForwardSymbolName: String {
        switch settings.doubleTapSeekSeconds {
        case 5: return "goforward.5"
        case 10: return "goforward.10"
        case 15: return "goforward.15"
        case 30: return "goforward.30"
        default: return "goforward"
        }
    }

    private func scheduleAutoHide() {
        hideWorkItem?.cancel()
        guard controller.isPlaying
                && !controller.isBuffering
                && !isScrubbing
                && !showPlaylistDrawer
                && !showSettingsPopover
                && controller.errorMessage == nil
                && !controller.isBufferStalled else {
            return
        }
        let item = DispatchWorkItem {
            if controller.isPlaying
                && !controller.isBuffering
                && !isScrubbing
                && !showPlaylistDrawer
                && !showSettingsPopover
                && controller.errorMessage == nil
                && !controller.isBufferStalled {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }
}
#endif

#if !canImport(MobileVLCKit)
// MARK: - Native AVKit Fallback Engine (Lite Build)

private struct NativeAVPlayerView: UIViewControllerRepresentable {
    let request: PlaybackRequest
    let defaultRate: Float
    let hasNextItem: Bool
    let pauseTrigger: UUID
    let resumeTrigger: UUID
    let seekCommand: ExternalSeekCommand?
    let onTimeUpdate: (PlaybackRequest, Double, Double) -> Void
    let onProgress: (PlaybackRequest, Double, Double) -> Void
    let onEnded: () -> Void
    let onNextItem: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onTimeUpdate: onTimeUpdate,
            onProgress: onProgress,
            onEnded: onEnded,
            onNextItem: onNextItem
        )
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.updatesNowPlayingInfoCenter = false

        context.coordinator.loadRequest(
            request,
            into: controller,
            rate: defaultRate,
            hasNextItem: hasNextItem,
            pauseTrigger: pauseTrigger,
            resumeTrigger: resumeTrigger,
            seekCommandID: seekCommand?.id
        )
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        context.coordinator.updateCallbacks(
            hasNextItem: hasNextItem,
            onTimeUpdate: onTimeUpdate,
            onProgress: onProgress,
            onEnded: onEnded,
            onNextItem: onNextItem
        )

        if context.coordinator.activeRequest?.id != request.id {
            context.coordinator.loadRequest(
                request,
                into: uiViewController,
                rate: defaultRate,
                hasNextItem: hasNextItem,
                pauseTrigger: pauseTrigger,
                resumeTrigger: resumeTrigger,
                seekCommandID: seekCommand?.id
            )
            return
        }

        context.coordinator.applyControlTriggers(
            pauseTrigger: pauseTrigger,
            resumeTrigger: resumeTrigger,
            seekCommand: seekCommand,
            defaultRate: defaultRate
        )
    }

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.teardown()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    @MainActor
    final class Coordinator: NSObject {
        private(set) var activeRequest: PlaybackRequest?
        private var onTimeUpdate: (PlaybackRequest, Double, Double) -> Void
        private var onProgress: (PlaybackRequest, Double, Double) -> Void
        private var onEnded: () -> Void
        private var onNextItem: () -> Void

        private let remoteBridge = PlayerRemoteCommandBridge()
        private var player: AVPlayer?
        private var timeObserver: Any?
        private var endObserver: NSObjectProtocol?
        private var didEndActiveRequest = false
        private var lastSavedPosition: Double = -10
        private var currentRate: Float = 1.0

        private var lastPauseTrigger: UUID?
        private var lastResumeTrigger: UUID?
        private var lastSeekCommandID: UUID?

        init(
            onTimeUpdate: @escaping (PlaybackRequest, Double, Double) -> Void,
            onProgress: @escaping (PlaybackRequest, Double, Double) -> Void,
            onEnded: @escaping () -> Void,
            onNextItem: @escaping () -> Void
        ) {
            self.onTimeUpdate = onTimeUpdate
            self.onProgress = onProgress
            self.onEnded = onEnded
            self.onNextItem = onNextItem
        }

        func updateCallbacks(
            hasNextItem: Bool,
            onTimeUpdate: @escaping (PlaybackRequest, Double, Double) -> Void,
            onProgress: @escaping (PlaybackRequest, Double, Double) -> Void,
            onEnded: @escaping () -> Void,
            onNextItem: @escaping () -> Void
        ) {
            self.onTimeUpdate = onTimeUpdate
            self.onProgress = onProgress
            self.onEnded = onEnded
            self.onNextItem = onNextItem
            remoteBridge.setNextTrackEnabled(hasNextItem)
        }

        func loadRequest(
            _ request: PlaybackRequest,
            into viewController: AVPlayerViewController,
            rate: Float,
            hasNextItem: Bool,
            pauseTrigger: UUID,
            resumeTrigger: UUID,
            seekCommandID: UUID?
        ) {
            // Persist progress of the outgoing request before switching seamlessly
            if let prevReq = activeRequest,
               prevReq.id != request.id,
               !didEndActiveRequest,
               let existingPlayer = player,
               let existingItem = existingPlayer.currentItem {
                let pos = existingPlayer.currentTime().seconds
                let dur = existingItem.duration.seconds
                if dur.isFinite && dur > 10 && pos.isFinite && pos > 0 {
                    onProgress(prevReq, pos, dur)
                }
            }

            removeItemObservers()

            self.activeRequest = request
            self.didEndActiveRequest = false
            self.lastSavedPosition = -10
            self.currentRate = rate
            self.lastPauseTrigger = pauseTrigger
            self.lastResumeTrigger = resumeTrigger
            self.lastSeekCommandID = seekCommandID

            var assetOptions: [String: Any] = [:]
            if !request.headers.isEmpty {
                assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = request.headers
            }
            let asset = AVURLAsset(url: request.url, options: assetOptions)
            let item = AVPlayerItem(asset: asset)

            let activePlayer: AVPlayer
            if let existing = self.player {
                existing.replaceCurrentItem(with: item)
                activePlayer = existing
            } else {
                let created = AVPlayer(playerItem: item)
                self.player = created
                viewController.player = created
                activePlayer = created
            }

            if request.startTime > 5 {
                let target = CMTime(seconds: request.startTime, preferredTimescale: 600)
                activePlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }

            configureRemoteCommands(hasNextItem: hasNextItem)

            let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
            timeObserver = activePlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                Task { @MainActor [weak self] in
                    guard let self,
                          let activePlayer = self.player,
                          let currentItem = activePlayer.currentItem,
                          let req = self.activeRequest else {
                        return
                    }
                    let duration = currentItem.duration.seconds
                    let position = time.seconds
                    guard duration.isFinite, duration > 0, position.isFinite else { return }

                    self.onTimeUpdate(req, position, duration)
                    if abs(position - self.lastSavedPosition) >= 5.0 || self.lastSavedPosition < 0 {
                        self.lastSavedPosition = position
                        self.onProgress(req, position, duration)
                        self.syncNowPlaying()
                    }
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.didEndActiveRequest = true
                    if let req = self.activeRequest,
                       let currentItem = self.player?.currentItem {
                        let dur = currentItem.duration.seconds
                        if dur.isFinite && dur > 10 {
                            self.onProgress(req, dur, dur)
                        }
                    }
                    self.syncNowPlaying()
                    self.onEnded()
                }
            }

            activePlayer.play()
            if rate != 1.0 {
                activePlayer.rate = rate
            }
            syncNowPlaying()
        }

        func applyControlTriggers(
            pauseTrigger: UUID,
            resumeTrigger: UUID,
            seekCommand: ExternalSeekCommand?,
            defaultRate: Float
        ) {
            if lastPauseTrigger != pauseTrigger {
                lastPauseTrigger = pauseTrigger
                player?.pause()
                syncNowPlaying()
            }
            if lastResumeTrigger != resumeTrigger {
                lastResumeTrigger = resumeTrigger
                player?.play()
                if defaultRate != 1.0 {
                    player?.rate = defaultRate
                }
                syncNowPlaying()
            }
            if let seekCommand, lastSeekCommandID != seekCommand.id {
                lastSeekCommandID = seekCommand.id
                seek(to: seekCommand.targetSeconds)
            }
        }

        private func configureRemoteCommands(hasNextItem: Bool) {
            remoteBridge.onPlay = { [weak self] in
                guard let self, let player = self.player else { return }
                player.play()
                if self.currentRate != 1.0 {
                    player.rate = self.currentRate
                }
                self.syncNowPlaying()
            }
            remoteBridge.onPause = { [weak self] in
                guard let self else { return }
                self.player?.pause()
                self.syncNowPlaying()
            }
            remoteBridge.onTogglePlayPause = { [weak self] in
                guard let self, let player = self.player else { return }
                if player.timeControlStatus == .playing {
                    player.pause()
                } else {
                    player.play()
                    if self.currentRate != 1.0 {
                        player.rate = self.currentRate
                    }
                }
                self.syncNowPlaying()
            }
            remoteBridge.onSkip = { [weak self] delta in
                guard let self, let player = self.player else { return }
                let now = player.currentTime().seconds
                if now.isFinite {
                    self.seek(to: max(0, now + delta))
                }
            }
            remoteBridge.onSeek = { [weak self] position in
                self?.seek(to: position)
            }
            remoteBridge.onNextTrack = { [weak self] in
                self?.onNextItem()
            }
            remoteBridge.activate(hasNextTrack: hasNextItem)
        }

        private func seek(to seconds: Double) {
            guard let player else { return }
            let dur = player.currentItem?.duration.seconds ?? 0
            let clamped = (dur.isFinite && dur > 0) ? min(max(0, seconds), dur) : max(0, seconds)
            let target = CMTime(seconds: clamped, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          let req = self.activeRequest,
                          let item = self.player?.currentItem else { return }
                    let total = item.duration.seconds
                    if total.isFinite && total > 0 {
                        self.onProgress(req, clamped, total)
                    }
                    self.syncNowPlaying()
                }
            }
        }

        private func syncNowPlaying() {
            guard let req = activeRequest, let player else { return }
            let pos = player.currentTime().seconds
            let dur = player.currentItem?.duration.seconds ?? 0
            let isPlaying = player.rate > 0.001
            remoteBridge.updateNowPlaying(
                title: req.title,
                subtitle: req.subtitle,
                elapsed: pos.isFinite ? pos : 0,
                duration: dur.isFinite ? dur : 0,
                rate: isPlaying ? player.rate : currentRate,
                isPlaying: isPlaying
            )
        }

        private func removeItemObservers() {
            if let timeObserver, let player {
                player.removeTimeObserver(timeObserver)
            }
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
            }
            timeObserver = nil
            endObserver = nil
        }

        func teardown() {
            if let req = activeRequest,
               !didEndActiveRequest,
               let player,
               let currentItem = player.currentItem {
                let pos = player.currentTime().seconds
                let dur = currentItem.duration.seconds
                if dur.isFinite && dur > 10 && pos.isFinite && pos > 0 {
                    onProgress(req, pos, dur)
                }
            }
            removeItemObservers()
            remoteBridge.teardown()
            player = nil
            activeRequest = nil
        }
    }
}
#endif
