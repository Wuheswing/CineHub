import SwiftUI
import UIKit
import AVKit
import AVFoundation

#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

struct PlayerContainerView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let request: PlaybackRequest

    @State private var currentPlaybackTime: Double = 0
    @State private var totalDuration: Double = 0

    private var fullTitle: String {
        if let sub = request.subtitle, !sub.isEmpty {
            return "\(request.title) · \(sub)"
        }
        return request.title
    }

    private var nextEpisode: EpisodeItem? {
        guard let itemID = request.mediaItemID, let epID = request.episodeID else { return nil }
        return store.nextEpisode(after: epID, in: itemID)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            #if canImport(MobileVLCKit)
            VLCFullPlayerView(
                request: request,
                title: fullTitle,
                settings: store.settings,
                nextEpisodeCode: nextEpisode?.shortCode,
                onDismiss: { dismissPlayer() },
                onNextEpisode: { playNextEpisode() },
                onOpenExternal: { scheme in
                    store.openInExternalPlayer(scheme: scheme, request: request)
                },
                onProgress: { position, duration in
                    currentPlaybackTime = position
                    totalDuration = duration
                    store.saveProgress(
                        mediaKey: request.mediaKey,
                        mediaItemID: request.mediaItemID,
                        episodeID: request.episodeID,
                        position: position,
                        duration: duration
                    )
                },
                onEnded: {
                    handlePlaybackEnded()
                }
            )
            #else
            NativeAVPlayerView(
                request: request,
                defaultRate: Float(store.settings.defaultPlaybackRate),
                onProgress: { position, duration in
                    currentPlaybackTime = position
                    totalDuration = duration
                    store.saveProgress(
                        mediaKey: request.mediaKey,
                        mediaItemID: request.mediaItemID,
                        episodeID: request.episodeID,
                        position: position,
                        duration: duration
                    )
                },
                onEnded: {
                    handlePlaybackEnded()
                }
            )
            .ignoresSafeArea()

            HStack(spacing: 12) {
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

                Spacer()

                if let nextEp = nextEpisode {
                    Button {
                        playNextEpisode()
                    } label: {
                        Label("下一集 \(nextEp.shortCode)", systemImage: "forward.end.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                externalPlayerMenu
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            #endif
        }
        .statusBarHidden(true)
        .onAppear {
            configureAudioSession()
        }
        .onDisappear {
            if totalDuration > 10 && currentPlaybackTime > 0 {
                store.saveProgress(
                    mediaKey: request.mediaKey,
                    mediaItemID: request.mediaItemID,
                    episodeID: request.episodeID,
                    position: currentPlaybackTime,
                    duration: totalDuration
                )
            }
        }
    }

    private var externalPlayerMenu: some View {
        Menu {
            Section("调用 iPad 外部播放器") {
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

    private func dismissPlayer() {
        store.activePlayback = nil
        dismiss()
    }

    private func playNextEpisode() {
        guard let nextEp = nextEpisode,
              let itemID = request.mediaItemID,
              let item = store.items.first(where: { $0.id == itemID }) else {
            return
        }
        Task {
            await store.play(item: item, episode: nextEp)
        }
    }

    private func handlePlaybackEnded() {
        guard store.settings.autoPlayNextEpisode else { return }
        playNextEpisode()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}

// MARK: - MobileVLCKit Full Codec Engine (MKV / HDR / ASS / Multi-Audio)

#if canImport(MobileVLCKit)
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
    @Published var fillScreen = false
    @Published var errorMessage: String?

    let player = VLCMediaPlayer()

    private var pendingStartTime: Double = 0
    private var didSeekInitialTime = false
    private var didRefreshTracksOnce = false
    private var didSecondaryTrackRefresh = false
    private var lastSavedTick: Double = -10
    private var lastTimeUIUpdate: Date = .distantPast
    private var lastSeekTimestamp: Date = .distantPast
    private var pendingSeekTarget: Double?
    private var seekWatchdogTask: Task<Void, Never>?
    private var isStopped = false

    private var activeRequest: PlaybackRequest?
    private var activeSettings: AppSettings?
    private weak var activeDrawable: UIView?
    private var onProgress: ((Double, Double) -> Void)?
    private var onEnded: (() -> Void)?

    override init() {
        super.init()
        player.delegate = self
    }

    func start(
        request: PlaybackRequest,
        settings: AppSettings,
        drawable: UIView,
        onProgress: @escaping (Double, Double) -> Void,
        onEnded: @escaping () -> Void
    ) {
        self.isStopped = false
        self.activeRequest = request
        self.activeSettings = settings
        self.activeDrawable = drawable
        self.onProgress = onProgress
        self.onEnded = onEnded
        self.pendingStartTime = request.startTime
        self.didSeekInitialTime = request.startTime <= 5
        self.didRefreshTracksOnce = false
        self.didSecondaryTrackRefresh = false
        self.lastTimeUIUpdate = .distantPast
        self.lastSeekTimestamp = .distantPast
        self.pendingSeekTarget = nil
        self.isBufferStalled = false
        self.isBuffering = true
        self.playbackRate = Float(settings.defaultPlaybackRate)

        player.drawable = drawable
        loadMedia(request: request, settings: settings, startTime: request.startTime)
        startSeekWatchdog()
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
        if playbackRate != 1.0 {
            player.rate = playbackRate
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
            guard let self, !self.isStopped else { return }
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
        cancelSeekWatchdog()
        if duration > 10 && currentTime > 0 {
            onProgress?(currentTime, duration)
        }
        onProgress = nil
        onEnded = nil
        player.delegate = nil
        player.drawable = nil

        // Stop off the main thread so a stalled network stream never blocks dismissing the player
        let mediaPlayer = self.player
        DispatchQueue.global(qos: .userInitiated).async {
            mediaPlayer.stop()
        }
    }

    func togglePlayPause() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
            isBuffering = false
            isBufferStalled = false
            cancelSeekWatchdog()
        } else {
            player.play()
            if playbackRate != 1.0 {
                player.rate = playbackRate
            }
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, seconds)))
        let safeMs = min(clamped * 1000.0, Double(Int32.max - 1000))
        pendingSeekTarget = clamped
        lastSeekTimestamp = Date()
        currentTime = clamped
        isBufferStalled = false

        let shouldShowBuffering = player.isPlaying || isPlaying
        isBuffering = shouldShowBuffering
        player.time = VLCTime(int: Int32(safeMs))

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
        player.rate = rate
    }

    func selectAudioTrack(_ index: Int32) {
        player.currentAudioTrackIndex = index
        selectedAudioTrack = index
    }

    func selectSubtitleTrack(_ index: Int32) {
        player.currentVideoSubTitleIndex = index
        selectedSubtitleTrack = index
    }

    func toggleAspectFill(in bounds: CGSize) {
        fillScreen.toggle()
        if fillScreen, bounds.width > 0, bounds.height > 0 {
            let ratio = "\(Int(bounds.width)):\(Int(bounds.height))"
            ratio.withCString { cStr in
                player.videoAspectRatio = UnsafeMutablePointer(mutating: cStr)
            }
        } else {
            player.videoAspectRatio = nil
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
            case .paused:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
            case .buffering, .opening:
                self.isBuffering = true
                if self.seekWatchdogTask == nil {
                    self.startSeekWatchdog()
                }
            case .ended:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
                if self.duration > 10 {
                    self.onProgress?(self.duration, self.duration)
                }
                self.onEnded?()
            case .error:
                self.isPlaying = false
                self.isBuffering = false
                self.isBufferStalled = false
                self.cancelSeekWatchdog()
                self.errorMessage = "视频流加载失败，请检查网络、Token 是否过期，或尝试通过右上角菜单调用外部播放器。"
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

            if self.duration > 10 && abs(pos - self.lastSavedTick) >= 5 {
                self.lastSavedTick = pos
                self.onProgress?(pos, self.duration)
            }
        }
    }
}

private final class TapCatchingUIView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else {
            return nil
        }
        return self
    }
}

