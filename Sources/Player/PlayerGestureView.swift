import SwiftUI
import UIKit
import MediaPlayer
import AVFoundation

// MARK: - Shared Clock Formatting Helpers

func formatPlayerClock(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "00:00" }
    let total = max(0, Int(seconds))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}

func formatSignedSeekDelta(_ deltaSeconds: Double) -> String {
    guard deltaSeconds.isFinite else { return "+0s" }
    let rounded = Int(deltaSeconds.rounded())
    let sign = rounded >= 0 ? "+" : "-"
    let absVal = abs(rounded)
    if absVal >= 60 {
        return String(format: "%@%02d:%02d", sign, absVal / 60, absVal % 60)
    }
    return "\(sign)\(absVal)秒"
}

// MARK: - Gesture Feedback State

enum DoubleTapZone: Equatable {
    case left
    case center
    case right
}

enum GestureFeedback: Equatable {
    case brightness(Double)
    case volume(Double)
    case seek(targetTime: Double, deltaSeconds: Double, duration: Double)
    case doubleTap(zone: DoubleTapZone, seekSeconds: Int, isPlaying: Bool)
    case speedBoost(Double)
}

// MARK: - UIKit Edge-Guarded Pan & Full-Screen Gesture Catching View

fileprivate final class EdgeGuardedPanGestureRecognizer: UIPanGestureRecognizer {
    private(set) var initialTouchLocation: CGPoint = .zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let targetView = view {
            let loc = touch.location(in: targetView)
            initialTouchLocation = loc
            let height = targetView.bounds.height
            // Keep top 36pt (Control Center / Notification Center) and bottom 36pt (Home Indicator) native
            if height > 96 && (loc.y < 36 || loc.y > height - 36) {
                state = .failed
                return
            }
        }
        super.touchesBegan(touches, with: event)
    }
}

final class GestureCatchingUIView: UIView {
    private let hiddenVolumeView: MPVolumeView = {
        let mv = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 24, height: 24))
        mv.alpha = 0.01
        mv.clipsToBounds = true
        mv.isUserInteractionEnabled = false
        return mv
    }()

    private weak var cachedVolumeSlider: UISlider?

    weak var singleTapRecognizer: UITapGestureRecognizer?
    weak var doubleTapRecognizer: UITapGestureRecognizer?
    weak var panRecognizer: UIPanGestureRecognizer?
    weak var longPressRecognizer: UILongPressGestureRecognizer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        alpha = 1.0
        isUserInteractionEnabled = true
        addSubview(hiddenVolumeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resolveVolumeSlider() -> UISlider? {
        if let cachedVolumeSlider {
            return cachedVolumeSlider
        }
        if let found = hiddenVolumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            cachedVolumeSlider = found
            return found
        }
        return nil
    }

    func currentSystemVolume() -> Float {
        let sessionVolume = AVAudioSession.sharedInstance().outputVolume
        if let slider = resolveVolumeSlider() {
            // Before MPVolumeView finishes syncing with hardware, slider.value may briefly sit at 0
            if abs(slider.value - sessionVolume) < 0.05 || slider.value > 0.001 {
                return slider.value
            }
        }
        return sessionVolume
    }

    func setSystemVolume(_ value: Float) {
        let clamped = min(max(value, 0.0), 1.0)
        guard let slider = resolveVolumeSlider() else { return }
        slider.setValue(clamped, animated: false)
        slider.sendActions(for: .valueChanged)
        slider.sendActions(for: .touchUpInside)
    }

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

// MARK: - PlayerGestureView (UIViewRepresentable)

struct PlayerGestureView: UIViewRepresentable {
    var isLocked: Bool
    var isPlaying: Bool
    var currentTime: Double
    var duration: Double
    var doubleTapSeekSeconds: Int
    var longPressRate: Double

