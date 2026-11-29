import Foundation
import Observation
import SwiftUI

// ============================================================================
// 本地化（中 / 英）——完全不依赖 .strings 资源与「系统语言跟随」，
// 词条写在本文件的两张表里，切换语言即时生效、可离线使用。
//
// 用法：
//   Text(L10n.t("nav.dashboard"))        // 直接取字符串
//   Text(L10n.t("stat.todayRequests", "128"))  // 带 %@ 插值
//   L10nText("act.save")                 // SwiftUI 视图，自动跟随语言切换
//   L10nButton("act.save") { save() }     // 按钮
//   L10nLabel("nav.channels", systemImage: "server.rack")
//
// 设计要点：
//   · 两张字典：zhHansTable / englishTable，key 用「组.名」点号风格；
//   · 键缺失时回落中文表，再缺失返回「缺失:key」（方便开发期肉眼发现漏译）；
//   · 语言记忆在 UserDefaults("app.language")，跟随系统时按首选语言首位判断。
// ============================================================================

/// 界面语言选项：跟随系统 / 简体中文 / English。
enum L10nLang: String, Codable, CaseIterable, Identifiable {
    case system
    case zhHans
    case english

    var id: String { rawValue }

    /// 列表里显示的名字（用母语写，符合苹果的语言命名习惯）
    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .zhHans: return "简体中文"
        case .english: return "English"
        }
    }
}

// MARK: - 词条表

enum L10n {

    /// 取词条；args 按顺序替换 %@。
    static func t(_ key: String, _ args: String...) -> String {
        t(key, args: args)
    }

    /// 取词条（参数以数组形式传入；Swift 不支持把数组展开给变参参数，所以单独提供这个重载）
    static func t(_ key: String, args: [String]) -> String {
        let table = table(for: LocalizationStore.shared.resolvedLang)
        let text = table[key] ?? zhHansTable[key]
        guard var resolved = text else { return "缺失:\(key)" }
        for arg in args {
            resolved = resolved.replacingOccurrences(of: "%@", with: arg, options: .literal, range: nil)
        }
        return resolved
    }

    /// 语言 → 词条表
    static func table(for lang: L10nLang) -> [String: String] {
        switch lang {
        case .english: return englishTable
        default: return zhHansTable
        }
    }

    /// 系统首选语言实际会用的语言（首选以 zh 开头 → 简体中文，否则英文）
    static func systemDefault() -> L10nLang {
        let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
        return preferred.hasPrefix("zh") ? .zhHans : .english
    }

    // MARK: 简体中文表

