import SwiftUI

enum CineTheme {
    static let bgPrimary = Color(red: 0.027, green: 0.039, blue: 0.078)
    static let bgElevated = Color(red: 0.078, green: 0.102, blue: 0.173)
    static let bgCard = Color(red: 0.106, green: 0.133, blue: 0.220)
    static let accent = Color(red: 0.310, green: 0.518, blue: 0.961)
    static let accentCyan = Color(red: 0.330, green: 0.810, blue: 0.980)
    static let accentViolet = Color(red: 0.510, green: 0.370, blue: 0.960)
    static let gold = Color(red: 0.980, green: 0.765, blue: 0.247)
    static let textSecondary = Color.white.opacity(0.72)

    static let glassRimGradient = LinearGradient(
        colors: [
            .white.opacity(0.42),
            .white.opacity(0.10),
            accentCyan.opacity(0.22)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let accentFluidGradient = LinearGradient(
        colors: [
            accent.opacity(0.92),
            accentCyan.opacity(0.78)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Ambient Liquid Glass Canvas Background

struct CineLiquidBackground: View {
    var artworkURL: String? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.024, green: 0.035, blue: 0.075),
                        Color(red: 0.039, green: 0.055, blue: 0.118),
                        Color(red: 0.020, green: 0.027, blue: 0.059)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Soft atmospheric bleed from currently featured poster/backdrop
                if let artworkURL, let url = URL(string: artworkURL) {
                    AsyncImage(url: url) { phase in
                        if case .success(let img) = phase {
                            img
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .blur(radius: 72)
                                .opacity(0.20)
                                .saturation(1.35)
                        }
                    }
                    .animation(.easeInOut(duration: 0.6), value: artworkURL)
                }

                // Aurora radial light pools giving translucent glass cards real color refraction
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [CineTheme.accent.opacity(0.26), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: max(geo.size.width * 0.45, 280)
                        )
                    )
                    .frame(width: max(geo.size.width * 0.9, 560), height: max(geo.size.width * 0.9, 560))
                    .position(x: geo.size.width * 0.14, y: geo.size.height * 0.10)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [CineTheme.accentViolet.opacity(0.20), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: max(geo.size.width * 0.42, 260)
                        )
                    )
                    .frame(width: max(geo.size.width * 0.84, 520), height: max(geo.size.width * 0.84, 520))
                    .position(x: geo.size.width * 0.88, y: geo.size.height * 0.24)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [CineTheme.accentCyan.opacity(0.14), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: max(geo.size.width * 0.40, 240)
                        )
                    )
                    .frame(width: max(geo.size.width * 0.8, 480), height: max(geo.size.width * 0.8, 480))
                    .position(x: geo.size.width * 0.56, y: geo.size.height * 0.92)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Liquid Glass Surface Modifiers (iPadOS 17–26, native .glassEffect on iOS 26+)

private struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color
    let tintOpacity: Double

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(tintOpacity + 0.05),
                                tint.opacity(tintOpacity * 0.4),
                                CineTheme.accentCyan.opacity(0.03)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay(alignment: .top) {
                // Subtle caustic specular highlight band along the top inner edge
                LinearGradient(
                    colors: [.white.opacity(0.32), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 1.5)
                .padding(.horizontal, max(cornerRadius * 0.65, 10))
                .opacity(0.75)
                .allowsHitTesting(false)
            }
            .overlay {
                shape
                    .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.30), radius: 16, x: 0, y: 10)
    }
}

