import Foundation
import WidgetKit

// ============================================================================
// 兔子网关 · 桌面 / 锁屏小组件快照（WidgetKit 共享数据层）
//
// 约束（免费个人开发者证书也能用）：
//   - 不用 App Groups、不用单独 Widget Extension、不用后台模式。
//   - 主 App 把快照写进 UserDefaults.standard；小组件（与主 App 同一 target /
//     同一进程命名空间）直接读同一个 key，零权限、零 target、零 entitlement。
//
// 数据流（双向）：
//   DataStore + LogStore + UptimeClock
//        │  GatewayWidgetSnapshot.makeSnapshot(from:)
//        ▼
//   GatewayWidgetSnapshot（Codable 值类型）
//        │  snapshot.apply(to: store)  →  UserDefaults.standard
//        ▼
//   UserDefaults.standard[gatewaywidget.snapshot.v1]
//        │  GatewayWidgetSnapshot.load()
//        ▼
//   WidgetKit TimelineProvider（读不到给空态，绝不让小组件崩）
// ============================================================================

// MARK: - 单条日志摘要（小尺寸里放不下，给中 / 大尺寸用）

/// 最近一次调用的精简摘要：只保留小组件要展示的五个字段
struct GatewayWidgetLogSummary: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var model: String = ""
    var channelName: String = ""
    var latencyMs: Int = 0
    var status: Int = 200
    var stream: Bool = false
    var date: Date = Date()

    /// 是否失败（与网关一致：HTTP >= 400 记为失败）
    var isFailure: Bool { status >= 400 }

    /// 「1.2 秒 / 340 毫秒」
    var latencyText: String {
        if latencyMs >= 1000 {
            let seconds = Double(latencyMs) / 1000
            return seconds == seconds.rounded() ? String(format: "%.0f 秒", seconds) : String(format: "%.1f 秒", seconds)
        }
        return "\(latencyMs) 毫秒"
    }

    /// 状态文案：成功 / 失败（含状态码）
    var statusText: String { isFailure ? "失败 \(status)" : "成功" }
}

// MARK: - 小组件快照

/// 小组件 / 灵动岛共用的完整快照。全部字段都有默认值，
/// 因此旧版本写进 UserDefaults 的数据缺字段时也能解出来（不会崩）。
struct GatewayWidgetSnapshot: Codable, Equatable {

    // MARK: 版本与时间

    /// 快照结构版本（升级字段后递增，便于将来迁移）
    var schemaVersion: Int = GatewayWidgetSnapshot.currentSchema
    /// 快照生成时间
    var generatedAt: Date = Date()

    // MARK: 渠道

    /// 启用渠道数
    var channelsEnabled: Int = 0
    /// 全部渠道数
    var channelsTotal: Int = 0
    /// 正在冷却中的渠道数（容量 / 网络失败后暂时跳过）
    var channelsCooling: Int = 0

    // MARK: 令牌额度

    /// Token 总余量（无限额度令牌不计入，另计个数）
    var tokenRemainTotal: Double = 0
    /// 无限额度令牌个数
    var tokensUnlimited: Int = 0

    // MARK: 今日调用

    /// 今日请求数
    var todayRequests: Int = 0
    /// 今日失败数
    var todayFailures: Int = 0
    /// 今日 prompt token
    var todayPromptTokens: Int = 0
    /// 今日 completion token
    var todayCompletionTokens: Int = 0
    /// 今日平均延迟（毫秒，无数据为 0）
    var avgLatencyMs: Int = 0

    // MARK: 运行时长

    /// 本次 App 启动以来的运行时长（秒）
    var uptimeSeconds: Int = 0

    // MARK: 最近日志

    /// 最近若干条日志摘要（新的在前，最多 5 条）
    var recentLogs: [GatewayWidgetLogSummary] = []

    // MARK: 派生文案（小组件 / 预览共用，避免在两个文件里各写一遍）

    /// 网关运行状态文案
    var runningText: String { isRunning ? "运行中" : "待配置" }

    /// 是否处于可运行状态（有启用的渠道）
    var isRunning: Bool { channelsEnabled > 0 }

    /// 「3 / 12」
    var channelText: String { "\(channelsEnabled) / \(channelsTotal)" }

    /// 相对生成时间的时间线描述（WidgetKit 刷新节奏为 15 分钟 / 状态变化）
    var freshnessText: String {
        let seconds = max(0, -Date().timeIntervalSince(generatedAt))
        if seconds < 90 { return "刚刚更新" }
        return GatewayWidgetSnapshot.durationText(Int(seconds.rounded())) + "前更新"
    }
}

