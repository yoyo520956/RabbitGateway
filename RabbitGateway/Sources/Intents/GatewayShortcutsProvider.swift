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

    static var appShortcuts: [AppShortcut] = [
        AppShortcut(
            intent: AskGatewayIntent(),
            shortTitle: "问兔子网关",
            subtitle: "用本地默认渠道模型提问",
            systemImageName: "bubble.left.and.bubble.right.fill"
        ),
        AppShortcut(
            intent: GatewayStatusIntent(),
            shortTitle: "网关状态",
            subtitle: "渠道、令牌、今日请求与运行时长",
            systemImageName: "heart.text.square"
        ),
        AppShortcut(
            intent: ToggleAllChannelsIntent(),
            shortTitle: "开关全部渠道",
            subtitle: "一键启用或停用全部渠道",
            systemImageName: "switch.2"
        ),
        AppShortcut(
            intent: TestAllChannelsIntent(),
            shortTitle: "测试全部渠道",
            subtitle: "并发 2 试调全部已启用渠道",
            systemImageName: "wind"
        ),
        AppShortcut(
            intent: CopyLastLogIntent(),
            shortTitle: "复制最近日志",
            subtitle: "最近一条请求日志摘要进剪贴板",
            systemImageName: "doc.on.doc"
        )
    ]
}