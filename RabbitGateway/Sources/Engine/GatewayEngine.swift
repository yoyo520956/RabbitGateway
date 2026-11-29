import Foundation

// ============================================================================
// 兔子网关 · 网关引擎（对应 one-api 的 relay 层）
//
// 本轮加固目标：免费 API 极易中断、报各种错，引擎必须比 one-api 更 robust。
// 全部恢复策略集中在本文件，调用方（RelayTesterView / ChannelsView /
// ChannelEditorView）的公开 API 签名保持不变：
//   candidateChannels / chat / chatStream / fetchModels / testChannel。
//
//  1. 错误分类 classify(error:)：
//     GatewayError.http：401/403 → keyAuth；429 / 408 / 500/502/503/504 → capacity；
//     其他 4xx → unknown；其他 5xx 同样按 capacity 处理（上游自身问题）。
//     URLError：timedOut / networkConnectionLost / notConnectedToInternet /
//     cannotConnectToHost / cannotFindHost / dataNotAllowed / dnsLookupFailed
//     → network；其他 → unknown。
//     取消（CancellationError / Task.isCancelled）单独识别：不冷却、不重试。
//  2. 渠道选择：优先级升序 + 同优先级 weight 加权随机（既有语义保留），
//     额外跳过 enabled == false 与 cooldownUntil 晚于 Date() 的渠道。
//  3. 换 Key / 换渠道（rotateKeysOnFailure 开时）：
//     keyAuth    → 换同渠道下一个可用 Key 重试 1 次；仍失败 → 标记该 Key
//                   failureCount+1 并直接换下一渠道，不设冷却
//                   （是 Key 的问题，不是渠道的问题）；
//     capacity/network → 同渠道内先换 Key 重试 1 次，仍失败 →
//                   cooldownUntil = now + cooldownMinutes，consecutiveFailures+1
//                   （达到 autoDisableThreshold 自动禁用的既有逻辑保留），
//                   写 lastFailureReason，再换下一渠道；
//     unknown    → 直接换下一渠道，不冷却、不退避；
//     rotateKeysOnFailure 关时 → 任何失败都直接换渠道。
//  4. 重试间隔指数退避 0.5s → 1s → 2s（封顶 4s），仅 capacity/network；
//     keyAuth 立即换 Key 不等待。默认无限重试（用户明确要求：免费 API 老是
//     中断也要继续重试）：每轮把所有未冷却渠道试完，仍有渠道在冷却就等到期
//     再来下一轮；仅「用户取消」或「所有渠道都被自动禁用」才真正停止。
//     maxTotalAttempts 仍保留为安全阀（默认 Int.max，可在设置里改为有限次数）。
//  5. 流式：尚未向用户吐出任何 token 之前失败 → streamFailover 开时自动
//     切换到下一渠道从头重试（trace 记录全部尝试，同样是无限轮次）；
//     已经吐了 token 之后失败 → 不再重试（避免内容重复），把已收到的部分文本
//     作为成功结果收尾，最后错误写进 outcome.partialError 与 outcome.attempts。
//  6. 每次尝试都记录 AttemptTrace（成功那次 kind == nil，message 形如
//     "200 · 1234ms"），成功与失败的 LogEntry 都带上 attempts。
//  7. resetCooldown(channelID:store:)：清除该渠道 cooldownUntil /
//     consecutiveFailures / lastFailureReason 并 save()。
//
// 本轮新增能力（对标 new-api）：
//  8. 敏感词过滤：chat / chatStream 组装请求前，检查最后一条 user 消息是否
//     命中敏感词（大小写不敏感）：block → 抛 GatewayError.sensitiveWord；
//     mask → 把所有 user 消息内容中的敏感词替换为「★」再发送。
//  9. 渠道亲和：candidateChannels 新增可选参数 token（默认 nil 保持旧调用
//     兼容）。开启且 token 非 nil 时，把上次该令牌成功的渠道排到候选首位
//     （不在候选里则忽略）；chat / chatStream 成功后 recordAffinity。
// 10. 成功率自动降权：加权随机时，近 20 次成功率低于阈值的渠道有效权重
//     ×0.1（max(1, weight/10)）；每次尝试结束都 recordChannelOutcome。
// 11. 缓存计费：解析 OpenAI 兼容 usage.prompt_tokens_details.cached_tokens
//     （流式 chunk 与非流式都解析；anthropic / gemini 无此字段为 0），
//     经 ChatOutcome.cachedTokens → LogEntry.cachedTokens → consumeQuota。
// 12. 非 chat 端点试调：EndpointKind（对话 / 向量 / 绘图 / Responses）+
//     GenericOutcome + genericCall(endpoint:channel:model:input:store:)，
//     统一按 OpenAI 兼容构造；失败分类沿用 classify；不计费但写日志
//     （quota = 0）。Responses 走 POST {base}/responses。
// 13. 渠道余额查询：queryChannelBalance(channel:) 依次尝试
//     /dashboard/billing/credit_grants（total_available）与
//     /dashboard/billing/subscription（hard_limit_usd），返回美元文本；
//     自身不修改渠道，写回由调用方负责。
// 14. 令牌速率限制（RPM / TPM，对标 new-api 的同名能力）：chat / chatStream
//     入口执行（敏感词过滤之后、渠道选择之前）。token 非 nil 且
//     rateLimitPerMin > 0 或 tokenLimitPerMin > 0 时，用引擎内内存计数器
//     做 60 秒窗口：超请求上限抛 GatewayError.rateLimited「超过每分钟请求
//     上限（N 次 / 分钟）」，超 token 上限抛「超过每分钟 Token 上限」；
//     放行才写入计数（requests+1、tokens += max(1, 输入字符数/3)）。
//     取消 / 敏感词等前置失败发生在写入之前，不计入窗口。
//     IP 限制（token.allowedIPs）不做运行时拦截：本 App 是出站客户端，
//     不存在「客户端 IP」概念（服务端限 IP 由上游 one-api 侧执行）；
//     TokensView 只负责录入与展示 allowedIPs。
// 15. Responses 端点：EndpointKind.responses，proto != .openai 抛
//     GatewayError.transport「该上游协议暂不支持此端点」；
//     summary 依次取 output_text 字符串、output[0].content[0].text，
//     取不到给「已响应（无文本输出）」。
// ============================================================================

// MARK: - 既有数据结构（公开契约：字段只增不减）

struct ChatMessage: Codable, Equatable {
    var role: String      // system / user / assistant
    var content: String
}

struct ChatOutcome {
    var text: String
    var promptTokens: Int
    var completionTokens: Int
    var totalTokens: Int
    var tokensEstimated: Bool
    var latencyMs: Int
    var channelName: String
    var vendor: ChannelVendor
    var attempts: [AttemptTrace] = []   // 新增：本次请求的全部尝试痕迹（含成功那次）
    var partialError: String?           // 新增：流式吐字后中断的最后错误；nil = 完整成功
    var cachedTokens: Int = 0           // 新增：prompt cache 命中 token（缓存计费折扣用）
}

struct ChannelTestResult {
    var ok: Bool
    var latencyMs: Int
    var message: String
    var models: [String] = []
}

/// 非 chat 端点类型（new-api 的 embeddings / images / responses 试调）
enum EndpointKind: String, Codable, CaseIterable, Identifiable {
    case chat = "对话", embeddings = "向量", images = "绘图", responses = "Responses"
    var id: String { rawValue }
}

/// 非 chat 端点试调结果（写日志 / 展示用）
struct GenericOutcome {
    var summary: String
    var latencyMs: Int
    var channelName: String
    var rawBytes: Int
}

enum StreamEvent {
    case channel(String)
    case delta(String)
    case usage(prompt: Int, completion: Int)
    case finished(ChatOutcome)
}

enum GatewayError: LocalizedError {
    case noChannel(String)
    case invalidBaseURL(String)
    case http(status: Int, message: String)
    case transport(String)
    case sensitiveWord(String)          // 新增：命中敏感词且设置为「拦截请求」
    case rateLimited(String)            // 新增：令牌速率限制（RPM / TPM）超限

