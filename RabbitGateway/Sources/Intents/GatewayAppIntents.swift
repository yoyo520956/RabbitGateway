import AppIntents
import Foundation
import UIKit

// ============================================================================
// Siri / 快捷指令集成（iOS 17+ / AppIntents / Swift 6）
//
// 规则（遵守任务约束）：
//   1. 只新增文件，不改动任何已有文件、不引入新 entitlement。
//   2. 用户输入一律来自 @Parameter，不预置任何系统提示词 / 私货；
//      AskGatewayIntent 的 default 只是「用户没说话时的占位问候」，不是内置提示词。
//   3. perform 里出错只写日志 + 返回中文错误文案，绝不再 throw（除非用户取消）。
// ============================================================================

/// 快捷指令共用的仓库读盘入口。
///
/// 说明：App 原生的 DataStore 没有 shared 单例（由 App 注入），而快捷指令
/// 运行时经常在独立进程里执行，这里自建一份进程内单例读持久化配置，
/// 与 App 界面看到的 gateway-config.json 保持一致。
/// nonisolated(unsafe)：DataStore / GatewayEngine 是非 Sendable 的类，
/// 但意图执行是「读盘 → 调用 → 返回文案」的单线程流程，无并发写。
enum GatewayIntentContext {
    // 与主界面共用唯一实例：快捷指令里改的设置 / 渠道，回到 App 立即可见
    nonisolated(unsafe) static let store = DataStore.shared
    nonisolated(unsafe) static let engine = GatewayEngine.shared
}

// MARK: - 问兔子网关

/// 用本机默认渠道模型提问；回答直接回给 Siri / 快捷指令。
struct AskGatewayIntent: AppIntent {
    static var title: LocalizedStringResource = "问兔子网关"
    static var description: IntentDescription = "用本机默认渠道模型向兔子网关提问，回答只保存在这台 iPhone。"

    /// 用户要说的话（Siri 语音输入或快捷指令参数）。
    @Parameter(title: "要说的话", default: "你好")
    var prompt: String

    func perform() async throws -> some IntentResult {
        let store = GatewayIntentContext.store
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return .result(value: "请提供要说的话。")
        }

        // 默认模型：Settings 里没有「默认模型」字段 →
        // 取第一个已启用渠道的第一个模型，分组取该渠道的分组。
        guard let channel = store.data.channels.first(where: { $0.enabled }),
              let model = channel.models.first(where: {
                  !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else {
            return .result(value: "没有已启用的渠道：请先在 App 的「渠道」页启用一个带模型的渠道。")
        }
        let group = channel.group.isEmpty ? "default" : channel.group

        do {
            let outcome = try await GatewayIntentContext.engine.chat(
                messages: [ChatMessage(role: "user", content: text)],
                model: model,
                group: group,
                store: store
            )
            // 流式中途中断时 partialError 有值：附在回答尾部说明，不当作完全失败。
            var answer = outcome.text
            if let partial = outcome.partialError, !answer.contains(partial) {
                answer += "\n\n（回答中途中断：\(partial)）"
            }
            return .result(value: answer)
        } catch is CancellationError {
            // 用户取消：原样抛给系统，不写错误日志、不吞掉。
            throw CancellationError()
        } catch {
            let reason = error.localizedDescription
            GatewayIntentLog.appendError(store: store, model: model, group: group, reason: reason)
            return .result(value: "出错了：\(reason)")
        }
    }
}

// MARK: - 网关状态

/// 一句话汇报本机网关状态：渠道启用数、令牌余量、今日请求数、本次运行时长。
struct GatewayStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "兔子网关状态"
    static var description: IntentDescription = "一句话汇报：渠道启用情况、令牌数量与总余量、今日请求数、本次运行时长。"

    func perform() async throws -> some IntentResult {
        let store = GatewayIntentContext.store
        let data = store.data

        let enabled = data.channels.filter(\.enabled).count
        let tokens = data.tokens
        // 不限量令牌单独计数，其余按「$1 = 500000」的 token 口径折算美元。
        let unlimited = tokens.filter(\.unlimitedQuota).count
        let remain = tokens.filter { !$0.unlimitedQuota }
            .reduce(0.0) { $0 + max(0, $1.remainQuota) }
        let quotaText = data.settings.quotaInUSD
            ? String(format: "$%.2f", remain / 500_000.0)
            : "\(Int(remain))"

        let today = Calendar.current.startOfDay(for: Date())
        let todayCalls = store.logStore.entries.filter { $0.date >= today }.count

        let seconds = Int(UptimeClock.shared.elapsed.rounded())
        let uptime = UptimeClock.formatted(TimeInterval(seconds))

        var lines: [String] = [
            "兔子网关状态：渠道已启用 \(enabled)/\(data.channels.count)。",
            "令牌共 \(tokens.count) 个，总余量 \(quotaText)" + (unlimited > 0 ? "，另有 \(unlimited) 个不限量。" : "。"),
            "今日请求 \(todayCalls) 次。",
            "本次运行 \(uptime)（\(seconds) 秒）。"
        ]
        return .result(value: lines.joined(separator: "\n"))
    }
}

// MARK: - 开关全部渠道

/// 一键启用或停用全部本地渠道，立即写盘保存。
struct ToggleAllChannelsIntent: AppIntent {
    static var title: LocalizedStringResource = "开关全部渠道"
    static var description: IntentDescription = "一键启用或停用本机全部渠道，改完立即保存。"

    /// true = 全部启用；false = 全部停用。
    @Parameter(title: "全部启用", default: true)
    var enable: Bool