    static let zhHansTable: [String: String] = [
        // 导航标题
        "nav.dashboard": "仪表盘",
        "nav.channels": "渠道",
        "nav.tokens": "令牌",
        "nav.logs": "日志",
        "nav.quota": "额度",
        "nav.models": "模型广场",
        "nav.relay": "试式调试",
        "nav.settings": "设置",
        "nav.prompts": "提示词库",
        "nav.health": "健康巡检",
        "nav.about": "关于",
        "nav.help": "帮助",
        // 动作
        "act.save": "保存",
        "act.cancel": "取消",
        "act.delete": "删除",
        "act.edit": "编辑",
        "act.test": "测试",
        "act.import": "导入",
        "act.export": "导出",
        "act.confirm": "确认",
        "act.retry": "重试",
        "act.close": "关闭",
        "act.done": "完成",
        "act.refresh": "刷新",
        "act.copy": "复制",
        "act.share": "分享",
        "act.search": "搜索",
        "act.clear": "清空",
        "act.selectAll": "全选",
        "act.add": "新增",
        "act.apply": "应用",
        "act.reset": "重置",
        // 状态
        "st.online": "在线",
        "st.cooling": "冷却中",
        "st.disabled": "已禁用",
        "st.failed": "失败",
        "st.success": "成功",
        "st.running": "进行中",
        "st.paused": "已暂停",
        "st.unknown": "未知",
        "st.empty": "空",
        "st.loading": "加载中",
        "st.enabled": "已启用",
        "st.unset": "未设置",
        // 空态
        "empty.channels": "还没有渠道。点右上角新增，或用分享菜单批量导入。",
        "empty.tokens": "还没有令牌。令牌用于分账、限额与放行控制。",
        "empty.logs": "还没有日志。发送一次请求后这里会显示流水。",
        "empty.models": "暂无模型。刷新后仍为空时请检查渠道是否启用。",
        "empty.groups": "暂无分组。默认分组为 default。",
        "empty.redemption": "暂无兑换码。",
        "empty.prompts": "提示词库是空的。点右上角新建第一条。",
        // 错误
        "err.network": "网络连接失败，请稍后重试。",
        "err.auth": "鉴权失败：API Key 无效或已过期。",
        "err.badURL": "渠道地址无效，请检查 http(s):// 开头与端口。",
        "err.noChannel": "没有支持该模型的可用渠道。",
        "err.sensitive": "内容命中本地敏感词，已按设置拦截。",
        "err.rateLimit": "触发速率限制：RPM / TPM 已达上限。",
        "err.cancelled": "已取消。",
        "err.timeout": "上游响应超时。",
        "err.streamBroken": "流式连接中断，已保留已收到的内容。",
        // 统计
        "stat.todayRequests": "今日请求",
        "stat.todayFailures": "今日失败",
        "stat.failRate": "失败率",
        "stat.avgLatency": "平均延迟",
        "stat.contextUsed": "上下文占用",
        "stat.tokenRemain": "令牌余量",
        "stat.uptime": "运行时长",
        "stat.successRate": "成功率",
        "stat.todayTokens": "今日 Token",
        // 计费
        "bill.byRatio": "倍率模式",
        "bill.byExpression": "表达式模式",
        "bill.cacheDiscount": "缓存折扣",
        "bill.completionRatio": "补全倍率",
        "bill.initialQuota": "初始额度",
        "bill.usedQuota": "已用额度",
        // 稳定性
        "stab.rotateKey": "失败换密钥",
        "stab.cooldown": "渠道冷却",
        "stab.streamFailover": "流式故障转移",
        "stab.autoDegrade": "成功率自动降权",
        "stab.affinity": "渠道亲和",
        "stab.backoff": "重试间隔",
        "stab.maxRetries": "总尝试上限",
        "stab.retryNote": "免费渠道高峰期极易断流与 429，默认无限重试直到成功；只有你手动停止才会停下。",
        // 备份
        "bak.autoBackup": "每日自动备份",
        "bak.backupNow": "立即备份",
        "bak.lastBackup": "上次备份",
        "bak.restore": "从备份恢复",
        "bak.keepCount": "保留份数",
        "bak.warn": "备份含 API 密钥，请放在自己的私有目录。",
        // 反馈
        "fb.sound": "音效",
        "fb.haptic": "触觉",
        "fb.strength": "强度",
        "fb.audition": "试听",
        // 灵动岛与小组件
        "live.running": "运行中",
        "live.streaming": "输出中",
        "live.contextTokens": "上下文占用",
        "live.retries": "重试次数",
        "live.failures": "失败次数",
        "live.channel": "渠道",
        "live.widgetState": "网关状态",
        // Siri 与快捷指令
        "siri.ask": "问兔子网关",
        "siri.status": "网关状态",
        "siri.enableAll": "开启全部渠道",
        "siri.disableAll": "关闭全部渠道",
        "siri.testAll": "测试全部渠道",
        "siri.copyLog": "复制最近日志",
        // 提示词库
        "pl.new": "新建提示词",
        "pl.edit": "编辑",
        "pl.insert": "插入",
        "pl.pin": "置顶",
        "pl.tag": "标签",
        "pl.emptyGuide": "点右上角新建你的第一条提示词。",
        // 健康巡检
        "hc.healthCheck": "一键巡检",
        "hc.report": "体检报告",
        "hc.oneTapFix": "一键修复建议",
        "hc.netDiag": "网络诊断",
    ]

