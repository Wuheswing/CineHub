import SwiftUI
import UIKit

enum MediaSortField: String, CaseIterable, Identifiable {
    case recentlyAdded = "最近添加"
    case rating = "评分"
    case year = "年份"
    case title = "名称"
    case fileSize = "文件大小"

    var id: String { rawValue }

    var defaultAscending: Bool {
        switch self {
        case .title: return true
        case .recentlyAdded, .rating, .year, .fileSize: return false
        }
    }
}

enum WatchedStateFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case unwatched = "未看"
    case inProgress = "在看"
    case watched = "已看"

    var id: String { rawValue }
}

enum QualityFilterOption: String, CaseIterable, Identifiable {
    case all = "全部"
    case uhd4K = "4K"
    case hdr = "HDR"
    case fhd1080 = "1080P"

    var id: String { rawValue }
}

struct MediaGridView: View {
    @EnvironmentObject private var store: LibraryStore

    let title: String
    let items: [MediaItem]
    let registersNavigationDestination: Bool

    @State private var searchText = ""
    @State private var watchedFilter: WatchedStateFilter = .all
    @State private var qualityFilter: QualityFilterOption = .all
    @State private var selectedSourceID: UUID? = nil
    @State private var selectedGenre: String? = nil
    @State private var activePersonFilter: String? = nil
    @State private var showFilterPanel: Bool = true

    @State private var sortField: MediaSortField = .recentlyAdded
    @State private var sortAscending: Bool = false

    @State private var matchingItem: MediaItem?
    @State private var activeScrubLetter: String? = nil

    private static let indexAlphabet: [String] = [
        "A", "B", "C", "D", "E", "F", "G",
        "H", "I", "J", "K", "L", "M", "N",
        "O", "P", "Q", "R", "S", "T", "U",
        "V", "W", "X", "Y", "Z", "#"
    ]

    init(
        title: String,
        items: [MediaItem],
        initialGenre: String? = nil,
        personFilter: String? = nil,
        registersNavigationDestination: Bool = true
    ) {
        self.title = title
        self.items = items
        self.registersNavigationDestination = registersNavigationDestination
        _selectedGenre = State(initialValue: initialGenre)
        _activePersonFilter = State(initialValue: personFilter)
    }

    private var gridColumns: [GridItem] {
        let density = store.settings.posterDensity
        return [
            GridItem(.adaptive(minimum: density.minColumnWidth, maximum: density.maxColumnWidth), spacing: 20)
        ]
    }

    private var realSources: [MediaSource] {
        store.sources.filter { $0.type != .demo }
    }

    private var availableGenres: [String] {
        Array(Set(items.flatMap(\.genres))).sorted()
    }

    private var activeFilterCount: Int {
        var count = 0
        if watchedFilter != .all { count += 1 }
        if qualityFilter != .all { count += 1 }
        if selectedSourceID != nil { count += 1 }
        if selectedGenre != nil { count += 1 }
        if activePersonFilter != nil { count += 1 }
        return count
    }

    private var filteredItems: [MediaItem] {
        var list = items

        if let person = activePersonFilter, !person.isEmpty {
            list = list.filter { Self.matchesPerson(person, in: $0) }
        }

        if !searchText.isEmpty {
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                list = list.filter { item in
                    item.title.lowercased().contains(q)
                        || (item.originalTitle?.lowercased().contains(q) ?? false)
                        || (item.director?.lowercased().contains(q) ?? false)
                        || item.cast.contains(where: { $0.lowercased().contains(q) })
                        || item.genres.contains(where: { $0.lowercased().contains(q) })
                }
            }
        }

        if watchedFilter != .all {
            list = list.filter { matchesWatchedFilter($0) }
        }

        if qualityFilter != .all {
            list = list.filter { Self.matchesQualityFilter(qualityFilter, item: $0) }
        }

        if let sourceID = selectedSourceID {
            list = list.filter { item in
                if item.sourceID == sourceID { return true }
                if let installments = item.seriesInstallments {
                    return installments.contains { $0.sourceID == sourceID }
                }
                return false
            }
        }

        if let genre = selectedGenre {
            list = list.filter { $0.genres.contains(genre) }
        }

