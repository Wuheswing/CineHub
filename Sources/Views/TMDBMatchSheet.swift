import SwiftUI

enum TMDBMatchScope: String, CaseIterable, Identifiable {
    case movie = "电影"
    case tvShow = "剧集"
    case all = "全部"

    var id: String { rawValue }

    var mediaTypeFilter: MediaType? {
        switch self {
        case .movie: return .movie
        case .tvShow: return .tvShow
        case .all: return nil
        }
    }
}

struct TMDBMatchSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem

    @State private var selectedInstallmentID: String?
    @State private var query: String
    @State private var yearText: String
    @State private var searchScope: TMDBMatchScope
    @State private var candidates: [TMDBCandidate] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var applyingCandidateID: String?
    @State private var errorMessage: String?

    init(item: MediaItem) {
        self.item = item
        let initialTarget = item.seriesInstallments?.first ?? item
        _selectedInstallmentID = State(initialValue: item.seriesInstallments?.first?.id)
        _query = State(initialValue: initialTarget.title)
        _yearText = State(initialValue: initialTarget.year.map(String.init) ?? "")
        _searchScope = State(initialValue: initialTarget.type == .tvShow ? .tvShow : .movie)
    }

    private var targetItem: MediaItem {
        if item.isMovieSeries,
           let installments = item.seriesInstallments,
           !installments.isEmpty {
            if let selID = selectedInstallmentID,
               let matched = installments.first(where: { $0.id == selID }) {
                return matched
            }
            return installments[0]
        }
        return store.resolvedItem(for: item)
    }

    private var isTMDBConfigured: Bool {
        !store.settings.tmdbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var parsedYear: Int? {
        let trimmed = yearText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let y = Int(trimmed), (1900...2100).contains(y) else {
            return nil
        }
        return y
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    targetSummaryBanner

                    if !isTMDBConfigured {
                        unconfiguredHintCard
                    }

                    searchControlCard

                    if let errorMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(14)
                        .liquidGlassCard(cornerRadius: 16, tint: .red, tintOpacity: 0.14)
                    }

                    resultsListSection
                }
                .padding(20)
            }
            .background(CineLiquidBackground(artworkURL: targetItem.backdropURL ?? targetItem.posterURL))
            .navigationTitle("手动匹配 TMDB")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
            .task {
                if isTMDBConfigured && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await performSearch()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Current Item & Series Installment Selector

    private var targetSummaryBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.isMovieSeries, let installments = item.seriesInstallments, installments.count > 1 {
                Text("选择要匹配的系列分部")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CineTheme.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(installments.enumerated()), id: \.element.id) { index, movie in
                            let isSelected = (targetItem.id == movie.id)
                            Button {
                                selectedInstallmentID = movie.id
                                query = movie.title
                                yearText = movie.year.map(String.init) ?? ""
                                searchScope = .movie
                                Task { await performSearch() }
                            } label: {
                                Text("第 \(index + 1) 部 · \(movie.title)")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(.white)
                                    .liquidGlassPill(prominent: isSelected, tint: CineTheme.accent, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Image(systemName: targetItem.type == .tvShow ? "tv.fill" : "film.fill")
                    .foregroundStyle(CineTheme.accentCyan)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(targetItem.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let tmdbID = targetItem.tmdbID {
                            Text("当前 TMDB #\(tmdbID)")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.12), in: Capsule())
                                .foregroundStyle(CineTheme.accentCyan)
                        }
                    }
                    if let path = targetItem.filePath ?? targetItem.episodes.first?.filePath {
                        Text(path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(CineTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
        }
        .padding(15)
        .liquidGlassCard(cornerRadius: 18)
    }

    private var unconfiguredHintCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "key.fill")
                .font(.title3)
                .foregroundStyle(CineTheme.gold)
            VStack(alignment: .leading, spacing: 5) {
                Text("尚未配置 TMDB API Key")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("请先前往左侧「设置 → TMDB 海报墙刮削设置」填入免费申请的 TMDB API Key (v3) 或 Bearer Token (v4)，即可搜索并一键纠正影片海报与分集信息。")
                    .font(.caption)
                    .foregroundStyle(CineTheme.textSecondary)
            }
            Spacer()
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 18, tint: CineTheme.gold, tintOpacity: 0.10)
    }

    // MARK: - Search Controls

    private var searchControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("搜索类型", selection: $searchScope) {
                ForEach(TMDBMatchScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: searchScope) { _, _ in
                if isTMDBConfigured && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Task { await performSearch() }
                }
            }

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(CineTheme.textSecondary)
                    TextField("输入中英文片名搜索 TMDB", text: $query)
                        .foregroundStyle(.white)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await performSearch() }
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                )

                TextField("年份(可选)", text: $yearText)
                    .frame(width: 92)
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                    )
                    .onSubmit {
                        Task { await performSearch() }
                    }

                Button {
                    Task { await performSearch() }
                } label: {
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                            .frame(width: 64, height: 22)
                    } else {
                        Text("搜索")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 64, height: 22)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .foregroundStyle(.white)
                .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                .disabled(isSearching || !isTMDBConfigured || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 20)
    }

    // MARK: - Candidate Cards

    @ViewBuilder
    private var resultsListSection: some View {
        if isSearching && candidates.isEmpty {
            HStack {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(CineTheme.accentCyan)
                    Text("正在从 TMDB 检索候选条目...")
                        .font(.subheadline)
                        .foregroundStyle(CineTheme.textSecondary)
                }
                .padding(.vertical, 48)
                Spacer()
            }
        } else if candidates.isEmpty && hasSearched {
            ContentUnavailableView(
                "未找到匹配的 TMDB 候选条目",
                systemImage: "film.stack",
                description: Text("建议精简片名（去掉季数或副标题）、清空年份限制，或切换电影/剧集分类重试。")
            )
            .padding(.vertical, 28)
        } else {
            LazyVStack(spacing: 14) {
                ForEach(candidates) { candidate in
                    candidateCard(candidate)
                }
            }
        }
    }

    private func candidateCard(_ candidate: TMDBCandidate) -> some View {
        let isCurrentMatch = (targetItem.tmdbID == candidate.tmdbID && targetItem.type == candidate.mediaType)
        let isApplying = (applyingCandidateID == candidate.id)

        return HStack(alignment: .top, spacing: 16) {
            RemoteArtworkImage(
                urlString: candidate.posterURL ?? candidate.backdropURL,
                fallbackIcon: candidate.mediaType == .tvShow ? "tv" : "film",
                titleOverlay: candidate.title,
                maxPixelSize: 320
            )
            .frame(width: 84, height: 126)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(CineTheme.glassRimGradient, lineWidth: 0.9)
            )

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(candidate.mediaType.displayName)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (candidate.mediaType == .tvShow ? CineTheme.accentViolet : CineTheme.accent).opacity(0.32),
                            in: Capsule()
                        )
                        .foregroundStyle(.white)

                    Text(candidate.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer()

                    if isCurrentMatch {
                        Label("当前匹配", systemImage: "checkmark.seal.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    }
                }

                if let orig = candidate.originalTitle, !orig.isEmpty, orig != candidate.title {
                    Text(orig)
                        .font(.caption)
                        .foregroundStyle(CineTheme.textSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 12) {
                    if let year = candidate.year {
                        Text("\(year)")
                            .font(.caption.weight(.semibold))
                    }
                    if let rating = candidate.rating, rating > 0 {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CineTheme.gold)
                    }
                    Text("TMDB #\(candidate.tmdbID)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(CineTheme.accentCyan)
                }
                .foregroundStyle(.white.opacity(0.86))

                Text(candidate.overview.isEmpty ? "暂无剧情简介" : candidate.overview)
                    .font(.caption)
                    .foregroundStyle(CineTheme.textSecondary)
                    .lineLimit(3)

                HStack {
                    Spacer()
                    Button {
                        Task { await applyCandidate(candidate) }
                    } label: {
                        HStack(spacing: 6) {
                            if isApplying {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text(isApplying ? "正在应用..." : "应用此匹配")
                                .font(.caption.weight(.bold))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .liquidGlassPill(prominent: true, tint: CineTheme.accent, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(applyingCandidateID != nil)
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .liquidGlassCard(
            cornerRadius: 18,
            tint: isCurrentMatch ? .green : .white,
            tintOpacity: isCurrentMatch ? 0.10 : 0.05
        )
    }

    // MARK: - Actions

    private func performSearch() async {
        guard isTMDBConfigured else {
            errorMessage = "请先在「设置」中配置 TMDB API Key。"
            return
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        errorMessage = nil
        defer {
            isSearching = false
            hasSearched = true
        }

        candidates = await store.searchTMDBCandidates(
            query: trimmed,
            year: parsedYear,
            mediaType: searchScope.mediaTypeFilter
        )
    }

    private func applyCandidate(_ candidate: TMDBCandidate) async {
        applyingCandidateID = candidate.id
        errorMessage = nil
        defer { applyingCandidateID = nil }

        do {
            try await store.applyManualTMDBMatch(for: targetItem, candidate: candidate)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