private struct LiquidGlassPillModifier: ViewModifier {
    let prominent: Bool
    let tint: Color
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominent {
            content
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(
                            LinearGradient(
                                colors: [tint.opacity(0.95), CineTheme.accentCyan.opacity(0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        Capsule().fill(
                            LinearGradient(
                                colors: [.white.opacity(0.28), .clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                    }
                }
                .overlay {
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.65), .white.opacity(0.18), CineTheme.accentCyan.opacity(0.45)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
                .clipShape(Capsule())
                .shadow(color: tint.opacity(0.38), radius: 12, x: 0, y: 5)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(
                        interactive ? .regular.interactive() : .regular,
                        in: Capsule()
                    )
            } else {
                fallbackCapsule(content: content)
            }
            #else
            fallbackCapsule(content: content)
            #endif
        }
    }

    private func fallbackCapsule(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.22), radius: 8, x: 0, y: 4)
    }
}

private struct LiquidGlassCircleModifier: ViewModifier {
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: Circle()
                )
        } else {
            fallbackCircle(content: content)
        }
        #else
        fallbackCircle(content: content)
        #endif
    }

    private func fallbackCircle(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(
                        LinearGradient(
                            colors: [.white.opacity(0.18), .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(Circle())
            .shadow(color: .black.opacity(0.28), radius: 10, x: 0, y: 5)
    }
}

extension View {
    func liquidGlassCard(
        cornerRadius: CGFloat = 20,
        tint: Color = .white,
        tintOpacity: Double = 0.06
    ) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tint: tint, tintOpacity: tintOpacity))
    }

    func liquidGlassPill(
        prominent: Bool = false,
        tint: Color = CineTheme.accent,
        interactive: Bool = true
    ) -> some View {
        modifier(LiquidGlassPillModifier(prominent: prominent, tint: tint, interactive: interactive))
    }

    func liquidGlassCircle(interactive: Bool = true) -> some View {
        modifier(LiquidGlassCircleModifier(interactive: interactive))
    }
}

// MARK: - Artwork Image Loader

struct RemoteArtworkImage: View {
    let urlString: String?
    var fallbackIcon: String = "film"
    var titleOverlay: String? = nil

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.25))) { phase in
                    switch phase {
                    case .empty:
                        placeholderView(loading: true)
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        placeholderView(loading: false)
                    @unknown default:
                        placeholderView(loading: false)
                    }
                }
            } else {
                placeholderView(loading: false)
            }
        }
        .clipped()
    }

    private func placeholderView(loading: Bool) -> some View {
        ZStack {
            LinearGradient(
                colors: [CineTheme.bgCard, CineTheme.bgElevated],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                if loading {
                    ProgressView()
                        .tint(.white.opacity(0.75))
                } else {
                    Image(systemName: fallbackIcon)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.white.opacity(0.40))
                    if let titleOverlay {
                        Text(titleOverlay)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.70))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 10)
                    }
                }
            }
        }
    }
}

// MARK: - Poster Card (2:3, with Liquid Glass & Series Stack Visual)

struct PosterCardView: View {
    let item: MediaItem
    var progress: PlaybackProgress? = nil

    private var showsStackLayers: Bool {
        item.isMovieSeries || item.seasonNumbers.count > 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .top) {
                // Stacked glass plates behind the poster for multi-part movie series or multi-season TV shows
                if showsStackLayers {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                        )
                        .padding(.horizontal, 14)
                        .frame(height: 18)
                        .offset(y: -10)

                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(.white.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(.white.opacity(0.24), lineWidth: 0.75)
                        )
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .offset(y: -5)
                }