    var onSingleTap: () -> Void
    var onDoubleTapTogglePlay: () -> Void
    var onDoubleTapSeek: (Double) -> Void
    var onHorizontalScrubChanged: (Double, Double) -> Void
    var onHorizontalScrubEnded: (Double) -> Void
    var onLongPressSpeedChanged: (Bool) -> Void
    var onFeedback: (GestureFeedback?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> GestureCatchingUIView {
        let view = GestureCatchingUIView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.alpha = 1.0
        view.isUserInteractionEnabled = true

        let coordinator = context.coordinator

        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = coordinator

        let singleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = coordinator

        let pan = EdgeGuardedPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = coordinator

        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 14
        longPress.delegate = coordinator

        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(longPress)

        view.singleTapRecognizer = singleTap
        view.doubleTapRecognizer = doubleTap
        view.panRecognizer = pan
        view.longPressRecognizer = longPress

        doubleTap.isEnabled = !isLocked
        pan.isEnabled = !isLocked
        longPress.isEnabled = !isLocked

        return view
    }

    func updateUIView(_ uiView: GestureCatchingUIView, context: Context) {
        let coordinator = context.coordinator
        let becameLocked = !coordinator.parent.isLocked && isLocked
        coordinator.parent = self

        uiView.doubleTapRecognizer?.isEnabled = !isLocked
        uiView.panRecognizer?.isEnabled = !isLocked
        uiView.longPressRecognizer?.isEnabled = !isLocked

        if becameLocked {
            coordinator.cancelActiveInteractions()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private enum PanAxis {
            case undecided
            case horizontal
            case verticalLeft
            case verticalRight
        }

        var parent: PlayerGestureView

        private var activeAxis: PanAxis = .undecided
        private var panStartLocation: CGPoint = .zero
        private var panBaseTime: Double = 0
        private var panTargetTime: Double = 0
        private var panStartBrightness: CGFloat = 0.5
        private var panStartVolume: Float = 0.5

        private var isLongPressBoosting = false
        private var feedbackClearWorkItem: DispatchWorkItem?

        private var lastDoubleTapZone: DoubleTapZone?
        private var lastDoubleTapDate: Date = .distantPast
        private var accumulatedDoubleTapSeconds: Int = 0

        init(parent: PlayerGestureView) {
            self.parent = parent
        }

        func cancelActiveInteractions() {
            feedbackClearWorkItem?.cancel()
            feedbackClearWorkItem = nil
            activeAxis = .undecided
            if isLongPressBoosting {
                isLongPressBoosting = false
                parent.onLongPressSpeedChanged(false)
            }
            parent.onFeedback(nil)
        }

        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UITapGestureRecognizer {
                let tap = gestureRecognizer as! UITapGestureRecognizer
                if tap.numberOfTapsRequired == 2 && parent.isLocked {
                    return false
                }
                return !isLongPressBoosting
            }

            if parent.isLocked {
                return false
            }

            if let pan = gestureRecognizer as? EdgeGuardedPanGestureRecognizer,
               let view = pan.view {
                if isLongPressBoosting {
                    return false
                }
                let start = pan.initialTouchLocation
                let h = view.bounds.height
                if h > 96 && (start.y < 36 || start.y > h - 36) {
                    return false
                }
                return true
            }

            if let longPress = gestureRecognizer as? UILongPressGestureRecognizer,
               let view = longPress.view {
                if activeAxis != .undecided {
                    return false
                }
                let loc = longPress.location(in: view)
                let h = view.bounds.height
                if h > 96 && (loc.y < 36 || loc.y > h - 36) {
                    return false
                }
                return true
            }

            return true
        }

        // MARK: - Gesture Handlers

        @objc func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !parent.isLocked, let view = recognizer.view else { return }
            let width = max(view.bounds.width, 1)
            let ratio = recognizer.location(in: view).x / width
            let step = max(1, parent.doubleTapSeekSeconds)
            let now = Date()

            if ratio < 0.30 {
                if lastDoubleTapZone == .left && now.timeIntervalSince(lastDoubleTapDate) < 0.85 {
                    accumulatedDoubleTapSeconds += step
                } else {
                    accumulatedDoubleTapSeconds = step
                }
                lastDoubleTapZone = .left
                lastDoubleTapDate = now

                parent.onDoubleTapSeek(-Double(step))
                emitTransientFeedback(
                    .doubleTap(zone: .left, seekSeconds: accumulatedDoubleTapSeconds, isPlaying: parent.isPlaying),
                    duration: 0.78
                )
            } else if ratio > 0.70 {
                if lastDoubleTapZone == .right && now.timeIntervalSince(lastDoubleTapDate) < 0.85 {
                    accumulatedDoubleTapSeconds += step
                } else {
                    accumulatedDoubleTapSeconds = step
                }
                lastDoubleTapZone = .right
                lastDoubleTapDate = now

                parent.onDoubleTapSeek(Double(step))
                emitTransientFeedback(
                    .doubleTap(zone: .right, seekSeconds: accumulatedDoubleTapSeconds, isPlaying: parent.isPlaying),
                    duration: 0.78
                )
            } else {
                lastDoubleTapZone = .center
                lastDoubleTapDate = now
                accumulatedDoubleTapSeconds = 0
                let nextPlayingState = !parent.isPlaying
                parent.onDoubleTapTogglePlay()
                emitTransientFeedback(
                    .doubleTap(zone: .center, seekSeconds: step, isPlaying: nextPlayingState),
                    duration: 0.65
                )
            }
        }

        @objc fileprivate func handlePan(_ recognizer: EdgeGuardedPanGestureRecognizer) {
            guard !parent.isLocked,
                  let view = recognizer.view as? GestureCatchingUIView else {
                return
            }

            switch recognizer.state {
            case .began:
                feedbackClearWorkItem?.cancel()
                activeAxis = .undecided
                panStartLocation = recognizer.initialTouchLocation

            case .changed:
                guard !isLongPressBoosting else { return }
                let translation = recognizer.translation(in: view)

                if activeAxis == .undecided {
                    let distance = hypot(translation.x, translation.y)
                    guard distance >= 10 else { return }

                    if abs(translation.x) > abs(translation.y) * 1.15 {
                        guard parent.duration > 0 else { return }
                        activeAxis = .horizontal
                        panBaseTime = parent.currentTime
                        panTargetTime = parent.currentTime
                    } else {
                        if panStartLocation.x < view.bounds.width * 0.5 {
                            activeAxis = .verticalLeft
                            panStartBrightness = Self.resolveActiveScreen(from: view)?.brightness ?? 0.5
                        } else {
                            activeAxis = .verticalRight
                            panStartVolume = view.currentSystemVolume()
                        }
                    }
                }

                switch activeAxis {
                case .undecided:
                    break

                case .horizontal:
                    let width = max(Double(view.bounds.width), 320.0)
                    // Smooth horizontal scrubbing: full width maps to ~180s..220s (~0.20–0.25s/pt on iPad)
                    let fullWidthSpan = min(max(180.0, width * 0.22), max(parent.duration, 1.0))
                    let rawDelta = (Double(translation.x) / width) * fullWidthSpan
                    let clampedTarget = min(max(0.0, panBaseTime + rawDelta), parent.duration)
                    let effectiveDelta = clampedTarget - panBaseTime
                    panTargetTime = clampedTarget

                    parent.onHorizontalScrubChanged(clampedTarget, effectiveDelta)
                    parent.onFeedback(.seek(
                        targetTime: clampedTarget,
                        deltaSeconds: effectiveDelta,
                        duration: parent.duration
                    ))

                case .verticalLeft:
                    let dragSpan = max(CGFloat(220), view.bounds.height * 0.56)
                    let delta = -translation.y / dragSpan
                    let updated = min(max(0.0, panStartBrightness + delta), 1.0)
                    Self.resolveActiveScreen(from: view)?.brightness = updated
                    parent.onFeedback(.brightness(Double(updated)))

                case .verticalRight:
                    let dragSpan = max(CGFloat(220), view.bounds.height * 0.56)
                    let delta = Float(-translation.y / dragSpan)
                    let updated = min(max(0.0, panStartVolume + delta), 1.0)
                    view.setSystemVolume(updated)
                    parent.onFeedback(.volume(Double(updated)))
                }

            case .ended, .cancelled, .failed:
                if activeAxis == .horizontal {
                    if recognizer.state == .ended {
                        parent.onHorizontalScrubEnded(panTargetTime)
                    } else {
                        parent.onHorizontalScrubEnded(panBaseTime)
                    }
                }
                let hadActivePan = activeAxis != .undecided
                activeAxis = .undecided
                if hadActivePan {
                    scheduleFeedbackClear(after: 0.55)
                }

            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard !parent.isLocked else { return }

            switch recognizer.state {
            case .began:
                guard activeAxis == .undecided else { return }
                feedbackClearWorkItem?.cancel()
                isLongPressBoosting = true
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.prepare()
                generator.impactOccurred()

                let boostRate = max(1.25, parent.longPressRate)
                parent.onLongPressSpeedChanged(true)
                parent.onFeedback(.speedBoost(boostRate))

            case .ended, .cancelled, .failed:
                if isLongPressBoosting {
                    isLongPressBoosting = false
                    parent.onLongPressSpeedChanged(false)
                    parent.onFeedback(nil)
                }

            default:
                break
            }
        }

        // MARK: - Helpers

        private func emitTransientFeedback(_ feedback: GestureFeedback, duration: TimeInterval) {
            feedbackClearWorkItem?.cancel()
            parent.onFeedback(feedback)
            scheduleFeedbackClear(after: duration)
        }

        private func scheduleFeedbackClear(after delay: TimeInterval) {
            feedbackClearWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isLongPressBoosting, self.activeAxis == .undecided else { return }
                self.parent.onFeedback(nil)
            }
            feedbackClearWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        private static func resolveActiveScreen(from view: UIView?) -> UIScreen? {
            if let screen = view?.window?.windowScene?.screen {
                return screen
            }
            let windowScenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            if let activeScene = windowScenes.first(where: { $0.activationState == .foregroundActive }) {
                return activeScene.screen
            }
            return windowScenes.first?.screen
        }
    }
}

// MARK: - Floating Liquid Glass Gesture HUD Overlay (Always Hit-Testing Disabled)

struct PlayerGestureHUDView: View {
    let feedback: GestureFeedback?