    var errorDescription: String? {
        switch self {
        case .noChannel(let model): return "没有可用的模型 \(model) 渠道"
        case .invalidBaseURL(let url): return "渠道地址无效：\(url)"
        case .http(let status, let message): return "上游返回 \(status)：\(message)"
        case .transport(let message): return "网络错误：\(message)"
        case .sensitiveWord(let word): return "请求包含敏感词「\(word)」，已按设置拦截"
        case .rateLimited(let message): return message
        }
    }
}

final class GatewayEngine {

    static let shared = GatewayEngine()

    /// 每次请求的总尝试上限（安全阀兜底值）。免费渠道极易全部同时故障，
    /// 用户要求「无限重试」：默认 Int.max（不限次），用户仍可在设置里改为
    /// 「最多 N 次」防止失控（settings.maxRetriesPerRequest > 0 时生效）。
    /// 唯一硬性停止条件：用户取消 / 所有渠道都被自动禁用。
    static var maxTotalAttempts: Int { Int.max }

    /// 本次请求实际使用的尝试上限：设置里填 0 = 无限重试（默认）。
    static func attemptCap(settings: Settings) -> Int {
        settings.maxRetriesPerRequest > 0 ? settings.maxRetriesPerRequest : Int.max
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()

    // MARK: - 错误分类（恢复策略的入口）

    /// 把任意 Error 归类为 FailureKind，决定「换 Key / 换渠道 / 是否冷却」。
    /// 取消（CancellationError / Task.isCancelled）与无法归类的错误一律 unknown。
    static func classify(error: Error) -> FailureKind {
        if error is CancellationError { return .unknown }

        // 传输层错误：只有明确的网络类才判 network，取消/解析类归 unknown
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .cannotFindHost, .dataNotAllowed, .dnsLookupFailed:
                return .network
            default:
                return .unknown
            }
        }

        // HTTP 层错误
        if let gatewayError = error as? GatewayError {
            if case GatewayError.http(let status, _) = gatewayError {
                switch status {
                case 401, 403:
                    return .keyAuth
                case 429, 408:
                    return .capacity
                case 500, 502, 503, 504:
                    return .capacity
                default:
                    // 其他 5xx 同样是上游自身问题（容量/不可用）
                    if (500 ... 599).contains(status) { return .capacity }
                    return .unknown
                }
            }
            return .unknown
        }

