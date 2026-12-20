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
                        .background(.ultraThinMaterial, in: Capsule())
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
                            .background(.ultraThinMaterial, in: Capsule())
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
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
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
    private var lastSavedTick: Double = -10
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
        self.onProgress = onProgress
        self.onEnded = onEnded
        self.pendingStartTime = request.startTime
        self.didSeekInitialTime = request.startTime <= 5
        self.playbackRate = Float(settings.defaultPlaybackRate)

        player.drawable = drawable

        let resolvedURL = Self.embedBasicAuthIfNeeded(url: request.url, headers: request.headers)
        let media = VLCMedia(url: resolvedURL)

        var options: [String: Any] = [
            "network-caching": Int(min(max(settings.maxBufferDuration, 5), 60) * 1000)
        ]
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

    func stop() {
        if duration > 10 && currentTime > 0 {
            onProgress?(currentTime, duration)
        }
        player.delegate = nil
        player.stop()
        player.drawable = nil
    }

    func togglePlayPause() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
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
        player.time = VLCTime(int: Int32(clamped * 1000))
        currentTime = clamped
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

    private func refreshTracks() {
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
            guard let self else { return }
            switch self.player.state {
            case .playing:
                self.isPlaying = true
                self.isBuffering = false
                self.errorMessage = nil
                self.refreshTracks()
                if !self.didSeekInitialTime && self.pendingStartTime > 5 {
                    self.didSeekInitialTime = true
                    self.seek(to: self.pendingStartTime)
                }
            case .paused:
                self.isPlaying = false
                self.isBuffering = false
            case .buffering, .opening:
                self.isBuffering = true
            case .ended:
                self.isPlaying = false
                self.isBuffering = false
                if self.duration > 10 {
                    self.onProgress?(self.duration, self.duration)
                }
                self.onEnded?()
            case .error:
                self.isPlaying = false
                self.isBuffering = false
                self.errorMessage = "视频流加载失败，请检查网络、Token 是否过期，或尝试通过右上角菜单调用外部播放器。"
            default:
                break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let posMs = Double(self.player.time.intValue)
            let durMs = Double(self.player.media?.length.intValue ?? 0)
            let pos = max(0, posMs / 1000.0)
            let dur = max(0, durMs / 1000.0)

            self.currentTime = pos
            if dur > 0 {
                self.duration = dur
            }
            self.isBuffering = false

            if self.audioTracks.isEmpty || self.subtitleTracks.isEmpty {
                self.refreshTracks()
            }

            if self.duration > 10 && abs(pos - self.lastSavedTick) >= 5 {
                self.lastSavedTick = pos
                self.onProgress?(pos, self.duration)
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

                // Dedicated full-screen tap receiver above the video surface so center taps always toggle controls
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        controller.togglePlayPause()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls = true
                        }
                        scheduleAutoHide()
                    }
                    .onTapGesture(count: 1) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls.toggle()
                        }
                        if showControls {
                            scheduleAutoHide()
                        } else {
                            hideWorkItem?.cancel()
                        }
                    }

                if controller.isBuffering && controller.errorMessage == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text("正在缓冲视频流...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                        Button("返回") {
                            onDismiss()
                        }
                        .buttonStyle(.borderedProminent)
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
        .onDisappear {
            hideWorkItem?.cancel()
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
                        .padding(10)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .tint(.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("VLC 全能内核 · \(String(format: "%.2gx", controller.playbackRate))")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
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
                            .background(.black.opacity(0.45), in: Capsule())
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
                        .background(.black.opacity(0.45), in: Capsule())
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
                            .background(.black.opacity(0.45), in: Capsule())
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
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .tint(.white)
                }

                // Aspect ratio toggle
                Button {
                    controller.toggleAspectFill(in: size)
                } label: {
                    Image(systemName: controller.fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .padding(10)
                        .background(.black.opacity(0.45), in: Circle())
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
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .padding(8)
                        .background(.black.opacity(0.45), in: Circle())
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

            // Center transport buttons
            HStack(spacing: 48) {
                Button {
                    controller.skip(by: -15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(.white)
                }

                Button {
                    controller.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 10)
                }

                Button {
                    controller.skip(by: 15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(.white)
                }
            }

            Spacer()

            // Bottom timeline scrubber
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
                .tint(CineTheme.accent)

                HStack {
                    Text(formatClock(isScrubbing ? scrubPosition : controller.currentTime))
                    Spacer()
                    Text("-" + formatClock(max(0, controller.duration - (isScrubbing ? scrubPosition : controller.currentTime))))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 26)
            .padding(.top, 16)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            )
        }
    }

    private func scheduleAutoHide() {
        hideWorkItem?.cancel()
        let item = DispatchWorkItem {
            if controller.isPlaying && !isScrubbing {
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
