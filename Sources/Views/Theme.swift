import SwiftUI

enum CineTheme {
    static let bgPrimary = Color(red: 0.043, green: 0.055, blue: 0.098)
    static let bgElevated = Color(red: 0.086, green: 0.106, blue: 0.173)
    static let bgCard = Color(red: 0.114, green: 0.137, blue: 0.216)
    static let accent = Color(red: 0.310, green: 0.518, blue: 0.961)
    static let gold = Color(red: 0.980, green: 0.765, blue: 0.247)
    static let textSecondary = Color.white.opacity(0.68)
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
                        .tint(.white.opacity(0.7))
                } else {
                    Image(systemName: fallbackIcon)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                    if let titleOverlay {
                        Text(titleOverlay)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 10)
                    }
                }
            }
        }
    }
}

// MARK: - Poster Card (2:3)

struct PosterCardView: View {
    let item: MediaItem
    var progress: PlaybackProgress? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottom) {
                RemoteArtworkImage(
                    urlString: item.posterURL ?? item.backdropURL,
                    fallbackIcon: item.type == .tvShow ? "tv" : "film",
                    titleOverlay: item.title
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if let firstTag = item.qualityTags.first {
                        Text(firstTag)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.68), in: Capsule())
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
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.68), in: Capsule())
                        .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                )

                if let progress, progress.progressRatio > 0.02, !progress.isCompleted {
                    GeometryReader { geo in
                        VStack {
                            Spacer()
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(.black.opacity(0.65))
                                    .frame(height: 4)
                                Rectangle()
                                    .fill(CineTheme.accent)
                                    .frame(width: geo.size.width * progress.progressRatio, height: 4)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let year = item.year {
                        Text("\(year)")
                    }
                    if item.type == .tvShow {
                        Text("共 \(item.episodes.count) 集")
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

// MARK: - Continue Watching Card (16:9)

struct ContinueWatchingCardView: View {
    let item: MediaItem
    let episode: EpisodeItem?
    let progress: PlaybackProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                RemoteArtworkImage(
                    urlString: episode?.stillURL ?? item.backdropURL ?? item.posterURL,
                    fallbackIcon: "play.rectangle.fill"
                )
                .frame(width: 280, height: 158)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                LinearGradient(
                    colors: [.clear, .black.opacity(0.85)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                        Spacer()
                        Text("剩余 \(progress.remainingMinutes) 分钟")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    ProgressView(value: progress.progressRatio)
                        .tint(CineTheme.accent)
                }
                .padding(12)
            }
            .frame(width: 280, height: 158)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            )

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text(episode.map { "\($0.shortCode) · \($0.title)" } ?? "电影 · 继续观看")
                .font(.caption)
                .foregroundStyle(CineTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(width: 280)
    }
}

// MARK: - Live Scanning Status Banner

struct ScanningBannerView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        if store.isScanning {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(CineTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.scanStatusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    ProgressView(value: store.scanProgress)
                        .tint(CineTheme.accent)
                }
                Button("停止") {
                    store.cancelScan()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.14), in: Capsule())
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CineTheme.bgCard.opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(CineTheme.accent.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }
}
