import Foundation

// ============================================================================
// App 深链（供 onOpenURL / 分享 / 快捷指令复用）
//
// 形如：rabbitgateway://channels、rabbitgateway://ask?prompt=%E4%BD%A0%E5%A5%BD
//
// 设计说明：本可以写成「enum AppDeepLink: String { case ask(prompt: String) }」，
// 但带原始值（String）的 enum 不能给单独 case 挂关联值，且带关联值的 enum
// 也无法自动合成 CaseIterable。因此拆成两层，对外 API 保持不变：
//   · DeepLinkRoute：路由名（与 URL host 一一对应，携带 String 原始值）
//   · AppDeepLink ：路由 + 可选附带文字（仅 ask 使用），Identifiable/Hashable
// ============================================================================

/// 路由名：与深链 URL 的 host 一一对应，rawValue 即路径名。
enum DeepLinkRoute: String, CaseIterable, Hashable, Identifiable {
    case dashboard, channels, tokens, logs, quota, models, relay, settings, prompts, health, ask

    var id: String { rawValue }

    /// 页面中文名（供导航标题 / 分享文案使用）。
    var title: String {
        switch self {
        case .dashboard: return "仪表盘"
        case .channels: return "渠道"
        case .tokens: return "令牌"
        case .logs: return "日志"
        case .quota: return "额度"
        case .models: return "模型广场"
        case .relay: return "调试"
        case .settings: return "设置"
        case .prompts: return "提示词库"
        case .health: return "健康状态"
        case .ask: return "提问"
        }
    }

    /// 对应 SF Symbol（供快捷指令 / 预览卡片复用）。
    var systemImageName: String {
        switch self {
        case .dashboard: return "speedometer"
        case .channels: return "square.stack.3d.up"
        case .tokens: return "key.fill"
        case .logs: return "list.bullet.rectangle"
        case .quota: return "banknote"
        case .models: return "cube.transparent"
        case .relay: return "arrow.triangle.branch"
        case .settings: return "gearshape"
        case .prompts: return "text.bubble"
        case .health: return "heart.text.square"
        case .ask: return "bubble.left.and.bubble.right.fill"
        }
    }
}

/// 深链目标：路由 + 附带文字（仅 .ask 使用 prompt）。
struct AppDeepLink: Hashable, Identifiable, CaseIterable {
    /// scheme 常量，供分享文案 / 快捷指令引用。
    static let scheme = "rabbitgateway"

    var route: DeepLinkRoute
    /// 附带要说的话（仅 ask 场景非空；内容完全来自 URL，不预置任何提示词）。
    var prompt: String = ""

    /// 稳定标识：ask 含附带文字，避免同一问题在导航 / 去重时被当成不同页。
    var id: String {
        route == .ask && !prompt.isEmpty ? "ask:\(prompt)" : route.rawValue
    }

    var title: String { route.title }

    // CaseIterable 无法自动合成（含 prompt 字段），手动列出全部路由。
    static var allCases: [AppDeepLink] {
        DeepLinkRoute.allCases.map { AppDeepLink(route: $0) }
    }

    /// 解析深链：scheme 必须为 rabbitgateway，host 匹配页面名；
    /// ask 场景的附带文字优先取 query 的 prompt，其次取 path 剩余段。
    static func parse(_ url: URL) -> AppDeepLink? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let host = (url.host() ?? url.pathComponents.dropFirst().first)?
            .lowercased() ?? ""
        guard !host.isEmpty, let route = DeepLinkRoute(rawValue: host) else { return nil }
        if route == .ask {
            return AppDeepLink(route: .ask, prompt: promptText(from: url))
        }
        return AppDeepLink(route: route)
    }

    /// 反向构造深链（供分享 / 快捷指令生成链接）。
    static func makeURL(_ link: AppDeepLink) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = link.route.rawValue
        if link.route == .ask,
           !link.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            components.queryItems = [URLQueryItem(name: "prompt", value: link.prompt)]
        }
        // 该 scheme/host 组合必定可构造；兜底永不触发。
        return components.url ?? URL(string: "\(scheme)://dashboard")!
    }

    /// 取出附带文字：优先 ?prompt=…（queryItems 已做百分号解码），
    /// 其次用 path 剩余段（手动解码）。
    private static func promptText(from url: URL) -> String {
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let prompt = items.first(where: { $0.name == "prompt" })?.value,
           !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return prompt
        }
        let path = url.pathComponents.dropFirst().joined(separator: "/")
        return path.removingPercentEncoding ?? path
    }
}