import SwiftUI

enum MediaSortOption: String, CaseIterable, Identifiable {
    case recentlyAdded = "最近添加"
    case ratingDesc = "评分最高"
    case yearDesc = "最新年份"
    case titleAsc = "按名称"

    var id: String { rawValue }
}

struct MediaGridView: View {
    @EnvironmentObject private var store: LibraryStore

    let title: String
    let items: [MediaItem]

    @State private var searchText = ""
    @State private var selectedGenre: String? = nil
    @State private var sortOption: MediaSortOption = .recentlyAdded

    private let columns = [
        GridItem(.adaptive(minimum: 155, maximum: 195), spacing: 20)
    ]

    private var availableGenres: [String] {
        Array(Set(items.flatMap(\.genres))).sorted()
    }

    private var filteredItems: [MediaItem] {
        var list = items
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.title.lowercased().contains(q)
                    || ($0.originalTitle?.lowercased().contains(q) ?? false)
                    || $0.genres.contains(where: { $0.lowercased().contains(q) })
            }
        }
        if let genre = selectedGenre {
            list = list.filter { $0.genres.contains(genre) }
        }
        switch sortOption {
        case .recentlyAdded:
            list.sort { $0.addedAt > $1.addedAt }
        case .ratingDesc:
            list.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
        case .yearDesc:
            list.sort { ($0.year ?? 0) > ($1.year ?? 0) }
        case .titleAsc:
            list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScanningBannerView()

                if !availableGenres.isEmpty {
                    genreFilterBar
                }

                if filteredItems.isEmpty {
                    ContentUnavailableView(
                        "暂无内容",
                        systemImage: "film.stack",
                        description: Text("请先在「文件源」中添加 WebDAV 或百度网盘并扫描刮削目录。")
                    )
                    .padding(.top, 80)
                } else {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(filteredItems) { item in
                            NavigationLink(value: item) {
                                PosterCardView(
                                    item: item,
                                    progress: store.progressMap[item.id]
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    Task { await store.play(item: item) }
                                } label: {
                                    Label("立即播放", systemImage: "play.fill")
                                }
                                Button {
                                    store.toggleFavorite(for: item.id)
                                } label: {
                                    Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.slash" : "heart")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    store.removeItem(item)
                                } label: {
                                    Label("从海报墙删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                }
            }
            .padding(.top, 8)
        }
        .background(CineTheme.bgPrimary.ignoresSafeArea())
        .navigationTitle("\(title) (\(filteredItems.count))")
        .searchable(text: $searchText, prompt: "搜索片名、原名或类型")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序方式", selection: $sortOption) {
                        ForEach(MediaSortOption.allCases) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .navigationDestination(for: MediaItem.self) { item in
            MediaDetailView(item: item)
        }
    }

    private var genreFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                genreChip(title: "全部", isSelected: selectedGenre == nil) {
                    selectedGenre = nil
                }
                ForEach(availableGenres, id: \.self) { genre in
                    genreChip(title: genre, isSelected: selectedGenre == genre) {
                        selectedGenre = (selectedGenre == genre) ? nil : genre
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func genreChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected ? CineTheme.accent : CineTheme.bgCard,
                    in: Capsule()
                )
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}
