import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case home = "首页"
    case movies = "电影"
    case tvShows = "剧集"
    case favorites = "我的收藏"
    case history = "观看记录"
    case sources = "文件源"
    case settings = "设置"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .home: return "sparkles.tv.fill"
        case .movies: return "film.fill"
        case .tvShows: return "tv.fill"
        case .favorites: return "heart.fill"
        case .history: return "clock.arrow.circlepath"
        case .sources: return "externaldrive.connected.to.line.below.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootNavigationView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selectedTab: SidebarTab? = .home
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedTab) {
                Section("媒体库") {
                    sidebarRow(.home)
                    sidebarRow(.movies, badge: store.movies.count)
                    sidebarRow(.tvShows, badge: store.tvShows.count)
                    sidebarRow(.favorites, badge: store.favorites.count)
                    sidebarRow(.history)
                }

                Section("片源与配置") {
                    sidebarRow(.sources, badge: store.sources.filter { $0.type != .demo }.count)
                    sidebarRow(.settings)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("CineHub")
            .safeAreaInset(edge: .bottom) {
                if store.isScanning {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(CineTheme.accentCyan)
                        Text("正在刮削媒体库...")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassCard(cornerRadius: 16, tint: CineTheme.accent, tintOpacity: 0.12)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
            }
        } detail: {
            NavigationStack {
                detailContent
                    .background(CineLiquidBackground())
            }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(CineTheme.accent)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab ?? .home {
        case .home:
            HomeView(onOpenSources: { selectedTab = .sources })
        case .movies:
            MediaGridView(title: "电影", items: store.movies)
        case .tvShows:
            MediaGridView(title: "剧集", items: store.tvShows)
        case .favorites:
            MediaGridView(title: "我的收藏", items: store.favorites)
        case .history:
            HistoryView()
        case .sources:
            SourcesView()
        case .settings:
            SettingsView()
        }
    }

    private func sidebarRow(_ tab: SidebarTab, badge: Int = 0) -> some View {
        NavigationLink(value: tab) {
            HStack {
                Label(tab.rawValue, systemImage: tab.systemImage)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                }
            }
        }
    }
}