    // MARK: English 表

    static let englishTable: [String: String] = [
        // Navigation titles
        "nav.dashboard": "Dashboard",
        "nav.channels": "Channels",
        "nav.tokens": "Tokens",
        "nav.logs": "Logs",
        "nav.quota": "Quota",
        "nav.models": "Models",
        "nav.relay": "Relay Test",
        "nav.settings": "Settings",
        "nav.prompts": "Prompts",
        "nav.health": "Health Check",
        "nav.about": "About",
        "nav.help": "Help",
        // Actions
        "act.save": "Save",
        "act.cancel": "Cancel",
        "act.delete": "Delete",
        "act.edit": "Edit",
        "act.test": "Test",
        "act.import": "Import",
        "act.export": "Export",
        "act.confirm": "Confirm",
        "act.retry": "Retry",
        "act.close": "Close",
        "act.done": "Done",
        "act.refresh": "Refresh",
        "act.copy": "Copy",
        "act.share": "Share",
        "act.search": "Search",
        "act.clear": "Clear",
        "act.selectAll": "Select All",
        "act.add": "Add",
        "act.apply": "Apply",
        "act.reset": "Reset",
        // States
        "st.online": "Online",
        "st.cooling": "Cooling",
        "st.disabled": "Disabled",
        "st.failed": "Failed",
        "st.success": "Succeeded",
        "st.running": "Running",
        "st.paused": "Paused",
        "st.unknown": "Unknown",
        "st.empty": "Empty",
        "st.loading": "Loading",
        "st.enabled": "Enabled",
        "st.unset": "Not set",
        // Empty states
        "empty.channels": "No channels yet. Tap Add in the top right, or import in bulk from the share menu.",
        "empty.tokens": "No tokens yet. Tokens drive quotas, rate limits and access control.",
        "empty.logs": "No logs yet. Send a request and the history shows up here.",
        "empty.models": "No models yet. If the list stays empty after a refresh, check whether channels are enabled.",
        "empty.groups": "No groups yet. The default group is \"default\".",
        "empty.redemption": "No redemption codes yet.",
        "empty.prompts": "Your prompt library is empty. Tap Add in the top right to create the first one.",
        // Errors
        "err.network": "Network request failed. Please try again later.",
        "err.auth": "Authentication failed: the API key is invalid or expired.",
        "err.badURL": "Invalid channel address. Check that it starts with http(s):// and has a valid port.",
        "err.noChannel": "No available channel supports this model.",
        "err.sensitive": "Blocked by the local sensitive-word filter.",
        "err.rateLimit": "Rate limit reached: RPM / TPM ceiling hit.",
        "err.cancelled": "Cancelled.",
        "err.timeout": "The upstream provider did not respond in time.",
        "err.streamBroken": "The stream dropped. Text received so far has been kept.",
        // Statistics
        "stat.todayRequests": "Requests today",
        "stat.todayFailures": "Failures today",
        "stat.failRate": "Failure rate",
        "stat.avgLatency": "Avg. latency",
        "stat.contextUsed": "Context used",
        "stat.tokenRemain": "Token balance",
        "stat.uptime": "Uptime",
        "stat.successRate": "Success rate",
        "stat.todayTokens": "Tokens today",
        // Billing
        "bill.byRatio": "Ratio mode",
        "bill.byExpression": "Expression mode",
        "bill.cacheDiscount": "Cache discount",
        "bill.completionRatio": "Completion ratio",
        "bill.initialQuota": "Initial quota",
        "bill.usedQuota": "Quota used",
        // Stability
        "stab.rotateKey": "Rotate key on failure",
        "stab.cooldown": "Channel cooldown",
        "stab.streamFailover": "Stream failover",
        "stab.autoDegrade": "Auto-degrade on success rate",
        "stab.affinity": "Channel affinity",
        "stab.backoff": "Retry interval",
        "stab.maxRetries": "Attempt cap",
        "stab.retryNote": "Free tiers drop streams and return 429 constantly at peak hours, so retries continue until you stop them manually.",
        // Backup
        "bak.autoBackup": "Daily auto backup",
        "bak.backupNow": "Back up now",
        "bak.lastBackup": "Last backup",
        "bak.restore": "Restore from backup",
        "bak.keepCount": "Keep backups",
        "bak.warn": "Backups contain API keys. Keep them in a private folder.",
        // Feedback
        "fb.sound": "Sound",
        "fb.haptic": "Haptics",
        "fb.strength": "Strength",
        "fb.audition": "Audition",
        // Live Activity & widget
        "live.running": "Running",
        "live.streaming": "Streaming",
        "live.contextTokens": "Context used",
        "live.retries": "Retries",
        "live.failures": "Failures",
        "live.channel": "Channel",
        "live.widgetState": "Gateway status",
        // Siri & Shortcuts
        "siri.ask": "Ask Rabbit Gateway",
        "siri.status": "Gateway status",
        "siri.enableAll": "Enable all channels",
        "siri.disableAll": "Disable all channels",
        "siri.testAll": "Test all channels",
        "siri.copyLog": "Copy latest log",
        // Prompt library
        "pl.new": "New prompt",
        "pl.edit": "Edit",
        "pl.insert": "Insert",
        "pl.pin": "Pin",
        "pl.tag": "Tag",
        "pl.emptyGuide": "Tap Add in the top right to create your first prompt.",
        // Health check
        "hc.healthCheck": "Run check",
        "hc.report": "Report",
        "hc.oneTapFix": "Suggested fixes",
        "hc.netDiag": "Network diagnostics",
    ]
}