// MARK: - 快照 key 与版本

extension GatewayWidgetSnapshot {

    /// UserDefaults.standard 里的读写 key（主 App 写、小组件读）
    static let snapshotKey = "gatewaywidget.snapshot.v1"

    /// 当前结构版本
    static let currentSchema = 1

    /// 快照里最多带几条日志（中 / 大尺寸展示）
    static let recentLogLimit = 5

    // MARK: 双向 ①：DataStore + LogStore → 快照

    /// 从主仓库派生一份小组件快照。
    /// - Parameters:
    ///   - store: 主数据仓库（渠道 / 令牌 / 设置）
    ///   - uptimeSeconds: 本次运行时长（秒）；nil 时取 UptimeClock.shared.elapsed
    ///   - now: 「今天」的基准时间，测试时可注入
    static func makeSnapshot(
        from store: DataStore,
        uptimeSeconds: Int? = nil,
        now: Date = Date()
    ) -> GatewayWidgetSnapshot {
        let channels = store.data.channels
        let tokens = store.data.tokens
        let entries = store.logStore.entries

        var snapshot = GatewayWidgetSnapshot()
        snapshot.schemaVersion = GatewayWidgetSnapshot.currentSchema
        snapshot.generatedAt = Date()
        snapshot.channelsTotal = channels.count
        snapshot.channelsEnabled = channels.filter(\.enabled).count
        // 冷却中：cooldownUntil 晚于当前时间（引擎在这段时间内不再选中该渠道）
        let nowStamp = Date()
        snapshot.channelsCooling = channels.filter { channel in
            guard let until = channel.cooldownUntil else { return false }
            return until > nowStamp
        }.count

        // 令牌余量：无限额度单独计数，其余累计余量
        var remain: Double = 0
        var unlimited = 0
        for token in tokens {
            if token.unlimitedQuota { unlimited += 1; continue }
            remain += max(0, token.remainQuota)
        }
        snapshot.tokenRemainTotal = remain
        snapshot.tokensUnlimited = unlimited

        // 今日统计（与 DataStore.stats() 同口径：按自然日）
        let calendar = Calendar.current
        let todayEntries = entries.filter { calendar.isDate($0.date, inSameDayAs: now) }
        snapshot.todayRequests = todayEntries.count
        snapshot.todayFailures = todayEntries.filter { $0.status >= 400 }.count
        snapshot.todayPromptTokens = todayEntries.reduce(0) { $0 + $1.promptTokens }
        snapshot.todayCompletionTokens = todayEntries.reduce(0) { $0 + $1.completionTokens }
        let latencies = todayEntries.map(\.latencyMs).filter { $0 > 0 }
        snapshot.avgLatencyMs = latencies.isEmpty ? 0 : latencies.reduce(0, +) / latencies.count

        snapshot.uptimeSeconds = uptimeSeconds ?? max(0, Int(UptimeClock.shared.elapsed.rounded(.down)))

        snapshot.recentLogs = entries
            .prefix(GatewayWidgetSnapshot.recentLogLimit)
            .map { entry in
                GatewayWidgetLogSummary(
                    id: entry.id,
                    model: entry.model,
                    channelName: entry.channelName,
                    latencyMs: entry.latencyMs,
                    status: entry.status,
                    stream: entry.stream,
                    date: entry.date
                )
            }
        return snapshot
    }

    // MARK: 双向 ②：快照 → UserDefaults（主 App 唯一写入点）

    /// 把快照写进共享持久层（UserDefaults.standard），并通知 WidgetKit 重新排时间线。
    /// - Parameter store: 快照的数据来源仓库；调用点应持有主 App 的仓库，
    ///   保证不会把别的实例 / 过期数据写进共享库。
    /// - Returns: 是否写入成功
    @discardableResult
    func apply(to store: DataStore) -> Bool {
        _ = store          // 语义占位：写入目标固定为 UserDefaults.standard
        return write()
    }

    /// 显式指定 UserDefaults 的变体（预览 / 测试用）
    @discardableResult
    func apply(to defaults: UserDefaults) -> Bool {
        write(to: defaults)
    }

    /// 写入 UserDefaults.standard 并触发小组件刷新
    @discardableResult
    func write(to defaults: UserDefaults = .standard) -> Bool {
        guard let data = Self.encode(self) else { return false }
        defaults.set(data, forKey: Self.snapshotKey)
        // 状态变化时立刻刷新时间线（WidgetKit 会按 15 分钟自动兜底刷新）
        Self.reloadWidgets()
        return true
    }

