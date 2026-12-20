import SwiftUI
import UIKit
import AVKit
import AVFoundation

#if canImport(KSPlayer)
import KSPlayer
#endif

struct PlayerContainerView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let request: PlaybackRequest
    @State private var showUtilityBar = true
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

            #if canImport(KSPlayer)
            KSPlayerWrapperView(
                request: request,
                title: fullTitle,
                settings: store.settings
            )
            .ignoresSafeArea()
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
            #endif

            // Floating iPadOS utility bar (Close / Next Episode / External Player)
            if showUtilityBar {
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

                    if let nextEp = nextEpisode,
                       let itemID = request.mediaItemID,
                       let item = store.items.first(where: { $0.id == itemID }) {
                        Button {
                            Task {
                                await store.play(item: item, episode: nextEp)
                            }
                        } label: {
                            Label("下一集 \(nextEp.shortCode)", systemImage: "forward.end.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .tint(.white)
                    }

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
                        Section("操作") {
                            Button("复制播放链接") {
                                UIPasteboard.general.string = request.url.absoluteString
                            }
                            Button("隐藏顶部悬浮条") {
                                withAnimation { showUtilityBar = false }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.title3)
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .tint(.white)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .transition(.opacity)
            }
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

    private func dismissPlayer() {
        store.activePlayback = nil
        dismiss()
    }

    private func handlePlaybackEnded() {
        guard store.settings.autoPlayNextEpisode,
              let nextEp = nextEpisode,
              let itemID = request.mediaItemID,
              let item = store.items.first(where: { $0.id == itemID }) else {
            return
        }
        Task {
            await store.play(item: item, episode: nextEp)
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}

// MARK: - KSPlayer Full Codec Engine (FFmpeg / MKV / HDR / ASS)

#if canImport(KSPlayer)
private struct KSPlayerWrapperView: View {
    let url: URL
    let title: String
    let options: KSOptions

    init(request: PlaybackRequest, title: String, settings: AppSettings) {
        self.url = request.url
        self.title = title

        KSOptions.firstPlayerType = settings.preferFFmpegCore ? KSMEPlayer.self : KSAVPlayer.self
        KSOptions.secondPlayerType = KSMEPlayer.self

        let opt = KSOptions()
        opt.hardwareDecode = settings.hardwareDecode
        opt.maxBufferDuration = settings.maxBufferDuration
        if request.startTime > 5 {
            opt.startPlayTime = request.startTime
        }
        if !request.headers.isEmpty {
            opt.appendHeader(request.headers)
        }
        self.options = opt
    }

    var body: some View {
        KSVideoPlayerView(
            url: url,
            options: options,
            title: title
        )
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