        list.sort { lhs, rhs in
            compareItems(lhs, rhs)
        }
        return list
    }

    private var firstItemIDByLetter: [String: String] {
        var map: [String: String] = [:]
        for item in filteredItems {
            let letter = item.sortFirstLetter
            if map[letter] == nil {
                map[letter] = item.id
            }
        }
        return map
    }

    var body: some View {
        Group {
            if registersNavigationDestination {
                coreGridBody
                    .navigationDestination(for: MediaItem.self) { item in
                        MediaDetailView(item: item)
                    }
            } else {
                coreGridBody
            }
        }
    }

    private var coreGridBody: some View {
        ScrollViewReader { scrollProxy in
            ZStack(alignment: .trailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ScanningBannerView()

                        if showFilterPanel || activeFilterCount > 0 {
                            vidHubMultiFilterBar
                        }

                        if filteredItems.isEmpty {
                            ContentUnavailableView(
                                activeFilterCount > 0 || !searchText.isEmpty ? "没有符合筛选条件的影片" : "暂无内容",
                                systemImage: "film.stack",
                                description: Text(
                                    activeFilterCount > 0 || !searchText.isEmpty
                                        ? "尝试放宽筛选条件或点击重置筛选。"
                                        : "请先在「文件源」中添加 WebDAV 或百度网盘并扫描刮削目录。"
                                )
                            )
                            .padding(.top, 72)
                        } else {
                            LazyVGrid(columns: gridColumns, spacing: 24) {
                                ForEach(filteredItems) { item in
                                    let watched = store.isItemWatched(item)
                                    NavigationLink(value: item) {
                                        PosterCardView(
                                            item: item,
                                            progress: store.displayProgress(for: item),
                                            isWatched: watched
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id(item.id)
                                    .contextMenu {
                                        posterContextMenu(for: item, isWatched: watched)
                                    }
                                }
                            }
                            .padding(.leading, 20)
                            .padding(.trailing, filteredItems.count >= 6 ? 38 : 20)
                            .padding(.bottom, 44)
                        }
                    }
                    .padding(.top, 8)
                }

                if filteredItems.count >= 6 {
                    alphabetIndexBar(scrollProxy: scrollProxy)
                        .padding(.trailing, 6)
                }

                if let letter = activeScrubLetter {
                    Text(letter)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 74, height: 74)
                        .liquidGlassCard(cornerRadius: 22, tint: CineTheme.accent, tintOpacity: 0.25)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .background(CineLiquidBackground())
        .navigationTitle("\(title) (\(filteredItems.count))")
        .searchable(text: $searchText, prompt: "搜索片名、原名、导演、演员或类型")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        showFilterPanel.toggle()
                    }
                } label: {
                    Label(
                        activeFilterCount > 0 ? "筛选 (\(activeFilterCount))" : "筛选",
                        systemImage: activeFilterCount > 0
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                }

                posterDensityMenu

                sortToolbarMenu
            }
        }
        .sheet(item: $matchingItem) { target in
            TMDBMatchSheet(item: target)
                .environmentObject(store)
        }
    }

    // MARK: - VidHub Multi-Filter Bar

    private var vidHubMultiFilterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let person = activePersonFilter {
                HStack(spacing: 8) {
                    Label("人物筛选：\(person)", systemImage: "person.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            activePersonFilter = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 20)
            }

            // Row 1: Watched State + Quality + Reset
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WatchedStateFilter.allCases) { opt in
                        filterPill(
                            title: opt.rawValue,
                            isSelected: watchedFilter == opt,
                            tint: CineTheme.accent
                        ) {
                            watchedFilter = opt
                        }
                    }

                    Divider()
                        .frame(height: 18)
                        .overlay(.white.opacity(0.22))
                        .padding(.horizontal, 4)

                    ForEach(QualityFilterOption.allCases) { qOpt in
                        filterPill(
                            title: qOpt == .all ? "全部画质" : qOpt.rawValue,
                            isSelected: qualityFilter == qOpt,
                            tint: CineTheme.accentViolet
                        ) {
                            qualityFilter = qOpt
                        }
                    }

                    if activeFilterCount > 0 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                watchedFilter = .all
                                qualityFilter = .all
                                selectedSourceID = nil
                                selectedGenre = nil
                                activePersonFilter = nil
                            }
                        } label: {
                            Label("重置", systemImage: "arrow.counterclockwise")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundStyle(CineTheme.accentCyan)
                                .liquidGlassPill(prominent: false, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }

            // Row 2 (conditional): Source filter when > 1 non-demo source exists
            if realSources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(
                            title: "全部片源",
                            isSelected: selectedSourceID == nil,
                            tint: CineTheme.accent
                        ) {
                            selectedSourceID = nil
                        }

                        ForEach(realSources) { source in
                            filterPill(
                                title: source.name,
                                isSelected: selectedSourceID == source.id,
                                tint: CineTheme.accent
                            ) {
                                selectedSourceID = (selectedSourceID == source.id) ? nil : source.id
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            // Row 3: Genres
            if !availableGenres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(
                            title: "全部类型",
                            isSelected: selectedGenre == nil,
                            tint: CineTheme.accent
                        ) {
                            selectedGenre = nil
                        }

                        ForEach(availableGenres, id: \.self) { genre in
                            filterPill(
                                title: genre,
                                isSelected: selectedGenre == genre,
                                tint: CineTheme.accent
                            ) {
                                selectedGenre = (selectedGenre == genre) ? nil : genre
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func filterPill(
        title: String,
        isSelected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                action()
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 7.5)
                .foregroundStyle(.white)
                .liquidGlassPill(prominent: isSelected, tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Toolbar Menus

    private var posterDensityMenu: some View {
        Menu {
            Picker(
                "海报尺寸",
                selection: Binding(
                    get: { store.settings.posterDensity },
                    set: { newValue in
                        store.settings.posterDensity = newValue
                        store.saveSettings()
                    }
                )
            ) {
                ForEach(PosterDensity.allCases) { density in
                    Text(density.displayName).tag(density)
                }
            }
        } label: {
            Label("海报尺寸", systemImage: "square.grid.3x3")
        }
    }

    private var sortToolbarMenu: some View {
        Menu {
            Section("排序字段") {
                ForEach(MediaSortField.allCases) { field in
                    Button {
                        if sortField == field {
                            sortAscending.toggle()
                        } else {
                            sortField = field
                            sortAscending = field.defaultAscending
                        }
                    } label: {
                        HStack {
                            Text(field.rawValue)
                            if sortField == field {
                                Image(systemName: sortAscending ? "arrow.up" : "arrow.down")
                            }
                        }
                    }
                }
            }

            Section("排序方向") {
                Button {
                    sortAscending = true
                } label: {
                    Label("升序排列", systemImage: sortAscending ? "checkmark" : "arrow.up")
                }

                Button {
                    sortAscending = false
                } label: {
                    Label("降序排列", systemImage: !sortAscending ? "checkmark" : "arrow.down")
                }
            }
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down")
        }
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func posterContextMenu(for item: MediaItem, isWatched: Bool) -> some View {
        Button {
            Task { await store.play(item: item) }
        } label: {
            Label("立即播放", systemImage: "play.fill")
        }

        Button {
            matchingItem = item
        } label: {
            Label("手动匹配 TMDB", systemImage: "wand.and.stars")
        }

        Button {
            store.markItemWatched(item, watched: !isWatched)
        } label: {
            Label(
                isWatched ? "标为未看" : "标记已看",
                systemImage: isWatched ? "arrow.uturn.backward.circle" : "checkmark.circle"
            )
        }

        Button {
            store.toggleFavorite(for: item.id)
        } label: {
            Label(
                item.isFavorite ? "取消收藏" : "收藏",
                systemImage: item.isFavorite ? "heart.slash" : "heart"
            )
        }

        Button {
            Task { await store.refreshMetadata(for: item) }
        } label: {
            Label("刷新元数据", systemImage: "arrow.clockwise")
        }

        Divider()

        Button(role: .destructive) {
            store.removeItem(item)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // MARK: - A–Z # Pinyin Quick-Jump Index Bar

    private func alphabetIndexBar(scrollProxy: ScrollViewProxy) -> some View {
        let letterMap = firstItemIDByLetter
        let rowHeight: CGFloat = 16.5

        return VStack(spacing: 1) {
            ForEach(Self.indexAlphabet, id: \.self) { letter in
                let hasMatch = (letterMap[letter] != nil)
                Text(letter)
                    .font(.system(size: 10, weight: hasMatch ? .bold : .medium, design: .rounded))
                    .foregroundStyle(
                        activeScrubLetter == letter
                            ? CineTheme.accentCyan
                            : (hasMatch ? .white.opacity(0.90) : .white.opacity(0.28))
                    )
                    .frame(width: 22, height: rowHeight)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 2)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let adjustedY = value.location.y - 8
                    let idx = min(max(Int(adjustedY / (rowHeight + 1)), 0), Self.indexAlphabet.count - 1)
                    let letter = Self.indexAlphabet[idx]
                    guard activeScrubLetter != letter else { return }
                    activeScrubLetter = letter
                    if let targetID = letterMap[letter] {
                        let generator = UISelectionFeedbackGenerator()
                        generator.selectionChanged()
                        withAnimation(.easeOut(duration: 0.15)) {
                            scrollProxy.scrollTo(targetID, anchor: .top)
                        }
                    }
                }
                .onEnded { _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        activeScrubLetter = nil
                    }
                }
        )
    }

    // MARK: - Filtering & Sorting Helpers

    private func matchesWatchedFilter(_ item: MediaItem) -> Bool {
        let completed = store.isItemWatched(item)
        switch watchedFilter {
        case .all:
            return true
        case .watched:
            return completed
        case .inProgress:
            if completed { return false }
            if let prog = store.displayProgress(for: item), !prog.isCompleted, prog.positionSeconds >= 5 {
                return true
            }
            if item.isMovieSeries, let installments = item.seriesInstallments {
                return installments.contains { movie in
                    if let p = store.progressMap[movie.id] {
                        return p.isCompleted || p.positionSeconds >= 5
                    }
                    return false
                }
            }
            if item.type == .tvShow {
                return item.episodes.contains { ep in
                    if let p = store.progressMap[ep.id] {
                        return p.isCompleted || p.positionSeconds >= 5
                    }
                    return false
                }
            }
            return false
        case .unwatched:
            if completed { return false }
            if let prog = store.displayProgress(for: item), !prog.isCompleted, prog.positionSeconds >= 5 {
                return false
            }
            if item.isMovieSeries, let installments = item.seriesInstallments {
                let startedAny = installments.contains { movie in
                    if let p = store.progressMap[movie.id] {
                        return p.isCompleted || p.positionSeconds >= 5
                    }
                    return false
                }
                return !startedAny
            }
            if item.type == .tvShow {
                let startedAny = item.episodes.contains { ep in
                    if let p = store.progressMap[ep.id] {
                        return p.isCompleted || p.positionSeconds >= 5
                    }
                    return false
                }
                return !startedAny
            }
            return true
        }
    }

    private static func matchesQualityFilter(_ filter: QualityFilterOption, item: MediaItem) -> Bool {
        let allTags: [String]
        if let installments = item.seriesInstallments {
            allTags = item.qualityTags + installments.flatMap(\.qualityTags)
        } else {
            allTags = item.qualityTags + item.episodes.flatMap(\.qualityTags)
        }

        switch filter {
        case .all:
            return true
        case .uhd4K:
            return allTags.contains { $0.uppercased() == "4K" }
        case .hdr:
            return allTags.contains {
                let u = $0.uppercased()
                return u.contains("HDR") || u.contains("DOLBY VISION")
            }
        case .fhd1080:
            return allTags.contains { $0.uppercased() == "1080P" }
        }
    }

    private static func matchesPerson(_ person: String, in item: MediaItem) -> Bool {
        let target = person.lowercased()
        let checkSingle: (MediaItem) -> Bool = { entry in
            if let dir = entry.director?.lowercased(), dir.contains(target) {
                return true
            }
            return entry.cast.contains { $0.lowercased().contains(target) }
        }
        if checkSingle(item) { return true }
        if let installments = item.seriesInstallments {
            return installments.contains { checkSingle($0) }
        }
        return false
    }

    private static func effectiveFileSize(for item: MediaItem) -> Int64 {
        if let size = item.fileSize, size > 0 {
            return size
        }
        if let installments = item.seriesInstallments {
            return installments.compactMap(\.fileSize).reduce(Int64(0), +)
        }
        if !item.episodes.isEmpty {
            return item.episodes.compactMap(\.fileSize).reduce(Int64(0), +)
        }
        return 0
    }

    private func compareItems(_ lhs: MediaItem, _ rhs: MediaItem) -> Bool {
        switch sortField {
        case .recentlyAdded:
            if lhs.addedAt != rhs.addedAt {
                return sortAscending ? (lhs.addedAt < rhs.addedAt) : (lhs.addedAt > rhs.addedAt)
            }
        case .rating:
            let lr = lhs.rating ?? 0
            let rr = rhs.rating ?? 0
            if lr != rr {
                return sortAscending ? (lr < rr) : (lr > rr)
            }
        case .year:
            let ly = lhs.year ?? 0
            let ry = rhs.year ?? 0
            if ly != ry {
                return sortAscending ? (ly < ry) : (ly > ry)
            }
        case .title:
            let cmp = lhs.title.localizedStandardCompare(rhs.title)
            if cmp != .orderedSame {
                return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            }
        case .fileSize:
            let ls = Self.effectiveFileSize(for: lhs)
            let rs = Self.effectiveFileSize(for: rhs)
            if ls != rs {
                return sortAscending ? (ls < rs) : (ls > rs)
            }
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}