    /// 从 UserDefaults.standard 读出快照；读不到 / 解不出来给 nil（小组件显示空态）
    static func load(from defaults: UserDefaults = .standard) -> GatewayWidgetSnapshot? {
        guard let data = defaults.data(forKey: Self.snapshotKey) else { return nil }
        return decode(data)
    }

    /// 清空快照（重置数据时可调用）
    static func clear(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: Self.snapshotKey)
        Self.reloadWidgets()
    }

    // MARK: - 编解码（策略固定，读写一致才不会出现「写进去读不出来」）

    private static func encode(_ snapshot: GatewayWidgetSnapshot) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(snapshot)
    }

    private static func decode(_ data: Data) -> GatewayWidgetSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GatewayWidgetSnapshot.self, from: data)
    }

    // MARK: - 小组件刷新

    /// 通知 WidgetKit 重新加载本 App 名下的全部小组件时间线。
    /// 在 App 主 target 内调用即可，不需要 Widget Extension。
    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: GatewayWidgetIdentity.widgetKind)
        #endif
    }
}

// MARK: - 占位快照（小组件图库 / 预览用）

extension GatewayWidgetSnapshot {
    /// 一份可读的演示数据：WidgetKit 占位与 App 内预览都用它，
    /// 保证 Gallery 里看到的是真实字段而不是一堆 0。
    static let placeholder = GatewayWidgetSnapshot(
        schemaVersion: GatewayWidgetSnapshot.currentSchema,
        generatedAt: Date(),
        channelsEnabled: 3,
        channelsTotal: 12,
        channelsCooling: 1,
        tokenRemainTotal: 1_250_000,
        tokensUnlimited: 1,
        todayRequests: 128,
        todayFailures: 4,
        todayPromptTokens: 96_400,
        todayCompletionTokens: 21_800,
        avgLatencyMs: 860,
        uptimeSeconds: 5_432,
        recentLogs: [
            GatewayWidgetLogSummary(id: "demo-1", model: "deepseek-chat", channelName: "DeepSeek", latencyMs: 860, status: 200, stream: true),
            GatewayWidgetLogSummary(id: "demo-2", model: "gpt-4o-mini", channelName: "OpenAI", latencyMs: 1_240, status: 200, stream: false),
            GatewayWidgetLogSummary(id: "demo-3", model: "glm-4-flash", channelName: "智谱", latencyMs: 640, status: 429, stream: true),
            GatewayWidgetLogSummary(id: "demo-4", model: "qwen-plus", channelName: "通义千问", latencyMs: 1_980, status: 200, stream: false),
            GatewayWidgetLogSummary(id: "demo-5", model: "grok-2-mini", channelName: "xAI", latencyMs: 720, status: 200, stream: true)
        ]
    )
}

// MARK: - 共用格式化（小组件与 App 内预览都用同一套口径）

extension GatewayWidgetSnapshot {

    /// token 紧凑格式：999 → "999"；1500 → "1.5k"；100000 → "100k"
    static func tokenText(_ count: Int) -> String {
        if count < 1000 { return "\(count)" }
        if count < 1_000_000 {
            let k = Double(count) / 1000
            return k == k.rounded() ? String(format: "%.0fk", k) : String(format: "%.1fk", k)
        }
        let m = Double(count) / 1_000_000
        return m == m.rounded() ? String(format: "%.0fM", m) : String(format: "%.1fM", m)
    }

    /// 额度 → 美元文本（1 美元 = 500,000 额度，与 App 内 Theme 一致）
    static func quotaText(_ quota: Double) -> String {
        let usd = quota / 500_000
        if usd >= 1000 { return String(format: "$%.1fK", usd / 1000) }
        if usd >= 1 { return String(format: "$%.2f", usd) }
        if usd > 0 { return String(format: "$%.4f", usd) }
        return "$0.00"
    }

    /// 时长文案：X 小时 Y 分钟 / X 分钟 Y 秒 / Y 秒
    static func durationText(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d 小时 %d 分钟", hours, minutes) }
        if minutes > 0 { return String(format: "%d 分钟 %d 秒", minutes, secs) }
        return "\(secs) 秒"
    }

    /// 倒计时风格（灵动岛紧凑尾串用）：1:02:03 / 02:03 / 12 秒
    static func clockText(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        if minutes > 0 { return String(format: "%02d:%02d", minutes, secs) }
        return String(format: "%d 秒", secs)
    }

    /// 成功率文本（今日）
    func successRateText() -> String {
        guard todayRequests > 0 else { return "—" }
        let rate = Double(todayRequests - todayFailures) / Double(todayRequests) * 100
        return String(format: "%.0f%%", rate)
    }
}