    func perform() async throws -> some IntentResult {
        let store = GatewayIntentContext.store
        if store.data.channels.isEmpty {
            return .result(value: "还没有任何渠道。")
        }
        for index in store.data.channels.indices {
            store.data.channels[index].enabled = enable
        }
        store.save()
        let count = store.data.channels.count
        return .result(value: enable
            ? "已启用全部 \(count) 个渠道。"
            : "已停用全部 \(count) 个渠道。")
    }
}

// MARK: - 测试全部渠道

/// 并发 2 逐个试调所有已启用渠道，返回「成功 X / 失败 Y」与失败清单。
struct TestAllChannelsIntent: AppIntent {
    static var title: LocalizedStringResource = "测试全部渠道"
    static var description: IntentDescription = "并发 2 逐个试调所有已启用渠道，返回成功 / 失败数量，并列出失败渠道（最多 5 个）。"

    func perform() async throws -> some IntentResult {
        if Task.isCancelled { throw CancellationError() }

        let store = GatewayIntentContext.store
        let all = store.data.channels
        let targets = all.filter(\.enabled)
        let skipped = all.count - targets.count
        if targets.isEmpty {
            return .result(value: "没有已启用的渠道可测试。")
        }

        let tester = ChannelTester()
        var successes = 0
        var failures: [String] = []

        // 「并发 2」= 每 2 个一组送进任务组，组内并行、组间逐个推进；
        // 每组推进前检查取消，用户喊停时立刻 CancellationError 退出。
        let batchSize = 2
        var cursor = 0
        while cursor < targets.count {
            if Task.isCancelled { throw CancellationError() }
            let end = min(cursor + batchSize, targets.count)
            let batch = Array(targets[cursor..<end])
            let batchResult = await withTaskGroup(
                of: ChannelTestOutcome.self,
                returning: [ChannelTestOutcome].self
            ) { group in
                for channel in batch {
                    group.addTask { await tester.test(channel) }
                }
                var collected: [ChannelTestOutcome] = []
                for await outcome in group {
                    collected.append(outcome)
                }
                return collected
            }
            for outcome in batchResult {
                if outcome.ok {
                    successes += 1
                } else {
                    failures.append("\(outcome.name)（\(outcome.message)）")
                }
            }
            cursor = end
        }

        var text = "测试完成：成功 \(successes) / 失败 \(failures.count)。"
        if !failures.isEmpty {
            let shown = failures.prefix(5)
            text += "失败：" + shown.joined(separator: "；")
            if failures.count > shown.count {
                text += "；等 \(failures.count) 个。"
            }
        }
        if skipped > 0 {
            text += "另有 \(skipped) 个渠道已停用，未测试。"
        }
        return .result(value: text)
    }
}

/// 单个渠道试调结果（值类型，可安全跨任务组传递）。
struct ChannelTestOutcome: Sendable {
    var name: String
    var ok: Bool
    var message: String
}

/// 试调执行者：Actor 隔离。
/// 既满足 Swift 6 并发检查（非 Sendable 的仓库 / 引擎不跨隔离区传递），
/// 又保证同一时刻最多 2 个试调在跑、不会并发写同一份仓库配置。
actor ChannelTester {
    private let store: DataStore
    private let engine: GatewayEngine

    init(store: DataStore = .shared, engine: GatewayEngine = .shared) {
        self.store = store
        self.engine = engine
    }

    func test(_ channel: Channel) async -> ChannelTestOutcome {
        if Task.isCancelled {
            return ChannelTestOutcome(name: channel.name, ok: false, message: "已取消")
        }
        let result = await engine.testChannel(channel, store: store)
        let message = result.message.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChannelTestOutcome(
            name: channel.name.isEmpty ? "未命名渠道" : channel.name,
            ok: result.ok,
            message: message.isEmpty ? "无详情" : message
        )
    }
}

// MARK: - 复制最近日志

/// 把最近一条请求日志摘要写进剪贴板，方便粘贴到别处。
struct CopyLastLogIntent: AppIntent {
    static var title: LocalizedStringResource = "复制最近日志"
    static var description: IntentDescription = "把最近一条请求日志的摘要写进剪贴板，并返回同一段摘要。"

    func perform() async throws -> some IntentResult {
        let store = GatewayIntentContext.store
        guard let entry = store.logStore.entries.first else {
            return .result(value: "暂无日志。")
        }
        let summary = GatewayIntentLog.summary(of: entry)
        await MainActor.run {
            UIPasteboard.general.string = summary
        }
        return .result(value: summary)
    }
}

// MARK: - 日志 / 文案小工具

enum GatewayIntentLog {
    /// 把 Intent 失败写进日志存储（不弹窗、不打扰；与 App 内日志同一份 JSONL）。
    static func appendError(store: DataStore, model: String, group: String, reason: String) {
        var entry = LogEntry()
        entry.channelName = "快捷指令"
        entry.model = model
        entry.group = group
        entry.status = 500
        entry.error = reason
        store.logStore.append(entry)
    }

    /// 最近一条日志的人读摘要（时间 · 渠道 · 模型 · 状态 · 耗时 · 用量 · 错误）。
    static func summary(of entry: LogEntry) -> String {
        let stamp = entry.date.formatted(
            .dateTime.year().month().day().hour().minute().second()
        )
        var parts: [String] = [stamp]
        parts.append(entry.channelName.isEmpty ? "未知渠道" : entry.channelName)
        parts.append(entry.model.isEmpty ? "未知模型" : entry.model)
        parts.append("状态 \(entry.status)")
        if entry.latencyMs > 0 {
            parts.append("耗时 \(entry.latencyMs) 毫秒")
        }
        if entry.totalTokens > 0 {
            parts.append("\(entry.totalTokens) tokens")
        }
        var text = parts.joined(separator: " · ")
        if let error = entry.error, !error.isEmpty {
            text += " · 错误：\(error)"
        }
        return text
    }
}