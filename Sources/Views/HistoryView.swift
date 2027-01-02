import SwiftUI

enum WatchHistoryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case unfinished = "未看完"
    case completed = "已看完"

    var id: String { rawValue }
}

struct HistoryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selectedFilter: WatchHistoryFilter = .all
    @State private var showClearHistoryConfirm = false
    @State private var detailTargetItem: MediaItem?

    private var filteredHistory: [(item: MediaItem, episode: EpisodeItem?, progress: PlaybackProgress)] {
        switch selectedFilter {
        case .all:
            return store.watchHistory
        case .unfinished:
            return store.watchHistory.filter { !$0.progress.isCompleted }
        case .completed:
            return store.watchHistory.filter(\.progress.isCompleted)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !store.watchHistory.isEmpty {
                Picker("记录筛选", selection: $selectedFilter) {
                    ForEach(WatchHistoryFilter.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }

            if store.watchHistory.isEmpty {
                ContentUnavailableView(
                    "暂无观看记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("你播放过的电影和剧集会自动记录进度，方便下次断点续播。")
                )
            } else if filteredHistory.isEmpty {
                ContentUnavailableView(
                    selectedFilter == .unfinished ? "没有未看完的影片" : "暂无已看完的记录",
                    systemImage: "checkmark.circle",
                    description: Text("可切换上方分段查看其他记录。")
                )
            } else {
                List {
                    ForEach(filteredHistory, id: \.progress.mediaKey) { entry in
                        historyRow(entry)
                            .listRowBackground(
                                Rectangle()
                                    .fill(.ultraThinMaterial)
                                    .overlay(Color.white.opacity(0.03))
                            )
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.removeProgress(forMediaKey: entry.progress.mediaKey)
                                } label: {
                                    Label("删除记录", systemImage: "trash")
                                }

                                Button {
                                    toggleWatched(entry)
                                } label: {
                                    Label(
                                        entry.progress.isCompleted ? "标为未看" : "标记已看",
                                        systemImage: entry.progress.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle"
                                    )
                                }
                                .tint(entry.progress.isCompleted ? .orange : .green)
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    toggleWatched(entry)
                                } label: {
                                    Label(
                                        entry.progress.isCompleted ? "标为未看" : "标记已看",
                                        systemImage: entry.progress.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle.fill"
                                    )
                                }
                                .tint(entry.progress.isCompleted ? .orange : .green)
                            }
                            .contextMenu {
                                Button {
                                    Task { await store.play(item: entry.item, episode: entry.episode) }
                                } label: {
                                    Label(entry.progress.isCompleted ? "重新播放" : "继续播放", systemImage: "play.fill")
                                }

                                Button {
                                    detailTargetItem = store.resolvedItem(for: entry.item)
                                } label: {
                                    Label("查看影片详情", systemImage: "info.circle")
                                }

                                Button {
                                    toggleWatched(entry)
                                } label: {
                                    Label(
                                        entry.progress.isCompleted ? "标为未看" : "标记已看",
                                        systemImage: entry.progress.isCompleted ? "arrow.uturn.backward.circle" : "checkmark.circle"
                                    )
                                }

                                Divider()

                                Button(role: .destructive) {
                                    store.removeProgress(forMediaKey: entry.progress.mediaKey)
                                } label: {
                                    Label("删除记录", systemImage: "trash")
                                }
                            }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(CineLiquidBackground())
        .navigationTitle("观看记录")
        .toolbar {
            if !store.watchHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showClearHistoryConfirm = true
                    } label: {
                        Label("清空记录", systemImage: "trash")
                    }
                }
            }
        }
        .navigationDestination(item: $detailTargetItem) { target in
            MediaDetailView(item: target)
        }
        .confirmationDialog(
            "确认清空全部观看记录？",
            isPresented: $showClearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("清空全部记录", role: .destructive) {
                store.clearWatchHistory()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后所有影片的断点续播与已看状态将重置，已入库的海报墙不受影响。")
        }
    }

    private func historyRow(_ entry: (item: MediaItem, episode: EpisodeItem?, progress: PlaybackProgress)) -> some View {
        Button {
            Task { await store.play(item: entry.item, episode: entry.episode) }
        } label: {
            HStack(spacing: 16) {
                RemoteArtworkImage(
                    urlString: entry.episode?.stillURL ?? entry.item.backdropURL ?? entry.item.posterURL,
                    fallbackIcon: "play.rectangle",
                    maxPixelSize: 420
                )
                .frame(width: 140, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(CineTheme.glassRimGradient, lineWidth: 0.75)
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(entry.item.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if entry.progress.isCompleted {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }

                    if let ep = entry.episode {
                        Text("\(ep.shortCode) · \(ep.title)")
                            .font(.subheadline)
                            .foregroundStyle(CineTheme.textSecondary)
                            .lineLimit(1)
                    }

                    ProgressView(value: entry.progress.progressRatio)
                        .tint(entry.progress.isCompleted ? .green : CineTheme.accent)

                    HStack {
                        Text(entry.progress.isCompleted ? "已看完" : "剩余约 \(entry.progress.remainingMinutes) 分钟")
                            .foregroundStyle(entry.progress.isCompleted ? .green : CineTheme.textSecondary)
                        Spacer()
                        Text(entry.progress.updatedAt, style: .relative)
                    }
                    .font(.caption)
                    .foregroundStyle(CineTheme.textSecondary)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func toggleWatched(_ entry: (item: MediaItem, episode: EpisodeItem?, progress: PlaybackProgress)) {
        let newWatched = !entry.progress.isCompleted
        if let ep = entry.episode {
            store.markEpisodeWatched(ep, in: entry.item, watched: newWatched)
        } else {
            store.markItemWatched(entry.item, watched: newWatched)
        }
    }
}