private struct PlayerTapCatcherView: UIViewRepresentable {
    let onSingleTap: () -> Void
    let onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onDoubleTap: onDoubleTap)
    }

    func makeUIView(context: Context) -> UIView {
        let view = TapCatchingUIView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.alpha = 1.0
        view.isUserInteractionEnabled = true

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)

        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(singleTap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDoubleTap = onDoubleTap
    }

    final class Coordinator: NSObject {
        var onSingleTap: () -> Void
        var onDoubleTap: () -> Void

        init(onSingleTap: @escaping () -> Void, onDoubleTap: @escaping () -> Void) {
            self.onSingleTap = onSingleTap
            self.onDoubleTap = onDoubleTap
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap() {
            onDoubleTap()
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
    let nextEpisodeCode: String?
    let onDismiss: () -> Void
    let onNextEpisode: () -> Void
    let onOpenExternal: (String) -> Void
    let onProgress: (Double, Double) -> Void
    let onEnded: () -> Void

    @StateObject private var controller = VLCPlayerController()
    @State private var showControls = true
    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var didStart = false
    @State private var hideWorkItem: DispatchWorkItem?

    private let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                VLCVideoSurfaceView { surface in
                    guard !didStart else { return }
                    didStart = true
                    controller.start(
                        request: request,
                        settings: settings,
                        drawable: surface,
                        onProgress: onProgress,
                        onEnded: onEnded
                    )
                    scheduleAutoHide()
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)

                // Dedicated UIKit full-screen tap receiver (alpha = 1.0) so taps always toggle controls even during buffering
                PlayerTapCatcherView(
                    onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls.toggle()
                        }
                        if showControls {
                            controller.refreshTracks()
                            scheduleAutoHide()
                        } else {
                            hideWorkItem?.cancel()
                        }
                    },
                    onDoubleTap: {
                        controller.togglePlayPause()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls = true
                        }
                        scheduleAutoHide()
                    }
                )
                .ignoresSafeArea()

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

                if showControls {
                    controlsOverlay(size: geo.size)
                        .transition(.opacity)
                }
            }
        }
        .onChange(of: controller.isBuffering) { _, buffering in
            if buffering {
                hideWorkItem?.cancel()
            } else if showControls {
                scheduleAutoHide()
            }
        }
        .onChange(of: controller.isBufferStalled) { _, stalled in
            if stalled {
                hideWorkItem?.cancel()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showControls = true
                }
            }
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing && showControls && !controller.isBuffering {
                scheduleAutoHide()
            } else if !playing {
                hideWorkItem?.cancel()
            }
        }
        .onDisappear {
            hideWorkItem?.cancel()
            isScrubbing = false
            controller.stop()
        }
    }

    private func controlsOverlay(size: CGSize) -> some View {
        VStack {
            // Top bar
            HStack(spacing: 14) {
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
                    Text("VLC 全能内核 · \(String(format: "%.2gx", controller.playbackRate))")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.76))
                }

                Spacer()

                if let nextEpisodeCode {
                    Button {
                        onNextEpisode()
                    } label: {
                        Label("下一集 \(nextEpisodeCode)", systemImage: "forward.end.fill")
                            .font(.caption.weight(.semibold))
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
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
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
                            .padding(.horizontal, 12)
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
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassPill(prominent: false, interactive: true)
                    }
                    .tint(.white)
                }

                // Aspect ratio toggle
                Button {
                    controller.toggleAspectFill(in: size)
                } label: {
                    Image(systemName: controller.fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.white)

                // External player menu
                Menu {
                    Section("调用 iPad 外部播放器") {
                        Button("使用 Infuse 播放") { onOpenExternal("infuse") }
                        Button("使用 VLC 播放") { onOpenExternal("vlc") }
                        Button("使用 SenPlayer 播放") { onOpenExternal("senplayer") }
                        Button("使用 Fileball 播放") { onOpenExternal("fileball") }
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
            )

            Spacer()

            // Center transport buttons (floating Liquid Glass)
            HStack(spacing: 40) {
                Button {
                    controller.skip(by: -15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "gobackward.15")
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
                    controller.skip(by: 15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "goforward.15")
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
                    Text(formatClock(isScrubbing ? scrubPosition : controller.currentTime))
                    Spacer()
                    Text("-" + formatClock(max(0, controller.duration - (isScrubbing ? scrubPosition : controller.currentTime))))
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

    private func scheduleAutoHide() {
        hideWorkItem?.cancel()
        guard controller.isPlaying && !controller.isBuffering && !isScrubbing && controller.errorMessage == nil && !controller.isBufferStalled else {
            return
        }
        let item = DispatchWorkItem {
            if controller.isPlaying && !controller.isBuffering && !isScrubbing && controller.errorMessage == nil && !controller.isBufferStalled {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }

    private func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
#endif

// MARK: - Native AVKit Fallback Engine (Lite Build)

private struct NativeAVPlayerView: UIViewControllerRepresentable {
    let request: PlaybackRequest
    let defaultRate: Float
    let onProgress: (Double, Double) -> Void
    let onEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onProgress: onProgress, onEnded: onEnded)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false

        var assetOptions: [String: Any] = [:]
        if !request.headers.isEmpty {
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = request.headers
        }

        let asset = AVURLAsset(url: request.url, options: assetOptions)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        controller.player = player

        context.coordinator.attach(player: player, item: item, startTime: request.startTime, rate: defaultRate)
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.detach()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    final class Coordinator: NSObject {
        private let onProgress: (Double, Double) -> Void
        private let onEnded: () -> Void
        private var player: AVPlayer?
        private var timeObserver: Any?
        private var endObserver: NSObjectProtocol?

        init(onProgress: @escaping (Double, Double) -> Void, onEnded: @escaping () -> Void) {
            self.onProgress = onProgress
            self.onEnded = onEnded
        }

        func attach(player: AVPlayer, item: AVPlayerItem, startTime: Double, rate: Float) {
            self.player = player

            if startTime > 5 {
                let target = CMTime(seconds: startTime, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }

            let interval = CMTime(seconds: 5, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                guard let currentItem = player.currentItem else { return }
                let duration = currentItem.duration.seconds
                let position = time.seconds
                if duration.isFinite && duration > 0 && position.isFinite {
                    self?.onProgress(position, duration)
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.onEnded()
            }

            player.play()
            if rate != 1.0 {
                player.rate = rate
            }
        }

        func detach() {
            if let timeObserver, let player {
                player.removeTimeObserver(timeObserver)
            }
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
            }
            timeObserver = nil
            endObserver = nil
            player = nil
        }
    }
}