// MARK: - 语言状态

/// 当前语言状态：.system 时按系统首选语言解析。
@Observable
final class LocalizationStore {

    static let shared = LocalizationStore()

    nonisolated static let langKey = "app.language"

    var current: L10nLang {
        didSet {
            UserDefaults.standard.set(current.rawValue, forKey: Self.langKey)
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.langKey),
           let stored = L10nLang(rawValue: raw) {
            current = stored
        } else {
            current = .system
        }
    }

    /// 实际生效的语言（.system → 按首选语言判断）
    var resolvedLang: L10nLang {
        current == .system ? L10n.systemDefault() : current
    }

    /// 切换语言（即时生效，无需重启）
    func set(_ lang: L10nLang) {
        current = lang
    }

    /// 取词条
    func t(_ key: String, _ args: String...) -> String {
        L10n.t(key, args: args)
    }
}

// MARK: - SwiftUI 便捷视图

/// 会跟随语言切换的文本。
struct L10nText: View {
    let key: String
    let args: [String]

    init(_ key: String, _ args: String...) {
        self.key = key
        self.args = args
    }

    var body: some View {
        Text(L10n.t(key, args: args))
    }
}

/// 会跟随语言切换的按钮（标题来自词条）。
struct L10nButton: View {
    let key: String
    let role: ButtonRole?
    let action: () -> Void

    init(_ key: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.key = key
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            L10nText(key)
        }
    }
}

/// 图标 + 文案（跟随语言切换）。
struct L10nLabel: View {
    let key: String
    let systemImage: String

    init(_ key: String, systemImage: String) {
        self.key = key
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            L10nText(key)
        } icon: {
            Image(systemName: systemImage)
        }
    }
}

/// View 扩展：直接 `L10nText("nav.dashboard")` 也能写（函数式注入默认参数版本）。
extension View {
    /// navigationTitle 只接受 Text / String，不能直接塞自定义 View，
    /// 所以这里用 Text(L10n.t(...))；因为 t() 读了 LocalizationStore，语言切换时会自动刷新。
    func l10nTitle(_ key: String) -> some View {
        self.navigationTitle(Text(L10n.t(key)))
    }
}