    var body: some View {
        ZStack {
            if let feedback {
                switch feedback {
                case .brightness(let value):
                    VStack {
                        sliderStatusPill(
                            icon: value < 0.35 ? "sun.min.fill" : "sun.max.fill",
                            iconColor: CineTheme.gold,
                            title: "亮度",
                            ratio: value
                        )
                        .padding(.top, 44)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))

                case .volume(let value):
                    VStack {
                        sliderStatusPill(
                            icon: volumeIcon(for: value),
                            iconColor: CineTheme.accentCyan,
                            title: "音量",
                            ratio: value
                        )
                        .padding(.top, 44)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))

                case .seek(let targetTime, let deltaSeconds, let duration):
                    seekFeedbackCard(
                        targetTime: targetTime,
                        deltaSeconds: deltaSeconds,
                        duration: duration
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))

                case .doubleTap(let zone, let seekSeconds, let isPlaying):
                    doubleTapOverlay(zone: zone, seekSeconds: seekSeconds, isPlaying: isPlaying)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))

                case .speedBoost(let rate):
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(CineTheme.gold)
                            Text("\(String(format: "%.2gx", rate)) 倍速快进中")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Image(systemName: "forward.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(CineTheme.accentCyan)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .liquidGlassPill(prominent: false, interactive: false)
                        .padding(.top, 38)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.16), value: feedback)
        .allowsHitTesting(false)
    }

    private func sliderStatusPill(
        icon: String,
        iconColor: Color,
        title: String,
        ratio: Double
    ) -> some View {
        let clamped = min(max(ratio, 0.0), 1.0)
        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(iconColor)
                .frame(width: 20)

            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.88))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.20))
                    .frame(width: 112, height: 6)
                Capsule()
                    .fill(CineTheme.accentFluidGradient)
                    .frame(width: max(4, 112 * clamped), height: 6)
            }

            Text("\(Int((clamped * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .liquidGlassPill(prominent: false, interactive: false)
    }

    private func seekFeedbackCard(
        targetTime: Double,
        deltaSeconds: Double,
        duration: Double
    ) -> some View {
        let ratio = duration > 0 ? min(max(targetTime / duration, 0.0), 1.0) : 0.0
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: deltaSeconds >= 0 ? "forward.fill" : "backward.fill")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(CineTheme.accentCyan)
                Text(formatSignedSeekDelta(deltaSeconds))
                    .font(.title3.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
            }

            Text("\(formatPlayerClock(targetTime)) / \(formatPlayerClock(duration))")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.white.opacity(0.82))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.20))
                    .frame(width: 168, height: 5)
                Capsule()
                    .fill(CineTheme.accentFluidGradient)
                    .frame(width: max(5, 168 * ratio), height: 5)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .liquidGlassCard(cornerRadius: 20, tint: CineTheme.accent, tintOpacity: 0.12)
    }

    @ViewBuilder
    private func doubleTapOverlay(
        zone: DoubleTapZone,
        seekSeconds: Int,
        isPlaying: Bool
    ) -> some View {
        switch zone {
        case .left:
            HStack {
                VStack(spacing: 6) {
                    Image(systemName: "gobackward")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(CineTheme.accentCyan)
                    Text("-\(seekSeconds) 秒")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .liquidGlassCard(cornerRadius: 22, tint: CineTheme.accent, tintOpacity: 0.14)
                .padding(.leading, 56)

                Spacer()
            }

        case .right:
            HStack {
                Spacer()

                VStack(spacing: 6) {
                    Image(systemName: "goforward")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(CineTheme.accentCyan)
                    Text("+\(seekSeconds) 秒")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .liquidGlassCard(cornerRadius: 22, tint: CineTheme.accent, tintOpacity: 0.14)
                .padding(.trailing, 56)
            }

        case .center:
            VStack(spacing: 8) {
                Image(systemName: isPlaying ? "play.fill" : "pause.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text(isPlaying ? "继续播放" : "已暂停")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.08)
        }
    }

    private func volumeIcon(for value: Double) -> String {
        if value <= 0.001 {
            return "speaker.slash.fill"
        } else if value < 0.34 {
            return "speaker.wave.1.fill"
        } else if value < 0.68 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }
}
