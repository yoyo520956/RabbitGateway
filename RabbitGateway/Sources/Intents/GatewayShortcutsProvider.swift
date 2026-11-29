import AppIntents

// ============================================================================
// Siri / 快捷指令入口（iOS 17+）
//
// AppShortcutsProvider 由系统在 App 启动时自动发现并注册，不需要也不支持
// 「显式注册」：不用写 Info.plist、不用在 RabbitGatewayApp 里调用任何注册 API。
// Siri 短语也由系统按 shortTitle 自动派生（例如「嘿 Siri，问兔子网关」）。
// ============================================================================

@available(iOS 17.0, *)
struct GatewayShortcutsProvider: AppShortcutsProvider {
    /// 快捷指令磁贴颜色：取兔子的橙色。
    static var shortcutTileColor: ShortcutTileColor = .orange

    // iOS 17+ 的 AppShortcut 初始化器签名：
    // init(intent:phrases:shortTitle:systemImageName:)
    // 没有 subtitle 参数，phrases 必填且短语里要带上应用名（\.applicationName）。
    static var appShortcuts: [AppShortcut] = [
        // 用本地默认渠道模型提问
        AppShortcut(
            intent: AskGatewayIntent(),
            phrases: [AppShortcutPhrase("用\(.applicationName)问兔子网关")],
            shortTitle: "问兔子网关",
            systemImageName: "bubble.left.and.bubble.right.fill"
        ),
        // 渠道、令牌、今日请求与运行时长
        AppShortcut(
            intent: GatewayStatusIntent(),
            phrases: [AppShortcutPhrase("查看\(.applicationName)状态")],
            shortTitle: "网关状态",
            systemImageName: "heart.text.square"
        ),
        // 一键启用或停用全部渠道
        AppShortcut(
            intent: ToggleAllChannelsIntent(),
            phrases: [AppShortcutPhrase("开关\(.applicationName)的全部渠道")],
            shortTitle: "开关全部渠道",
            systemImageName: "switch.2"
        ),
        // 并发 2 试调全部已启用渠道
        AppShortcut(
            intent: TestAllChannelsIntent(),
            phrases: [AppShortcutPhrase("测试\(.applicationName)的全部渠道")],
            shortTitle: "测试全部渠道",
            systemImageName: "wind"
        ),
        // 最近一条请求日志摘要进剪贴板
        AppShortcut(
            intent: CopyLastLogIntent(),
            phrases: [AppShortcutPhrase("复制\(.applicationName)的最近日志")],
            shortTitle: "复制最近日志",
            systemImageName: "doc.on.doc"
        )
    ]
}