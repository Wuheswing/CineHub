import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        Group {
            if store.watchHistory.isEmpty {
                ContentUnavailableView(
                    "暂无观看记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("你播放过的电影和剧集会自动记录进度，方便下次断点续播。")
                )
            } else {
                List {
                    ForEach(store.watchHistory, id: \.progress.mediaKey) { entry in
                        Button {
                            Task { await store.play(item: entry.item, episode: entry.episode) }
                        } label: {
                            HStack(spacing: 16) {
                                RemoteArtworkImage(
                                    urlString: entry.episode?.stillURL ?? entry.item.backdropURL ?? entry.item.posterURL,
                                    fallbackIcon: "play.rectangle"
                                )
                                .frame(width: 140, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.item.title)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                    if let ep = entry.episode {
                                        Text("\(ep.shortCode) · \(ep.title)")
                                            .font(.subheadline)
                                            .foregroundStyle(CineTheme.textSecondary)
                                    }
                                    ProgressView(value: entry.progress.progressRatio)
                                        .tint(entry.progress.isCompleted ? .green : CineTheme.accent)
                                    HStack {
                                        Text(entry.progress.isCompleted ? "已看完" : "剩余约 \(entry.progress.remainingMinutes) 分钟")
                                        Spacer()
                                        Text(entry.progress.updatedAt, style: .relative)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(CineTheme.textSecondary)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .listRowBackground(
                            Rectangle()
                                .fill(.ultraThinMaterial)
                                .overlay(Color.white.opacity(0.03))
                        )
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(CineLiquidBackground())
        .navigationTitle("观看记录")
    }
}