        return .unknown
    }

    // MARK: - 渠道选择（负载均衡）

    /// 候选渠道：分组 + 模型匹配 + 启用 + 未冷却，按优先级升序排列，
    /// 同优先级内 weight 加权随机（既有语义保留；开启自动降权后成功率低的
    /// 渠道有效权重 ×0.1）。
    /// prefer 指定渠道时只选它；若它已禁用或正在冷却，则回落到自动选择。
    /// token 非 nil 且开启渠道亲和时：上次该令牌成功的渠道若仍在候选里，
    /// 排到第一位（不在则忽略）。
    func candidateChannels(model: String, group: String, prefer channelID: UUID?, token: Token? = nil, in store: DataStore) -> [Channel] {
        let now = Date()
        let settings = store.data.settings
        var pool = store.data.channels.filter { channel in
            guard channel.enabled, channel.models.contains(model), channel.group == group else { return false }
            if let until = channel.cooldownUntil, until > now { return false }   // 冷却中，跳过
            return true
        }
        // 渠道亲和：令牌 → 上次成功的渠道（仅当它仍在合格候选里）
        if settings.channelAffinity, let token, !pool.isEmpty,
           let affinityID = store.affinityChannelID(tokenID: token.id),
           let index = pool.firstIndex(where: { $0.id == affinityID }) {
            let preferred = pool.remove(at: index)
            pool.insert(preferred, at: 0)
        }
        if let id = channelID, let ch = pool.first(where: { $0.id == id }) { return [ch] }
        let sorted = pool.sorted { a, b in
            a.priority != b.priority ? a.priority < b.priority : a.createdAt < b.createdAt
        }
        // 同优先级内按「有效权重」加权随机（成功率自动降权）
        var result: [Channel] = []
        var i = 0
        while i < sorted.count {
            let pr = sorted[i].priority
            var same: [Channel] = []
            while i < sorted.count && sorted[i].priority == pr {
                same.append(sorted[i])
                i += 1
            }
            var bag: [Channel] = []
            for c in same {
                bag.append(contentsOf: Array(repeating: c, count: max(1, self.effectiveWeight(of: c, settings: settings))))
            }
            bag.shuffle()
            result.append(contentsOf: bag)
        }
        return result
    }

    /// 有效权重：开启自动降权且近 20 次成功率低于阈值 → max(1, weight/10)；
    /// recentOutcomes 空视为 100% 成功率（不降权）。
    private func effectiveWeight(of channel: Channel, settings: Settings) -> Int {
        guard settings.autoDegradeEnabled, !channel.recentOutcomes.isEmpty else { return channel.weight }
        let ok = channel.recentOutcomes.filter { $0 }.count
        let rate = Double(ok) / Double(channel.recentOutcomes.count)
        if rate < settings.autoDegradeThreshold { return max(1, channel.weight / 10) }
        return channel.weight
    }

    /// 冷却等待：所有匹配渠道都在冷却时，返回距离最近一次冷却到期的秒数；
    /// 没有匹配渠道、或匹配渠道全部被禁用（不存在未来会回到可用的渠道）时返回 nil。
    /// 无限重试靠它兜底：「全部冷却」≠「请求失败」——等到期后渠道自动重新入队。
    static func cooldownWait(model: String, group: String, in store: DataStore) -> TimeInterval? {
        let now = Date()
        var soonest: TimeInterval?
        for channel in store.data.channels {
            guard channel.enabled, channel.models.contains(model), channel.group == group else { continue }
            guard let until = channel.cooldownUntil, until > now else { continue }
            let delta = until.timeIntervalSince(now)
            if soonest == nil || delta < soonest! { soonest = delta }
        }
        return soonest
    }

    // MARK: - 敏感词过滤（本地过滤，不依赖任何云服务）

    /// 组装请求前的敏感词处理：
    /// - block：检查最后一条 user 消息，命中任一关键词 → 抛 GatewayError.sensitiveWord；
    /// - mask：把所有 user 消息内容中的敏感词替换为「★」再发送。
    /// 关键词比较大小写不敏感；去首尾空格后为空的词被忽略。
    private func sensitiveFilter(messages: [ChatMessage], settings: Settings) throws -> [ChatMessage] {
        guard settings.sensitiveEnabled else { return messages }
        let words = settings.sensitiveWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return messages }

        switch settings.sensitiveAction {
        case .block:
            if let lastUser = messages.last(where: { $0.role == "user" }),
               let hit = words.first(where: { lastUser.content.range(of: $0, options: .caseInsensitive) != nil }) {
                throw GatewayError.sensitiveWord(hit)
            }
            return messages
        case .mask:
            var result = messages
            for i in result.indices where result[i].role == "user" {
                var content = result[i].content
                for word in words { content = GatewayEngine.masked(content, word: word) }
                result[i].content = content
            }
            return result
        }
    }

    /// 大小写不敏感地把 text 中所有 word 出现处替换为「★」
    private static func masked(_ text: String, word: String) -> String {
        guard !word.isEmpty else { return text }
        var ranges: [Range<String.Index>] = []
        var cursor = text.startIndex
        while let range = text.range(of: word, options: .caseInsensitive, range: cursor..<text.endIndex) {
            ranges.append(range)
            cursor = range.upperBound
            if cursor == text.endIndex { break }
        }
        guard !ranges.isEmpty else { return text }
        var out = ""
        var consumed = text.startIndex
        for range in ranges {
            out += text[consumed..<range.lowerBound]
            out += "★"
            consumed = range.upperBound
        }
        out += text[consumed...]
        return out
    }

    // MARK: - 令牌速率限制（RPM / TPM，对标 new-api；60 秒滑动窗口）
    //
    // 说明：Token.allowedIPs（允许访问的 IP / CIDR）不做运行时拦截。
    // 本 App 是出站客户端 —— 请求由 iPhone 主动发出，没有「客户端 IP」概念，
    // 也无法从出站连接推断对端来源 IP；IP 白名单只能由上游 one-api 服务端
    // 执行。这里只做录入与展示（见 TokensView），引擎侧不校验。

    /// 令牌级速率计数器（NSLock 保护的内存字典，不落盘：窗口只有 60 秒，
    /// 重启清零是可接受语义）。key = token.id.uuidString。
    private let rateLock = NSLock()
    private var rateBuckets: [String: (windowStart: Date, requests: Int, tokens: Int)] = [:]

    /// 需要限流的令牌才纳入：token 非 nil 且（rateLimitPerMin > 0 或
    /// tokenLimitPerMin > 0）。返回 key 与两个上限（0 = 该项不限）。
    private func rateLimitWindow(of token: Token?) -> (key: String, requests: Int, tokens: Int)? {
        guard let token, token.rateLimitPerMin > 0 || token.tokenLimitPerMin > 0 else { return nil }
        return (token.id.uuidString, token.rateLimitPerMin, token.tokenLimitPerMin)
    }

    /// 在 chat / chatStream 入口执行（敏感词过滤之后、渠道选择之前）：
    ///   - now - windowStart >= 60 → 重置窗口；
    ///   - requests + 1 > rateLimitPerMin → 抛 GatewayError.rateLimited；
    ///   - tokens + max(1, 输入字符数 / 3) > tokenLimitPerMin → 同样抛错；
    ///   - 放行才写入 buckets（requests+1、tokens += 估算）。
    /// 所有超限判断都在写入之前完成，故取消 / 敏感词等前置失败不计入窗口。
    private func enforceRateLimit(token: Token?, inputText: String) throws {
        guard let window = rateLimitWindow(of: token) else { return }
        let now = Date()
        let estimate = max(1, inputText.count / 3)   // 输入 token 估算（与补全估算同源：约 3 字符 / token）
        rateLock.lock()
        defer { rateLock.unlock() }
        var bucket = rateBuckets[window.key] ?? (windowStart: now, requests: 0, tokens: 0)
        if now.timeIntervalSince(bucket.windowStart) >= 60 {
            bucket = (windowStart: now, requests: 0, tokens: 0)
        }
        if window.requests > 0, bucket.requests + 1 > window.requests {
            throw GatewayError.rateLimited("超过每分钟请求上限（\(window.requests) 次 / 分钟）")
        }
        if window.tokens > 0, bucket.tokens + estimate > window.tokens {
            throw GatewayError.rateLimited("超过每分钟 Token 上限")
        }
        bucket.requests += 1
        bucket.tokens += estimate
        rateBuckets[window.key] = bucket
    }

    /// RPM / TPM 的估算输入：过滤后全部消息正文合计字符数（与补全 token 的
    /// 「约 3 字符 / token」同源估算口径）。
    private func rateLimitInput(of messages: [ChatMessage]) -> String {
        messages.map(\.content).joined(separator: "\n")
    }

    // MARK: - 冷却重置（渠道行「重置冷却」用）

    /// 清除该渠道的冷却时间、连续失败计数与失败原因，并持久化。
    func resetCooldown(channelID: UUID, store: DataStore) {
        guard let i = store.data.channels.firstIndex(where: { $0.id == channelID }) else { return }
        store.data.channels[i].cooldownUntil = nil
        store.data.channels[i].consecutiveFailures = 0
        store.data.channels[i].lastFailureReason = nil
        store.save()
    }

    // MARK: - 非流式对话：分类 → 换 Key → 退避 → 冷却 → 故障转移 → 计费 → 日志

    func chat(messages: [ChatMessage], model: String, group: String = "default", channel channelID: UUID? = nil, token: Token? = nil, store: DataStore) async throws -> ChatOutcome {
        let resolved = store.mappedModel(model)
        let settings = store.data.settings
        // 敏感词过滤：组装请求前拦截 / 打码（block 命中直接抛错，不触网）
        let requestMessages = try sensitiveFilter(messages: messages, settings: settings)
        // 令牌速率限制（RPM / TPM）：在敏感词过滤之后、渠道选择之前执行；
        // 放行才写入计数，故取消 / 敏感词等前置失败不计入窗口
        try enforceRateLimit(token: token, inputText: rateLimitInput(of: requestMessages))
        let candidates = candidateChannels(model: resolved, group: group, prefer: channelID, token: token, in: store)
        if candidates.isEmpty { throw GatewayError.noChannel(model) }

        let rotate = settings.rotateKeysOnFailure
        var traces: [AttemptTrace] = []
        var attemptCount = 0
        var backoffStep = 0
        var lastError: Error = GatewayError.noChannel(model)

        outer: while true {
            if Task.isCancelled { throw CancellationError() }
            // 每轮重新计算候选：冷却到期 / 用户启用渠道都会自动回归；
            // 本轮无可用渠道时，若还有渠道在冷却中就等到期重来（无限重试），
            // 只有不可能再有渠道回到可用（全部被禁用 / 无匹配模型）才退出。
            let live = GatewayEngine.candidateChannels(
                model: resolved, group: group, prefer: channelID, token: token, in: store
            )
            if live.isEmpty {
                if let wait = GatewayEngine.cooldownWait(model: resolved, group: group, in: store) {
                    try await sleep(seconds: min(wait, 30))
                    continue outer
                }
                break outer
            }
            if attemptCount >= GatewayEngine.attemptCap(settings: settings) { break outer }

            for (index, channel) in live.enumerated() {
            let keys = channel.keys.filter(\.enabled)
            let hasKeys = !keys.isEmpty
            var keyCursor = 0            // 当前 Key 下标；无 Key 时固定用 nil
            var rotatedOnce = false      // 本渠道是否已做过「换 Key 重试 1 次」

            while true {
                if Task.isCancelled { throw CancellationError() }
                if attemptCount >= GatewayEngine.attemptCap(settings: settings) { break outer }
                attemptCount += 1

                let key: ChannelKey? = hasKeys ? keys[keyCursor % keys.count] : nil
                let suffix = GatewayEngine.keySuffix(of: key)
                let started = Date()

                do {
                    let outcome = try await sendOnce(channel: channel, key: key, model: resolved, messages: requestMessages)
                    let latencyMs = Int(Date().timeIntervalSince(started) * 1000)
                    traces.append(AttemptTrace(
                        channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                        latencyMs: latencyMs, status: 200, kind: nil, message: "200 · \(latencyMs)ms"
                    ))
                    if let key { GatewayEngine.markKeyResult(store: store, channelID: channel.id, keyID: key.id, ok: true) }
                    store.markChannelSuccess(id: channel.id)
                    store.recordChannelOutcome(id: channel.id, ok: true)
                    if let token { store.recordAffinity(tokenID: token.id, channelID: channel.id) }
                    let consumed = store.consumeQuota(
                        channel: channel, token: token, model: resolved,
                        promptTokens: outcome.promptTokens, completionTokens: outcome.completionTokens,
                        cachedTokens: outcome.cachedTokens
                    )
                    var final = outcome
                    final.latencyMs = latencyMs
                    final.attempts = traces
                    recordLog(store: store, channel: channel, model: resolved, token: token,
                              outcome: final, quota: consumed, stream: false, status: 200,
                              attempts: traces, error: nil)
                    return final
                } catch {
                    // 取消：不冷却、不标记 Key 失败、不重试，直接抛出
                    if Task.isCancelled || error is CancellationError { throw CancellationError() }

                    let caught: Error = error
                    let kind: FailureKind = GatewayEngine.classify(error: caught)
                    let latencyMs = Int(Date().timeIntervalSince(started) * 1000)
                    traces.append(AttemptTrace(
                        channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                        latencyMs: latencyMs, status: statusCode(of: error), kind: kind,
                        message: GatewayEngine.traceMessage(kind: kind, error: error)
                    ))
                    lastError = error
                    store.recordChannelOutcome(id: channel.id, ok: false)
                    if kind == .keyAuth, let key {
                        GatewayEngine.markKeyResult(store: store, channelID: channel.id, keyID: key.id, ok: false)
                    }

                    let decision = GatewayEngine.decide(
                        kind: kind, settings: settings,
                        canRotateKey: hasKeys && keys.count > 1 && !rotatedOnce,
                        rotate: rotate
                    )
                    if decision.cooldown {
                        coolDown(store: store, channel: channel, kind: kind, minutes: settings.cooldownMinutes,
                                 reason: errorDescription(of: error))
                    }
                    if decision.rotateKey {
                        keyCursor += 1
                        rotatedOnce = true
                        if decision.backoff {
                            backoffStep += 1
                            try await sleep(seconds: backoffDelay(step: backoffStep - 1))
                        }
                        continue        // 同渠道换 Key，立即/退避后重试
                    }
                    // 换下一渠道（capacity/network 先退避；keyAuth / unknown 立即换）。
                    // 无限重试模式下不 break outer：本轮剩余渠道继续试，
                    // 之后由外层 while 重新计算候选（冷却到期的渠道自动回归）。
                    if index + 1 < live.count, decision.backoff {
                        backoffStep += 1
                        try await sleep(seconds: backoffDelay(step: backoffStep - 1))
                    }
                    break   // 跳出本渠道的 while true，进入 for 的下一个渠道
                }
            }
            }
        }

        // 所有候选渠道都失败：记录带全部痕迹的错误日志
        recordErrorLog(store: store, model: resolved, token: token, error: lastError,
                       attempts: traces, stream: false)
        throw lastError
    }

    // MARK: - 流式对话（打字机）：吐字前故障转移 / 吐字后保留部分结果

    func chatStream(messages: [ChatMessage], model: String, group: String = "default", channel channelID: UUID? = nil, token: Token? = nil, store: DataStore) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let outcome = try await self.runStreaming(
                        messages: messages, model: model, group: group, channelID: channelID,
                        token: token, store: store,
                        onEvent: { event in continuation.yield(event) }
                    )
                    continuation.yield(.finished(outcome))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 流式主循环：逐个候选渠道尝试，失败按分类换 Key / 换渠道（可配故障转移）。
    /// 已向用户吐出 token 后失败 → 返回部分结果收尾，不再重试。
    private func runStreaming(
        messages: [ChatMessage], model: String, group: String, channelID: UUID?, token: Token?, store: DataStore,
        onEvent: @escaping @Sendable (StreamEvent) -> Void
    ) async throws -> ChatOutcome {
        let resolved = store.mappedModel(model)
        let settings = store.data.settings
        // 敏感词过滤：组装请求前拦截 / 打码（block 命中直接抛错，不触网）
        let requestMessages = try sensitiveFilter(messages: messages, settings: settings)
        // 令牌速率限制（RPM / TPM）：与 chat() 同一个入口规则，流式同样执行
        try enforceRateLimit(token: token, inputText: rateLimitInput(of: requestMessages))
        let candidates = candidateChannels(model: resolved, group: group, prefer: channelID, token: token, in: store)
        if candidates.isEmpty { throw GatewayError.noChannel(model) }

        let rotate = settings.rotateKeysOnFailure
        let failover = settings.streamFailover
        var traces: [AttemptTrace] = []
        var attemptCount = 0
        var backoffStep = 0
        var lastError: Error = GatewayError.noChannel(model)

        outer: while true {
            if Task.isCancelled { throw CancellationError() }
            // 每轮重新计算候选：冷却到期 / 用户启用渠道都会自动回归；
            // 本轮无可用渠道时，若还有渠道在冷却中就等到期重来（无限重试），
            // 只有不可能再有渠道回到可用（全部被禁用 / 无匹配模型）才退出。
            let live = GatewayEngine.candidateChannels(
                model: resolved, group: group, prefer: channelID, token: token, in: store
            )
            if live.isEmpty {
                if let wait = GatewayEngine.cooldownWait(model: resolved, group: group, in: store) {
                    try await sleep(seconds: min(wait, 30))
                    continue outer
                }
                break outer
            }
            if attemptCount >= GatewayEngine.attemptCap(settings: settings) { break outer }

            for (index, channel) in live.enumerated() {
            let keys = channel.keys.filter(\.enabled)
            let hasKeys = !keys.isEmpty
            var keyCursor = 0
            var rotatedOnce = false
            onEvent(.channel(channel.name))

            while true {
                if Task.isCancelled { throw CancellationError() }
                if attemptCount >= GatewayEngine.attemptCap(settings: settings) { break outer }
                attemptCount += 1

                let key: ChannelKey? = hasKeys ? keys[keyCursor % keys.count] : nil
                let suffix = GatewayEngine.keySuffix(of: key)
                let started = Date()
                let result = await runStreamOnce(
                    channel: channel, key: key, model: resolved, messages: requestMessages,
                    onDelta: { chunk in onEvent(.delta(chunk)) },
                    onUsage: { prompt, completion in onEvent(.usage(prompt: prompt, completion: completion)) }
                )

                switch result {
                case .done(var outcome):
                    let latencyMs = Int(Date().timeIntervalSince(started) * 1000)
                    outcome.latencyMs = latencyMs
                    traces.append(AttemptTrace(
                        channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                        latencyMs: latencyMs, status: 200, kind: nil, message: "200 · \(latencyMs)ms"
                    ))
                    if let key { GatewayEngine.markKeyResult(store: store, channelID: channel.id, keyID: key.id, ok: true) }
                    store.markChannelSuccess(id: channel.id)
                    store.recordChannelOutcome(id: channel.id, ok: true)
                    if let token { store.recordAffinity(tokenID: token.id, channelID: channel.id) }
                    let consumed = store.consumeQuota(
                        channel: channel, token: token, model: resolved,
                        promptTokens: outcome.promptTokens, completionTokens: outcome.completionTokens,
                        cachedTokens: outcome.cachedTokens
                    )
                    var final = outcome
                    final.attempts = traces
                    recordLog(store: store, channel: channel, model: resolved, token: token,
                              outcome: final, quota: consumed, stream: true, status: 200,
                              attempts: traces, error: nil)
                    return final

                case .aborted(let partial, let promptTokens, let completionTokens, let latencyMs, let error):
                    if Task.isCancelled || error is CancellationError { throw CancellationError() }

                    let caught: Error = error
                    let kind: FailureKind = GatewayEngine.classify(error: caught)
                    traces.append(AttemptTrace(
                        channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                        latencyMs: latencyMs, status: statusCode(of: error), kind: kind,
                        message: GatewayEngine.traceMessage(kind: kind, error: error)
                    ))
                    lastError = error
                    store.recordChannelOutcome(id: channel.id, ok: false)
                    if kind == .keyAuth, let key {
                        GatewayEngine.markKeyResult(store: store, channelID: channel.id, keyID: key.id, ok: false)
                    }

                    // 已经吐过 token：不再重试（避免内容重复），部分文本按成功收尾
                    if !partial.isEmpty {
                        if kind.isRetriable {
                            coolDown(store: store, channel: channel, kind: kind,
                                     minutes: settings.cooldownMinutes, reason: errorDescription(of: error))
                        }
                        let estimated = completionTokens == 0
                        let completion = completionTokens == 0 ? max(1, partial.count / 3) : completionTokens
                        var final = ChatOutcome(
                            text: partial, promptTokens: promptTokens, completionTokens: completion,
                            totalTokens: promptTokens + completion, tokensEstimated: estimated,
                            latencyMs: latencyMs, channelName: channel.name, vendor: channel.vendor
                        )
                        final.attempts = traces
                        final.partialError = errorDescription(of: error)
                        let consumed = store.consumeQuota(
                            channel: channel, token: token, model: resolved,
                            promptTokens: promptTokens, completionTokens: completion
                        )
                        recordLog(store: store, channel: channel, model: resolved, token: token,
                                  outcome: final, quota: consumed, stream: true, status: 200,
                                  attempts: traces, error: "流式中断（已保留部分输出）：\(errorDescription(of: error))")
                        return final
                    }

                    // 尚未吐出任何 token：按设置做「换 Key / 换渠道」故障转移
                    guard failover else {
                        recordErrorLog(store: store, model: resolved, token: token, error: error,
                                      attempts: traces, stream: true)
                        throw error
                    }

                    let decision = GatewayEngine.decide(
                        kind: kind, settings: settings,
                        canRotateKey: hasKeys && keys.count > 1 && !rotatedOnce,
                        rotate: rotate
                    )
                    if decision.cooldown {
                        coolDown(store: store, channel: channel, kind: kind,
                                 minutes: settings.cooldownMinutes, reason: errorDescription(of: error))
                    }
                    if decision.rotateKey {
                        keyCursor += 1
                        rotatedOnce = true
                        if decision.backoff {
                            backoffStep += 1
                            try await sleep(seconds: backoffDelay(step: backoffStep - 1))
                        }
                        continue
                    }
                    if index + 1 < live.count, decision.backoff {
                        backoffStep += 1
                        try await sleep(seconds: backoffDelay(step: backoffStep - 1))
                    }
                    // 换下一渠道：跳出本渠道的 while true，进入 for 的下一个渠道；
                    // 本轮全部试完后由外层 while 重新计算候选继续重试（无限重试）。
                    break
                }
            }
            }
        }

        recordErrorLog(store: store, model: resolved, token: token, error: lastError,
                       attempts: traces, stream: true)
        throw lastError
    }

    // MARK: - 拉取上游模型列表

    func fetchModels(channel: Channel) async throws -> [String] {
        let proto = channel.vendor.proto
        let base = normalizeBase(channel.baseURL, proto: proto)
        let keys = channel.keys.filter(\.enabled)
        guard !base.isEmpty, base != "https://" else { throw GatewayError.invalidBaseURL(channel.baseURL) }
        var request: URLRequest
        switch proto {
        case .openai, .anthropic:
            guard let url = URL(string: base + "/models") else { throw GatewayError.invalidBaseURL(channel.baseURL) }
            request = URLRequest(url: url)
            if let k = keys.first {
                if proto == .openai {
                    request.setValue("Bearer \(k.value)", forHTTPHeaderField: "Authorization")
                } else {
                    request.setValue(k.value, forHTTPHeaderField: "x-api-key")
                    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                }
            }
        case .gemini:
            var components = URLComponents(string: base + "/v1beta/models")
            if let k = keys.first { components?.queryItems = [URLQueryItem(name: "key", value: k.value)] }
            guard let url = components?.url else { throw GatewayError.invalidBaseURL(channel.baseURL) }
            request = URLRequest(url: url)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GatewayError.transport("无效响应") }
        guard http.statusCode < 400 else {
            throw GatewayError.http(status: http.statusCode, message: extractErrorMessage(String(data: data, encoding: .utf8) ?? "") ?? "HTTP \(http.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GatewayError.transport("返回不是合法 JSON") }
        var models: [String] = []
        if let list = json["data"] as? [[String: Any]] {
            models = list.compactMap { $0["id"] as? String }
        } else if let list = json["models"] as? [[String: Any]] {
            models = list.compactMap { ($0["name"] as? String)?.replacingOccurrences(of: "models/", with: "") }
        }
        return models
    }

    // MARK: - 渠道测试（one-api 的渠道测试，走完整链路：计费 + 日志）

    func testChannel(_ channel: Channel, store: DataStore, model: String? = nil) async -> ChannelTestResult {
        let start = Date()
        let testModel = model ?? channel.models.first ?? "gpt-3.5-turbo"

        // 前置检查：被禁用 / 正在冷却的渠道直接给明确提示，
        // 否则只会笼统地报「没有可用的模型 X 渠道」，用户无从下手。
        if !channel.enabled {
            return ChannelTestResult(ok: false, latencyMs: 0, message: "渠道已禁用，请先在渠道列表启用后再测试。")
        }
        if let until = channel.cooldownUntil, until > Date() {
            let minutes = max(1, Int(until.timeIntervalSinceNow / 60) + 1)
            return ChannelTestResult(ok: false, latencyMs: 0,
                                     message: "渠道正在冷却中（约 \(minutes) 分钟后解除），可稍后重试或在渠道页重置冷却。")
        }

        do {
            // 测试提示词来自设置（one-api 的 TEST_PROMPT）；不预置任何提示词，
            // 用户未设置时用中性默认「你好」。
            let prompt = store.data.settings.testPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let outcome = try await chat(
                messages: [ChatMessage(role: "user", content: prompt.isEmpty ? "你好" : prompt)],
                model: testModel, group: channel.group, channel: channel.id, token: nil, store: store
            )
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            var message = "「\(testModel)」→ \(outcome.text.prefix(60))"
            // 既有行为保留：成功后把检测到的模型列表一并返回
            var detected: [String] = []
            if let list = try? await fetchModels(channel) { detected = list }
            // 附加说明：若这次成功经历了故障转移 / 换 Key，一并告诉用户（加固策略可见）
            if outcome.attempts.count > 1 {
                message += "（自动切换 \(outcome.attempts.count - 1) 次后成功）"
            }
            return ChannelTestResult(ok: true, latencyMs: latency, message: message, models: detected)
        } catch {
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            return ChannelTestResult(ok: false, latencyMs: latency, message: error.localizedDescription)
        }
    }

    // MARK: - 非 chat 端点试调（new-api：embeddings / images / responses 测试）

    /// 非 chat 端点试调：chat 直接复用 chat()（summary 为回复前 60 字）；
    /// embeddings / images / responses 统一按 OpenAI 兼容构造（上游协议为
    /// anthropic / gemini 时抛 GatewayError.transport「该上游协议暂不支持此
    /// 端点」）。失败分类沿用 classify；不计费，但写日志（attempts 只记一条
    /// 痕迹，model 用传入 model，quota = 0）。
    func genericCall(endpoint: EndpointKind, channel: Channel, model: String, input: String, store: DataStore) async throws -> GenericOutcome {
        switch endpoint {
        case .chat:
            let outcome = try await chat(
                messages: [ChatMessage(role: "user", content: input)],
                model: model, group: channel.group, channel: channel.id, token: nil, store: store
            )
            return GenericOutcome(
                summary: String(outcome.text.prefix(60)),
                latencyMs: outcome.latencyMs,
                channelName: channel.name,
                rawBytes: 0
            )
        case .embeddings, .images, .responses:
            if channel.vendor.proto != .openai { throw GatewayError.transport("该上游协议暂不支持此端点") }
            return try await genericOpenAICall(endpoint: endpoint, channel: channel, model: model, input: input, store: store)
        }
    }

    /// OpenAI 兼容 embeddings / images / responses 单次试调（含日志；不做计费）
    private func genericOpenAICall(
        endpoint: EndpointKind, channel: Channel, model: String, input: String, store: DataStore
    ) async throws -> GenericOutcome {
        let base = normalizeBase(channel.baseURL, proto: channel.vendor.proto)
        guard !base.isEmpty, base != "https://" else { throw GatewayError.invalidBaseURL(channel.baseURL) }
        let key = channel.keys.filter(\.enabled).first
        let suffix = GatewayEngine.keySuffix(of: key)

        let path: String
        switch endpoint {
        case .embeddings: path = "/embeddings"
        case .images: path = "/images/generations"
        case .responses: path = "/responses"
        case .chat: path = "/chat/completions"
        }
        var body: [String: Any] = ["model": model]
        switch endpoint {
        case .embeddings, .responses:
            body["input"] = input
            if endpoint == .responses { body["stream"] = false }
        case .images:
            body["prompt"] = input
            body["size"] = "1024x1024"
            body["n"] = 1
        case .chat:
            break
        }
        guard let url = URL(string: base + path) else { throw GatewayError.invalidBaseURL(channel.baseURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key.value)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let started = Date()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw GatewayError.transport("无效响应") }
            guard http.statusCode < 400 else {
                let bodyText = String(data: data, encoding: .utf8) ?? ""
                throw GatewayError.http(status: http.statusCode, message: extractErrorMessage(bodyText) ?? "HTTP \(http.statusCode)")
            }
            let latencyMs = Int(Date().timeIntervalSince(started) * 1000)
            var summary = "已响应（\(data.count) 字节）"
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                switch endpoint {
                case .embeddings: summary = GatewayEngine.embeddingsSummary(json)
                case .images: summary = GatewayEngine.imagesSummary(json)
                case .responses: summary = GatewayEngine.responsesSummary(json)
                case .chat: summary = "已响应（无文本输出）"
                }
            }
            let trace = AttemptTrace(
                channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                latencyMs: latencyMs, status: 200, kind: nil, message: "200 · \(latencyMs)ms"
            )
            store.recordChannelOutcome(id: channel.id, ok: true)
            store.logStore.append(
                LogEntry(
                    date: Date(),
                    channelName: channel.name,
                    channelID: channel.id.uuidString,
                    vendor: channel.vendor.rawValue,
                    tokenName: "调试",
                    model: model,
                    group: channel.group,
                    stream: false,
                    promptTokens: 0,
                    completionTokens: 0,
                    totalTokens: 0,
                    quota: 0,
                    latencyMs: latencyMs,
                    status: 200,
                    error: nil,
                    attempts: [trace]
                )
            )
            return GenericOutcome(summary: summary, latencyMs: latencyMs, channelName: channel.name, rawBytes: data.count)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            let caught: Error = error
            let kind: FailureKind = GatewayEngine.classify(error: caught)
            let latencyMs = Int(Date().timeIntervalSince(started) * 1000)
            let trace = AttemptTrace(
                channelName: channel.name, vendor: channel.vendor.rawValue, keySuffix: suffix,
                latencyMs: latencyMs, status: statusCode(of: error), kind: kind,
                message: GatewayEngine.traceMessage(kind: kind, error: error)
            )
            store.recordChannelOutcome(id: channel.id, ok: false)
            if kind.isRetriable {
                coolDown(store: store, channel: channel, kind: kind,
                         minutes: store.data.settings.cooldownMinutes, reason: errorDescription(of: error))
            }
            recordErrorLog(store: store, model: model, token: nil, error: error, attempts: [trace], stream: false)
            throw error
        }
    }

    /// responses 摘要：依次取 output_text 字符串、output[0].content[0].text；
    /// 都取不到给「已响应（无文本输出）」（与 new-api 的 extractor 同口径）。
    private static func responsesSummary(_ json: [String: Any]) -> String {
        if let text = json["output_text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        if let output = json["output"] as? [[String: Any]],
           let first = output.first,
           let content = first["content"] as? [[String: Any]],
           let block = content.first,
           let text = block["text"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return "已响应（无文本输出）"
    }

    /// embeddings 摘要：向量维度 × 条数 + usage tokens
    private static func embeddingsSummary(_ json: [String: Any]) -> String {
        guard let list = json["data"] as? [[String: Any]] else { return "0 条向量" }
        let dim = (list.first?["embedding"] as? [Any])?.count ?? 0
        var summary = "\(dim) 维 × \(list.count) 条"
        if let usage = json["usage"] as? [String: Any] {
            let prompt = usage["prompt_tokens"] as? Int ?? 0
            let total = usage["total_tokens"] as? Int ?? prompt
            summary += " · tokens \(total)"
        }
        return summary
    }

    /// images 摘要：图片数量 + 字节量（base64 长度）或 URL
    private static func imagesSummary(_ json: [String: Any]) -> String {
        guard let list = json["data"] as? [[String: Any]] else { return "0 张图片" }
        var parts: [String] = ["\(list.count) 张图片"]
        if let first = list.first {
            if let b64 = first["b64_json"] as? String {
                parts.append("base64 \(b64.count) 字节")
            } else if let url = first["url"] as? String, !url.isEmpty {
                parts.append("URL \(url)")
            }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 渠道余额查询（new-api：上游余额；写回由调用方负责）

    /// 查询 OpenAI 兼容上游余额：依次尝试
    /// GET {base}/dashboard/billing/credit_grants（total_available）与
    /// GET {base}/dashboard/billing/subscription（hard_limit_usd），
    /// 返回美元文本（如「$3.42 / 上限 $10.00」）与数值（美元）。
    /// 自身不修改 Channel，由调用方写回 balanceText / balanceUpdatedAt。
    func queryChannelBalance(channel: Channel) async throws -> (text: String, quota: Double) {
        guard channel.vendor.proto == .openai else { throw GatewayError.transport("该协议暂不支持余额查询") }
        let base = normalizeBase(channel.baseURL, proto: .openai)
        guard !base.isEmpty, base != "https://" else { throw GatewayError.invalidBaseURL(channel.baseURL) }
        let headers: [String: String] = {
            var h: [String: String] = [:]
            if let key = channel.keys.filter(\.enabled).first {
                h["Authorization"] = "Bearer \(key.value)"
            }
            return h
        }()

        var credit: Double?
        if let request = GatewayEngine.billingRequest(base: base, path: "/dashboard/billing/credit_grants", headers: headers),
           let json = await billingJSON(request: request) {
            credit = GatewayEngine.number(json["total_available"])
        }
        var limit: Double?
        if let request = GatewayEngine.billingRequest(base: base, path: "/dashboard/billing/subscription", headers: headers),
           let json = await billingJSON(request: request) {
            limit = GatewayEngine.number(json["hard_limit_usd"])
        }

        if let credit, let limit {
            return (String(format: "$%.2f / 上限 $%.2f", credit, limit), credit)
        } else if let limit {
            return (String(format: "上限 $%.2f", limit), limit)
        } else if let credit {
            return (String(format: "$%.2f", credit), credit)
        }
        throw GatewayError.transport("未获取到余额信息")
    }

    private static func billingRequest(base: String, path: String, headers: [String: String]) -> URLRequest? {
        guard let url = URL(string: base + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        return request
    }

    private func billingJSON(request: URLRequest) async -> [String: Any]? {
        guard let result = try? await session.data(for: request),
              let http = result.response as? HTTPURLResponse, http.statusCode < 400,
              let json = try? JSONSerialization.jsonObject(with: result.data) as? [String: Any] else { return nil }
        return json
    }

    private static func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String { return Double(s) }
        return nil
    }

    // MARK: - 恢复策略内部件

    /// 一次失败的处置决策
    private struct FailureDecision {
        var rotateKey: Bool = false       // 换同渠道下一个 Key 重试
        var backoff: Bool = false         // 重试前指数退避
        var cooldown: Bool = false        // 给渠道设冷却
        var switchChannel: Bool = false   // 换到下一渠道
    }

    /// FailureKind + 当前设置 → 下一步动作（换 Key / 退避 / 冷却 / 换渠道）
    private static func decide(kind: FailureKind, settings: Settings, canRotateKey: Bool, rotate: Bool) -> FailureDecision {
        guard rotate else {
            // 关闭「失败时轮换 Key」：任何失败都直接换渠道
            return FailureDecision(switchChannel: true)
        }
        switch kind {
        case .keyAuth:
            // 401/403：同渠道换 Key 重试一次；仍失败直接换渠道，不冷却
            return canRotateKey
                ? FailureDecision(rotateKey: true)
                : FailureDecision(switchChannel: true)
        case .capacity, .network:
            // 容量/限流/网络：先换 Key 重试一次；仍失败 → 冷却渠道后换渠道
            return canRotateKey
                ? FailureDecision(rotateKey: true, backoff: true)
                : FailureDecision(backoff: true, cooldown: true, switchChannel: true)
        case .unknown:
            // 无法归类：不背锅，直接换渠道，不冷却、不退避
            return FailureDecision(switchChannel: true)
        }
    }

    /// 指数退避：0.5s → 1s → 2s → 封顶 4s
    private func backoffDelay(step: Int) -> Double {
        switch step {
        case 0: return 0.5
        case 1: return 1
        case 2: return 2
        default: return 4
        }
    }

    /// 可取消的退避睡眠（Task.sleep 在取消时抛错，统一转换为 CancellationError）
    private func sleep(seconds: Double) async throws {
        guard seconds > 0 else { return }
        if Task.isCancelled { throw CancellationError() }
        do {
            try await Task.sleep(nanoseconds: UInt64((seconds * 1_000_000_000).rounded()))
        } catch {
            throw CancellationError()
        }
    }

    /// 容量/网络类失败：给渠道设冷却 + 记录失败原因，并沿用既有
    /// 「连续失败 +1 → 达到 autoDisableThreshold 自动禁用」逻辑。
    private func coolDown(store: DataStore, channel: Channel, kind: FailureKind, minutes: Int, reason: String) {
        guard let i = store.data.channels.firstIndex(where: { $0.id == channel.id }) else { return }
        store.data.channels[i].cooldownUntil = Date().addingTimeInterval(TimeInterval(max(0, minutes) * 60))
        store.data.channels[i].lastFailureReason = "\(kind.rawValue)：\(reason)"
        store.save()
        store.markChannelFailure(id: channel.id)
        // 本地通知（免费证书可用：本地通知不需要任何 entitlement）
        let name = store.data.channels[i].name.isEmpty ? store.data.channels[i].vendor.rawValue : store.data.channels[i].name
        FailureNotifier.notifyIfNeeded(
            store: store,
            title: store.data.channels[i].enabled ? "「\(name)」进入冷却" : "「\(name)」已自动禁用",
            body: "\(kind.rawValue)：\(reason)"
        )
    }

    /// Key 级计数：成功 → usedCount+1 且清零 failureCount；keyAuth 失败 → failureCount+1
    private static func markKeyResult(store: DataStore, channelID: UUID, keyID: UUID, ok: Bool) {
        guard let ci = store.data.channels.firstIndex(where: { $0.id == channelID }),
              let ki = store.data.channels[ci].keys.firstIndex(where: { $0.id == keyID }) else { return }
        if ok {
            store.data.channels[ci].keys[ki].usedCount += 1
            store.data.channels[ci].keys[ki].failureCount = 0
        } else {
            store.data.channels[ci].keys[ki].failureCount += 1
        }
        store.save()
    }

    private static func keySuffix(of key: ChannelKey?) -> String {
        guard let value = key?.value, !value.isEmpty else { return "—" }
        return String(value.suffix(4))
    }

    private func statusCode(of error: Error) -> Int? {
        guard let gatewayError = error as? GatewayError,
              case GatewayError.http(let status, _) = gatewayError else { return nil }
        return status
    }

    private func errorDescription(of error: Error) -> String {
        if let gatewayError = error as? GatewayError {
            return gatewayError.errorDescription ?? "请求失败"
        }
        return error.localizedDescription
    }

    private static func traceMessage(kind: FailureKind, error: Error) -> String {
        if let gatewayError = error as? GatewayError {
            return "\(kind.rawValue) · \(gatewayError.errorDescription ?? "请求失败")"
        }
        return "\(kind.rawValue) · \(error.localizedDescription)"
    }

    // MARK: - 请求构造

    private func makeRequest(channel: Channel, key: ChannelKey?, model: String, messages: [ChatMessage], stream: Bool) throws -> URLRequest {
        let proto = channel.vendor.proto
        let base = normalizeBase(channel.baseURL, proto: proto)
        var url: URL
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: [String: Any] = [:]

        switch proto {
        case .openai:
            guard let u = URL(string: base + "/chat/completions") else { throw GatewayError.invalidBaseURL(channel.baseURL) }
            url = u
            if let key { headers["Authorization"] = "Bearer \(key.value)" }
            body = [
                "model": model,
                "messages": messages.map { ["role": $0.role, "content": $0.content] },
                "stream": stream,
            ]
            if stream { body["stream_options"] = ["include_usage": true] }

        case .anthropic:
            guard let u = URL(string: base + "/messages") else { throw GatewayError.invalidBaseURL(channel.baseURL) }
            url = u
            if let key { headers["x-api-key"] = key.value }
            headers["anthropic-version"] = "2023-06-01"
            var system = ""
            var converted: [[String: String]] = []
            for m in messages {
                if m.role == "system" { system = m.content; continue }
                converted.append(["role": m.role == "assistant" ? "assistant" : "user", "content": m.content])
            }
            body = ["model": model, "max_tokens": 2048, "messages": converted, "stream": stream]
            if !system.isEmpty { body["system"] = system }

        case .gemini:
            let action = stream ? "streamGenerateContent?alt=sse" : "generateContent"
            let escaped = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            var components = URLComponents(string: base + "/v1beta/models/\(escaped):\(action)")
            if let key { components?.queryItems = [URLQueryItem(name: "key", value: key.value)] }
            guard let u = components?.url else { throw GatewayError.invalidBaseURL(channel.baseURL) }
            url = u
            var system = ""
            var contents: [[String: Any]] = []
            for m in messages {
                if m.role == "system" { system = m.content; continue }
                contents.append(["role": m.role == "assistant" ? "model" : "user", "parts": [["text": m.content]]])
            }
            body = ["contents": contents, "generationConfig": ["temperature": 0.7]]
            if !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func normalizeBase(_ base: String, proto: ChannelProtocol) -> String {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        if b.isEmpty { return "https://" }
        switch proto {
        case .openai, .anthropic:
            if !b.contains("/v") { b += "/v1" }
        case .gemini:
            if b.hasSuffix("/v1") { b.removeLast(3) }
        }
        return b
    }

    // MARK: - 发送与解析（非流式）

    private func sendOnce(channel: Channel, key: ChannelKey?, model: String, messages: [ChatMessage]) async throws -> ChatOutcome {
        let start = Date()
        let request = try makeRequest(channel: channel, key: key, model: model, messages: messages, stream: false)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GatewayError.transport("无效响应") }
        guard http.statusCode < 400 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GatewayError.http(status: http.statusCode, message: extractErrorMessage(body) ?? "HTTP \(http.statusCode)")
        }
        let parsed = parseCompletion(data: data, proto: channel.vendor.proto)
        return ChatOutcome(
            text: parsed.text,
            promptTokens: parsed.promptTokens,
            completionTokens: parsed.completionTokens,
            totalTokens: parsed.promptTokens + parsed.completionTokens,
            tokensEstimated: parsed.estimated,
            latencyMs: Int(Date().timeIntervalSince(start) * 1000),
            channelName: channel.name,
            vendor: channel.vendor,
            cachedTokens: parsed.cachedTokens
        )
    }

    // MARK: - 发送与解析（流式 SSE）

    /// 单次流式尝试的结果：
    /// - done：完整成功；
    /// - aborted：中断（可能已收到部分文本），error 为最后错误，由上层按
    ///   「是否已吐字 / streamFailover 设置」决定收尾还是重试。
    private enum StreamAttemptResult {
        case done(ChatOutcome)
        case aborted(text: String, promptTokens: Int, completionTokens: Int, latencyMs: Int, error: Error)
    }

    private func runStreamOnce(
        channel: Channel, key: ChannelKey?, model: String, messages: [ChatMessage],
        onDelta: @escaping @Sendable (String) -> Void,
        onUsage: @escaping @Sendable (Int, Int) -> Void
    ) async -> StreamAttemptResult {
        let start = Date()
        var text = ""
        var promptTokens = 0
        var completionTokens = 0
        var cachedTokens = 0

        let emit: (String) -> Void = { chunk in
            text += chunk
            onDelta(chunk)
        }
        // 收尾统计：补全 token 缺失时按字符数估算（one-api 同源做法）
        let finalMetrics: () -> (prompt: Int, completion: Int, estimated: Bool) = {
            var completion = completionTokens
            var estimated = false
            if completion == 0, !text.isEmpty {
                completion = max(1, text.count / 3)
                estimated = true
            }
            return (promptTokens, completion, estimated)
        }
        let abort: (Error) -> StreamAttemptResult = { error in
            if !text.isEmpty { onUsage(finalMetrics().prompt, finalMetrics().completion) }
            return .aborted(text: text, promptTokens: promptTokens, completionTokens: completionTokens,
                            latencyMs: Int(Date().timeIntervalSince(start) * 1000), error: error)
        }

        do {
            let request = try makeRequest(channel: channel, key: key, model: model, messages: messages, stream: true)
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .aborted(text: "", promptTokens: 0, completionTokens: 0, latencyMs: 0,
                                error: GatewayError.transport("无效响应"))
            }
            guard http.statusCode < 400 else {
                var body = ""
                for try await line in bytes.lines { body += line }
                return .aborted(
                    text: "", promptTokens: 0, completionTokens: 0,
                    latencyMs: Int(Date().timeIntervalSince(start) * 1000),
                    error: GatewayError.http(status: http.statusCode,
                                             message: extractErrorMessage(body) ?? "HTTP \(http.statusCode)")
                )
            }
            for try await line in bytes.lines {
                if Task.isCancelled { return abort(CancellationError()) }
                guard line.hasPrefix("data:") else { continue }
                let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                switch channel.vendor.proto {
                case .openai:
                    if let choices = json["choices"] as? [[String: Any]], let first = choices.first {
                        if let delta = first["delta"] as? [String: Any],
                           let content = delta["content"] as? String, !content.isEmpty {
                            emit(content)
                        } else if let message = first["message"] as? [String: Any],
                                  let content = message["content"] as? String, !content.isEmpty {
                            emit(content)
                        }
                    }
                    if let usage = json["usage"] as? [String: Any] {
                        promptTokens = (usage["prompt_tokens"] as? Int) ?? promptTokens
                        completionTokens = (usage["completion_tokens"] as? Int) ?? completionTokens
                        // prompt cache 命中（new-api 缓存计费；anthropic / gemini 无此字段）
                        cachedTokens = GatewayEngine.parseCachedTokens(usage)
                    }
                case .anthropic:
                    switch json["type"] as? String {
                    case "content_block_delta":
                        if let delta = json["delta"] as? [String: Any],
                           let content = delta["text"] as? String, !content.isEmpty {
                            emit(content)
                        }
                    case "message_start":
                        if let message = json["message"] as? [String: Any],
                           let usage = message["usage"] as? [String: Any] {
                            promptTokens = (usage["input_tokens"] as? Int) ?? promptTokens
                        }
                    case "message_delta":
                        if let usage = json["usage"] as? [String: Any] {
                            completionTokens = (usage["output_tokens"] as? Int) ?? completionTokens
                        }
                    default:
                        break
                    }
                case .gemini:
                    if let candidates = json["candidates"] as? [[String: Any]], let first = candidates.first,
                       let content = first["content"] as? [String: Any],
                       let parts = content["parts"] as? [[String: Any]], let part = parts.first,
                       let chunk = part["text"] as? String, !chunk.isEmpty {
                        emit(chunk)
                    }
                    if let usage = json["usageMetadata"] as? [String: Any] {
                        promptTokens = (usage["promptTokenCount"] as? Int) ?? promptTokens
                        completionTokens = (usage["candidatesTokenCount"] as? Int) ?? completionTokens
                    }
                }
            }
            let metrics = finalMetrics()
            onUsage(metrics.prompt, metrics.completion)
            return .done(ChatOutcome(
                text: text,
                promptTokens: metrics.prompt,
                completionTokens: metrics.completion,
                totalTokens: metrics.prompt + metrics.completion,
                tokensEstimated: metrics.estimated,
                latencyMs: Int(Date().timeIntervalSince(start) * 1000),
                channelName: channel.name,
                vendor: channel.vendor,
                cachedTokens: cachedTokens
            ))
        } catch {
            return abort(error)
        }
    }

    private func parseCompletion(data: Data, proto: ChannelProtocol) -> (text: String, promptTokens: Int, completionTokens: Int, cachedTokens: Int, estimated: Bool) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", 0, 0, 0, false)
        }
        var text = ""
        var promptTokens = 0
        var completionTokens = 0
        var cachedTokens = 0
        switch proto {
        case .openai:
            if let choices = json["choices"] as? [[String: Any]], let first = choices.first,
               let message = first["message"] as? [String: Any],
               let content = message["content"] as? String {
                text = content
            }
            if let usage = json["usage"] as? [String: Any] {
                promptTokens = usage["prompt_tokens"] as? Int ?? 0
                completionTokens = usage["completion_tokens"] as? Int ?? 0
                // prompt cache 命中（new-api 缓存计费；anthropic / gemini 无此字段）
                cachedTokens = GatewayEngine.parseCachedTokens(usage)
            }
        case .anthropic:
            if let content = json["content"] as? [[String: Any]], let first = content.first,
               let chunk = first["text"] as? String {
                text = chunk
            }
            if let usage = json["usage"] as? [String: Any] {
                promptTokens = usage["input_tokens"] as? Int ?? 0
                completionTokens = usage["output_tokens"] as? Int ?? 0
            }
        case .gemini:
            if let candidates = json["candidates"] as? [[String: Any]], let first = candidates.first,
               let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]], let part = parts.first,
               let chunk = part["text"] as? String {
                text = chunk
            }
            if let usage = json["usageMetadata"] as? [String: Any] {
                promptTokens = usage["promptTokenCount"] as? Int ?? 0
                completionTokens = usage["candidatesTokenCount"] as? Int ?? 0
            }
        }
        var estimated = false
        if completionTokens == 0, !text.isEmpty {
            estimated = true
            completionTokens = max(1, text.count / 3)
        }
        return (text, promptTokens, completionTokens, cachedTokens, estimated)
    }

    /// OpenAI 兼容 usage.prompt_tokens_details.cached_tokens（缺失 = 0）
    private static func parseCachedTokens(_ usage: [String: Any]) -> Int {
        guard let details = usage["prompt_tokens_details"] as? [String: Any] else { return 0 }
        return (details["cached_tokens"] as? Int) ?? 0
    }

    private func extractErrorMessage(_ body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"] as? [String: Any] {
            if let message = error["message"] as? String { return message }
            if let type = error["type"] as? String { return type }
        }
        if let error = json["error"] as? String { return error }
        if let message = json["message"] as? String { return message }
        return nil
    }

    // MARK: - 日志（带全部尝试痕迹）

    private func recordLog(store: DataStore, channel: Channel, model: String, token: Token?, outcome: ChatOutcome, quota: Double, stream: Bool, status: Int, attempts: [AttemptTrace], error: String?) {
        store.logStore.append(
            LogEntry(
                date: Date(),
                channelName: channel.name,
                channelID: channel.id.uuidString,
                vendor: channel.vendor.rawValue,
                tokenName: token?.name ?? "未使用令牌",
                model: model,
                group: channel.group,
                stream: stream,
                promptTokens: outcome.promptTokens,
                completionTokens: outcome.completionTokens,
                totalTokens: outcome.totalTokens,
                quota: quota,
                latencyMs: outcome.latencyMs,
                status: status,
                error: error,
                attempts: attempts,
                cachedTokens: outcome.cachedTokens
            )
        )
    }

    /// 全部尝试都失败（或未开启流式故障转移）时的错误日志，同样带上 attempts
    private func recordErrorLog(store: DataStore, model: String, token: Token?, error: Error, attempts: [AttemptTrace], stream: Bool) {
        let caught: Error = error
        let kind: FailureKind = GatewayEngine.classify(error: caught)
        let last = attempts.last
        let channelID = last.flatMap { trace in
            store.data.channels.first { $0.name == trace.channelName }?.id.uuidString
        }
        store.logStore.append(
            LogEntry(
                date: Date(),
                channelName: last?.channelName ?? "—",
                channelID: channelID,
                vendor: last?.vendor,
                tokenName: token?.name ?? "未使用令牌",
                model: model,
                group: "default",
                stream: stream,
                latencyMs: last?.latencyMs ?? 0,
                status: statusCode(of: error) ?? 500,
                error: "\(kind.rawValue)：\(errorDescription(of: error))",
                attempts: attempts
            )
        )
    }
}
