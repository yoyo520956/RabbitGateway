import SwiftUI

/// 根容器：深空背景 + 五个主标签（对应 one-api 后台的导航结构）。
/// 令牌 / 日志 / 设置等页在后续迭代中填充（占位页已说明功能映射）。
struct RootView: View {
    @State private var store = DataStore.shared
    @State private var tab: Tab = .dashboard
    /// 深链路由：Siri 快捷指令 / URL scheme（rabbitgateway://…）都走到这里
    @State private var route: AppDeepLink?

    /// 处理一条深链：能切标签就切标签，其余（额度 / 模型 / 调试 / 提示词库 / 健康巡检）
    /// 因为在仪表盘或设置页里，先跳到最近的宿主标签，再交给用户点进去。
    private func handle(_ link: AppDeepLink) {
        SoundCenter.shared.select()
        switch link.route {
        case .dashboard: tab = .dashboard
        case .channels: tab = .channels
        case .tokens: tab = .tokens
        case .logs: tab = .logs
        case .quota, .models, .relay: tab = .dashboard
        case .settings, .prompts, .health: tab = .settings
        case .ask: tab = .dashboard
        }
        route = nil
    }

    enum Tab: String, CaseIterable {
        case dashboard
        case channels
        case tokens
        case logs
        case settings

        /// 标签标题（跟随界面语言；rawValue 只做稳定 key）
        var title: String {
            switch self {
            case .dashboard: return L10n.t("nav.dashboard")
            case .channels: return L10n.t("nav.channels")
            case .tokens: return L10n.t("nav.tokens")
            case .logs: return L10n.t("nav.logs")
            case .settings: return L10n.t("nav.settings")
            }
        }

        var symbol: String {
            switch self {
            case .dashboard: return "chart.pie.fill"
            case .channels: return "server.rack"
            case .tokens: return "key.fill"
            case .logs: return "list.bullet.rectangle.portrait.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        ZStack {
            // 背景：默认极光 / 用户图片 / 用户视频（随设置切换）
            AppBackgroundView(
                kind: store.data.settings.backgroundKind,
                assetURL: store.backgroundAssetURL(),
                dim: store.data.settings.backgroundDim,
                blur: store.data.settings.backgroundBlur
            )
            TabView(selection: $tab) {
                NavigationStack { DashboardView() }
                    .tabItem { Label(Tab.dashboard.title, systemImage: Tab.dashboard.symbol) }
                    .tag(Tab.dashboard)
                NavigationStack { ChannelsView() }
                    .tabItem { Label(Tab.channels.title, systemImage: Tab.channels.symbol) }
                    .tag(Tab.channels)
                NavigationStack { TokensView() }
                    .tabItem { Label(Tab.tokens.title, systemImage: Tab.tokens.symbol) }
                    .tag(Tab.tokens)
                NavigationStack { LogsView() }
                    .tabItem { Label(Tab.logs.title, systemImage: Tab.logs.symbol) }
                    .tag(Tab.logs)
                NavigationStack { SettingsView() }
                    .tabItem { Label(Tab.settings.title, systemImage: Tab.settings.symbol) }
                    .tag(Tab.settings)
            }
            // 悬浮球：可拖动小窗，实时显示请求 / 失败次数 / 冷却中 / 消耗
            FloatingOverlay()
        }
        .environment(store)
        // 心跳：灵动岛运行时长每秒刷新、桌面小组件每 30 秒刷新
        .task { GatewayHeartbeat.shared.start(store: store) }
        .tint(store.data.settings.accent.color)
        .preferredColorScheme(store.data.settings.theme.colorScheme)
        // 深链：Siri / 快捷指令 / URL scheme → 跳到对应标签或页面
        .onOpenURL { url in
            guard let link = AppDeepLink.parse(url) else { return }
            route = link
        }
        .onChange(of: route) { _, link in
            guard let link else { return }
            handle(link)
        }
        .onAppear {
            FailureNotifier.requestAuthorizationIfNeeded()
            // 启动维护：每月额度重置 + 日志按保留天数清理
            let reset = store.applyMonthlyResetIfNeeded()
            let pruned = store.pruneLogsIfNeeded()
            if reset > 0 || pruned > 0 {
                print("启动维护：重置令牌 \(reset) 个，清理日志 \(pruned) 条")
            }
            // 启动维护：WebDAV 每日自动备份（一天一次，失败静默）
            Task { await AutoBackupService.shared.maybeBackupOnLaunch() }
            // 启动维护：刷新桌面小组件快照（写入 + 通知 WidgetKit 重载）
            GatewayWidgetSnapshot.makeSnapshot(from: store).apply(to: .standard)
            GatewayWidgetSnapshot.reloadWidgets()
        }
    }
}

/// 尚未填充页的占位：说明对应的 one-api 功能（保证每轮交付都可运行）。
struct PlaceholderPage: View {
    var icon: String
    var title: String
    var oneAPIFeature: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                DashboardHeroHeader(title: title, subtitle: "one-api 功能 1:1 移植 · 本地版")
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(title: "功能映射", systemImage: "arrow.left.and.right.circle.fill", color: Theme.brandCyan)
                        Text(oneAPIFeature)
                            .font(Theme.display(.subheadline))
                            .foregroundStyle(.secondary)
                        Text("此页面将在后续版本提供。")
                            .font(Theme.display(.caption))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .navigationTitle(title)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

#Preview {
    RootView()
}