                ZStack(alignment: .bottom) {
                    RemoteArtworkImage(
                        urlString: item.posterURL ?? item.backdropURL,
                        fallbackIcon: item.isMovieSeries ? "square.stack.fill" : (item.type == .tvShow ? "tv" : "film"),
                        titleOverlay: item.title
                    )
                    .aspectRatio(2.0 / 3.0, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if item.isMovieSeries {
                            HStack(spacing: 4) {
                                Image(systemName: "square.stack.fill")
                                    .font(.system(size: 9))
                                Text("合集 · \(item.installmentCount)部")
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background {
                                Capsule()
                                    .fill(.ultraThinMaterial)
                                    .overlay(Capsule().fill(CineTheme.accent.opacity(0.50)))
                            }
                            .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
                            .foregroundStyle(.white)
                            .padding(8)
                        } else if let firstTag = item.qualityTags.first {
                            Text(firstTag)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
                                .foregroundStyle(.white)
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if let rating = item.formattedRating {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(CineTheme.gold)
                                Text(rating)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
                            .padding(8)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if item.type == .tvShow && item.seasonNumbers.count > 1 {
                            Text("共 \(item.seasonNumbers.count) 季")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background {
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                        .overlay(Capsule().fill(CineTheme.accentViolet.opacity(0.42)))
                                }
                                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.bottom, (progress != nil && progress!.progressRatio > 0.02 && !progress!.isCompleted) ? 10 : 8)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1)
                            .allowsHitTesting(false)
                    }

                    if let progress, progress.progressRatio > 0.02, !progress.isCompleted {
                        GeometryReader { geo in
                            VStack {
                                Spacer()
                                ZStack(alignment: .leading) {
                                    Rectangle()
                                        .fill(.black.opacity(0.55))
                                        .frame(height: 4.5)
                                    Rectangle()
                                        .fill(CineTheme.accentFluidGradient)
                                        .frame(width: geo.size.width * progress.progressRatio, height: 4.5)
                                        .shadow(color: CineTheme.accentCyan.opacity(0.65), radius: 4)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(.top, showsStackLayers ? 8 : 0)
            .shadow(color: .black.opacity(0.42), radius: 14, x: 0, y: 8)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let span = item.yearSpanText {
                        Text(span)
                    }
                    if item.isMovieSeries {
                        Text("系列共 \(item.installmentCount) 部")
                            .foregroundStyle(CineTheme.accentCyan.opacity(0.9))
                    } else if item.type == .tvShow {
                        if item.seasonNumbers.count > 1 {
                            Text("\(item.seasonNumbers.count) 季 · \(item.episodes.count) 集")
                                .foregroundStyle(CineTheme.accentCyan.opacity(0.9))
                        } else {
                            Text("共 \(item.episodes.count) 集")
                        }
                    } else if let genre = item.genres.first {
                        Text(genre)
                    }
                }
                .font(.caption)
                .foregroundStyle(CineTheme.textSecondary)
                .lineLimit(1)
            }
        }
    }
}

// MARK: - Continue Watching Card (16:9 Liquid Glass)

struct ContinueWatchingCardView: View {
    let item: MediaItem
    let episode: EpisodeItem?
    let progress: PlaybackProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomLeading) {
                RemoteArtworkImage(
                    urlString: episode?.stillURL ?? item.backdropURL ?? item.posterURL,
                    fallbackIcon: "play.rectangle.fill"
                )
                .frame(width: 288, height: 162)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                LinearGradient(
                    colors: [.clear, .black.opacity(0.45), .black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .liquidGlassCircle(interactive: false)

                        Spacer()

                        Text("剩余 \(progress.remainingMinutes) 分钟")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 0.75))
                            .foregroundStyle(.white)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.white.opacity(0.22))
                                .frame(height: 5)
                            Capsule()
                                .fill(CineTheme.accentFluidGradient)
                                .frame(width: max(8, geo.size.width * progress.progressRatio), height: 5)
                                .shadow(color: CineTheme.accentCyan.opacity(0.6), radius: 4)
                        }
                    }
                    .frame(height: 5)
                }
                .padding(13)
            }
            .frame(width: 288, height: 162)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(CineTheme.glassRimGradient, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 8)

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text(episode.map { "\($0.shortCode) · \($0.title)" } ?? "电影 · 继续观看")
                .font(.caption)
                .foregroundStyle(CineTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(width: 288)
    }
}

// MARK: - Live Scanning Status Banner (Floating Liquid Glass)

struct ScanningBannerView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        if store.isScanning {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(CineTheme.accentCyan)
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.scanStatusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    ProgressView(value: store.scanProgress)
                        .tint(CineTheme.accentCyan)
                }
                Button("停止") {
                    store.cancelScan()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(.white)
                .liquidGlassPill(prominent: false, interactive: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlassCard(cornerRadius: 18, tint: CineTheme.accent, tintOpacity: 0.12)
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }
}
