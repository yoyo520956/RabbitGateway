import Foundation
import Observation

/// 本地数据仓库：全部配置（渠道 / 令牌 / 模型倍率 / 分组 / 兑换码 / 流水 / 设置）
/// 持久化在 App 沙盒 Application Support 下的 gateway-config.json。
@Observable
final class DataStore {
    /// 全 App 唯一实例（Siri 快捷指令 / 小组件快照 / 界面共用一份内存状态，
    /// 避免多个实例互相覆盖同一份 gateway-config.json）
    static let shared = DataStore()

    /// 全部本地配置；跨文件可直接读写（设置页等通过它即时生效）
    var data: AppData
    let logStore: LogStore

    private let fileURL: URL
    private let io = DispatchQueue(label: "com.rabbitgateway.store")

    init(logStore: LogStore = LogStore()) {
        self.logStore = logStore
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        fileURL = dir.appendingPathComponent("gateway-config.json")
        if let d = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(AppData.self, from: Self.migrationPatched(d)) {
            data = decoded
        } else {
            data = AppData()
            // 首次启动：写入本地账户初始额度（one-api 新用户初始额度）
            data.account = Account(quota: data.settings.initialTokenQuota, usedQuota: 0)
            data.ledger.append(QuotaLedgerEntry(kind: .initial, amount: data.settings.initialTokenQuota, note: "本地账户初始额度"))
            save()
        }
    }

    // MARK: - 持久化

    func save() {
        let snapshot = data
        let url = fileURL
        io.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            guard let d = try? encoder.encode(snapshot) else { return }
            try? d.write(to: url, options: .atomic)
        }
    }

    // MARK: - 升级兼容（缺字段补默认值）

    /// 旧版本备份 / 本地文件可能缺少后加字段，直接 decode 会整体解码失败 →
    /// 用户数据被清空。这里先把「结构体默认值」合并进 JSON 再解码：
    /// 只补缺失的键，已有的值一律保持不动。
    static func migrationPatched(_ data: Data) -> Data {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return data }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        func defaultsDict<T: Encodable>(_ value: T) -> [String: Any] {
            guard let d = try? encoder.encode(value),
                  let dict = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
            return dict
        }

        /// 递归合并：defaults 里有而 user 里没有的键补上；两侧都是字典时继续下钻
        func merge(_ user: [String: Any], into defaults: [String: Any]) -> [String: Any] {
            var out = user
            for (key, def) in defaults where out[key] == nil {
                out[key] = def
            }
            for (key, val) in out {
                guard let sub = val as? [String: Any], let def = defaults[key] as? [String: Any] else { continue }
                out[key] = merge(sub, into: def)
            }
            return out
        }

        var patched = merge(json, into: defaultsDict(AppData()))
        // 数组元素同样补默认值（渠道 / 令牌 / 分组 / 流水等都可能新增字段）。
        // 默认 AppData 的数组是空的，所以这里对每个已知列表类型显式给一个空样例当模板。
        // 注意：样例要用闭包包起来——defaultsDict 是泛型函数，直接传 Any 无法推断 T。
        let templates: [(String, () -> [String: Any])] = [
            ("channels", { defaultsDict(Channel()) }),
            ("tokens", { defaultsDict(Token()) }),
            ("modelRates", { defaultsDict(ModelRate()) }),
            ("modelMappings", { defaultsDict(ModelMapping()) }),
            ("groups", { defaultsDict(ChannelGroup()) }),
            ("redemptions", { defaultsDict(RedemptionCode()) }),
            ("ledger", { defaultsDict(QuotaLedgerEntry()) }),
            ("channelModelRates", { defaultsDict(ChannelModelRate()) }),
            ("prompts", { defaultsDict(PromptPreset()) }),
        ]
        for (key, makeDefaults) in templates {
            guard let list = patched[key] as? [[String: Any]] else { continue }
            patched[key] = list.map { merge($0, into: makeDefaults()) }
        }
        return (try? JSONSerialization.data(withJSONObject: patched)) ?? data
    }

    // MARK: - 查询辅助

    func channel(id: UUID) -> Channel? { data.channels.first { $0.id == id } }
    func token(id: UUID) -> Token? { data.tokens.first { $0.id == id } }
    func groupRate(_ name: String) -> Double { data.groups.first { $0.name == name }?.rate ?? 1 }
    func modelRate(_ model: String, fallback channelRate: Double) -> Double {
        data.modelRates.first { $0.model == model }?.rate ?? channelRate
    }

    /// 渠道 × 模型独立倍率（one-api ability）：优先级最高
    func channelModelRate(channelID: UUID, model: String) -> Double? {
        data.channelModelRates.first { $0.channelID == channelID && $0.model == model }?.rate
    }

    func upsertChannelModelRate(_ rate: ChannelModelRate) {
        if let i = data.channelModelRates.firstIndex(where: { $0.channelID == rate.channelID && $0.model == rate.model }) {
            data.channelModelRates[i].rate = rate.rate
        } else {
            data.channelModelRates.append(rate)
        }
        save()
    }

    func deleteChannelModelRate(channelID: UUID, model: String) {
        data.channelModelRates.removeAll { $0.channelID == channelID && $0.model == model }
        save()
    }

    /// 每月额度重置：到了重置日且本月未重置过 → 令牌额度恢复初始额度（one-api 无此功能，本地增强）
    @discardableResult
    func applyMonthlyResetIfNeeded() -> Int {
        let monthID = Self.monthID(Date())
        var reset = 0
        for i in data.tokens.indices {
            let token = data.tokens[i]
            guard token.quotaResetDay > 0, token.lastResetMonth != monthID else { continue }
            var t = token
            t.remainQuota = data.settings.initialTokenQuota
            t.usedQuota = 0
            t.lastResetMonth = monthID
            data.tokens[i] = t
            reset += 1
        }
        if reset > 0 { save() }
        return reset
    }

    static func monthID(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 1970, c.month ?? 1)
    }

    /// 启动时按保留天数清理旧日志（0 = 不清理）
    @discardableResult
    func pruneLogsIfNeeded() -> Int {
        let days = data.settings.logRetentionDays
        guard days > 0 else { return 0 }
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let before = logStore.entries.count
        logStore.pruneOlderThan(cutoff)
        return before - logStore.entries.count
    }
    func mappedModel(_ model: String) -> String {
        data.modelMappings.first { $0.from == model }?.to ?? model
    }

    // MARK: - 渠道 CRUD

    @discardableResult
    func upsertChannel(_ channel: Channel) -> Channel {
        var c = channel
        c.updatedAt = Date()
        if c.name.trimmingCharacters(in: .whitespaces).isEmpty {
            c.name = c.vendor.rawValue + " 渠道"
        }
        if let i = data.channels.firstIndex(where: { $0.id == c.id }) {
            data.channels[i] = c
        } else {
            data.channels.append(c)
        }
        save()
        return c
    }

    func deleteChannel(id: UUID) {
        data.channels.removeAll { $0.id == id }
        save()
    }

    func moveChannels(from source: IndexSet, to destination: Int) {
        data.channels.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func markChannelResult(id: UUID, ok: Bool, latencyMs: Int?) {
        guard let i = data.channels.firstIndex(where: { $0.id == id }) else { return }
        data.channels[i].lastTestedAt = Date()
        data.channels[i].lastTestOK = ok
        if let latencyMs { data.channels[i].lastLatencyMs = latencyMs }
        if ok {
            data.channels[i].consecutiveFailures = 0
        } else {
            data.channels[i].consecutiveFailures += 1
            // 连续失败达到阈值 → 自动禁用（one-api: ENABLE_METRIC + 阈值）
            if data.channels[i].autoDisableOnFailure,
               data.channels[i].consecutiveFailures >= data.settings.autoDisableThreshold {
                data.channels[i].enabled = false
            }
        }
        save()
    }

    func markChannelSuccess(id: UUID) { markChannelResult(id: id, ok: true, latencyMs: nil) }
    func markChannelFailure(id: UUID) { markChannelResult(id: id, ok: false, latencyMs: nil) }

    /// 记录一次调用成败（成功率降权用：保留最近 20 次）
    func recordChannelOutcome(id: UUID, ok: Bool) {
        guard let i = data.channels.firstIndex(where: { $0.id == id }) else { return }
        data.channels[i].recentOutcomes.append(ok)
        if data.channels[i].recentOutcomes.count > 20 { data.channels[i].recentOutcomes.removeFirst() }
        save()
    }

    /// 渠道亲和：成功后记住「令牌 → 渠道」
    func recordAffinity(tokenID: UUID, channelID: UUID) {
        data.affinity["token:\(tokenID.uuidString)"] = channelID.uuidString
        save()
    }

    func affinityChannelID(tokenID: UUID) -> UUID? {
        guard let raw = data.affinity["token:\(tokenID.uuidString)"] else { return nil }
        return UUID(uuidString: raw)
    }

    // MARK: - 令牌 CRUD

    func newTokenKey() -> String {
        "sk-" + Data((0 ..< 24).map { _ in UInt8.random(in: 0 ... 255) }.map { $0 })
            .map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    func upsertToken(_ token: Token) -> Token {
        var t = token
        if t.key.isEmpty { t.key = newTokenKey() }
        if t.name.trimmingCharacters(in: .whitespaces).isEmpty { t.name = "令牌 " + String(data.tokens.count + 1) }
        if let i = data.tokens.firstIndex(where: { $0.id == t.id }) {
            data.tokens[i] = t
        } else {
            data.tokens.append(t)
        }
        save()
        return t
    }

    func deleteToken(id: UUID) {
        data.tokens.removeAll { $0.id == id }
        save()
    }

    /// 新增令牌时套用「初始额度」设置（one-api: 注册赠送额度）
    @discardableResult
    func createToken(name: String = "", group: String = "default") -> Token {
        upsertToken(Token(name: name, key: newTokenKey(), group: group, remainQuota: data.settings.initialTokenQuota))
    }

    // MARK: - 模型倍率 / 映射 / 分组

    func upsertModelRate(_ rate: ModelRate) {
        if let i = data.modelRates.firstIndex(where: { $0.id == rate.id }) { data.modelRates[i] = rate }
        else { data.modelRates.append(rate) }
        save()
    }

    func deleteModelRate(id: UUID) {
        data.modelRates.removeAll { $0.id == id }
        save()
    }

    func upsertModelMapping(_ mapping: ModelMapping) {
        if let i = data.modelMappings.firstIndex(where: { $0.id == mapping.id }) { data.modelMappings[i] = mapping }
        else { data.modelMappings.append(mapping) }
        save()
    }

    func deleteModelMapping(id: UUID) {
        data.modelMappings.removeAll { $0.id == id }
        save()
    }

    func upsertGroup(_ group: ChannelGroup) {
        if let i = data.groups.firstIndex(where: { $0.id == group.id }) { data.groups[i] = group }
        else { data.groups.append(group) }
        save()
    }

    func deleteGroup(id: UUID) {
        guard let g = data.groups.first(where: { $0.id == id }), g.name != "default" else { return }
        data.groups.removeAll { $0.id == id }
        // 渠道回落到 default 组
        for i in data.channels.indices where data.channels[i].group == g.name {
            data.channels[i].group = "default"
        }
        save()
    }

    // MARK: - 兑换码（one-api 用户兑换码管理）

    enum RedeemError: LocalizedError {
        case notFound, alreadyUsed, expired
        var errorDescription: String? {
            switch self {
            case .notFound: return "兑换码不存在"
            case .alreadyUsed: return "该兑换码已被使用"
            case .expired: return "该兑换码已过期"
            }
        }
    }

    @discardableResult
    func generateRedemptionCodes(count: Int, quota: Double, expiresInDays: Int? = nil) -> [RedemptionCode] {
        var codes: [RedemptionCode] = []
        for _ in 0 ..< max(1, count) {
            let r = RedemptionCode(code: redemptionCodeString(), quota: quota)
            codes.append(r)
        }
        data.redemptions.insert(contentsOf: codes, at: 0)
        save()
        return codes
    }

    private func redemptionCodeString() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0 ..< 16).map { _ in alphabet.randomElement()! })
    }

    @discardableResult
    func redeem(_ code: String) throws -> RedemptionCode {
        let target = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let i = data.redemptions.firstIndex(where: { $0.code == target }) else { throw RedeemError.notFound }
        guard data.redemptions[i].status == .unused else { throw RedeemError.alreadyUsed }
        let amount = data.redemptions[i].quota
        data.redemptions[i].status = .used
        data.redemptions[i].usedAt = Date()
        data.account.quota += amount
        data.ledger.insert(QuotaLedgerEntry(kind: .redeem, amount: amount, note: "兑换码 \(target)"), at: 0)
        save()
        return data.redemptions[i]
    }

    // MARK: - 额度流水 & 扣费（one-api: 额度 = 分组倍率 × 模型倍率 × (提示 + 补全 × 补全倍率)）

    private static let quotaPerUnit: Double = 500_000 // 1 美元 = 500,000 额度（与 Theme 一致）

    /// 计费：倍率模式（默认，含 cache 命中折扣）或表达式模式（{prompt}/{completion} 美元表达式）
    private func computeQuota(channel: Channel, model: String, promptTokens: Int, completionTokens: Int, cachedTokens: Int) -> Double {
        let settings = data.settings
        let base = Double(promptTokens) + Double(completionTokens) * settings.completionRatio
        switch settings.billingMode {
        case .ratio:
            let groupRate = groupRate(channel.group)
            // 优先级：渠道×模型倍率 > 全局模型倍率 > 渠道倍率（one-api ability 优先）
            let modelRate = channelModelRate(channelID: channel.id, model: model)
                ?? self.modelRate(model, fallback: channel.modelRate)
            var amount = base * groupRate * modelRate
            // prompt cache 命中部分按折扣折算（new-api 的缓存计费）
            if cachedTokens > 0, promptTokens > 0 {
                let cachedShare = min(1, Double(cachedTokens) / Double(promptTokens))
                amount -= Double(promptTokens) * groupRate * modelRate * cachedShare * settings.cacheDiscount
            }
            return max(0, amount)
        case .expression:
            // 只允许数字与算术符号，避免用户表达式让 NSExpression 抛异常
            let substituted = settings.priceExpression
                .replacingOccurrences(of: "{prompt}", with: String(promptTokens))
                .replacingOccurrences(of: "{completion}", with: String(completionTokens))
                .replacingOccurrences(of: "prompt", with: String(promptTokens))
                .replacingOccurrences(of: "completion", with: String(completionTokens))
            guard substituted.range(of: "[^0-9+\\-*/(). eE]", options: .regularExpression) == nil,
                  let value = NSExpression(format: substituted).expressionValue(with: nil, context: nil) as? Double
            else {
                // 表达式非法 → 回落倍率模式，保证不崩
                return max(0, base * groupRate(channel.group) * self.modelRate(model, fallback: channel.modelRate))
            }
            return max(0, value) * Self.quotaPerUnit
        }
    }

    @discardableResult
    func consumeQuota(channel: Channel, token: Token?, model: String, promptTokens: Int, completionTokens: Int, cachedTokens: Int = 0) -> Double {
        let amount = computeQuota(channel: channel, model: model, promptTokens: promptTokens, completionTokens: completionTokens, cachedTokens: cachedTokens)
        guard amount > 0 else { return 0 }
        data.account.usedQuota += amount
        if var t = token, !t.unlimitedQuota {
            t.remainQuota = max(0, t.remainQuota - amount)
            t.usedQuota += amount
            upsertToken(t)
        }
        data.ledger.insert(
            QuotaLedgerEntry(kind: .consume, amount: -amount, channelName: channel.name, model: model, tokenName: token?.name),
            at: 0
        )
        if data.ledger.count > 500 { data.ledger.removeLast() }
        save()
        return amount
    }

    // MARK: - 统计

    func stats() -> DashboardStats {
        var s = DashboardStats()
        s.channelsTotal = data.channels.count
        s.channelsEnabled = data.channels.filter(\.enabled).count
        s.channelsDisabledByFailure = data.channels.filter { !$0.enabled && $0.autoDisableOnFailure }.count
        s.tokensTotal = data.tokens.count
        s.tokensUsable = data.tokens.filter(\.isUsable).count
        var models = Set<String>()
        for c in data.channels where c.enabled { models.formUnion(c.models) }
        s.modelsCount = models.count
        let today = Calendar.current.startOfDay(for: Date())
        for e in logStore.entries where e.date >= today {
            s.todayCalls += 1
            s.todayQuota += e.quota
            s.todayTokens += e.totalTokens
        }
        let week = logStore.dailyStats(days: 7)
        s.calls7d = week
        let total = logStore.entries.filter { $0.date >= today.addingTimeInterval(-7 * 86400) }
        if !total.isEmpty {
            s.successRate7d = Double(total.filter { $0.status < 400 }.count) / Double(total.count)
        }
        return s
    }

    // MARK: - 背景媒体（沙盒 backgrounds 目录）

    func backgroundsDir() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("backgrounds")
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func backgroundAssetURL() -> URL? {
        guard let name = data.settings.backgroundAssetName else { return nil }
        let url = backgroundsDir().appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 写入背景媒体（图片 Data 或视频文件拷贝），返回稳定文件名
    @discardableResult
    func saveBackgroundAsset(data: Data? = nil, copyFrom source: URL? = nil) throws -> String {
        let name = "bg-" + UUID().uuidString
        let dest = backgroundsDir().appendingPathComponent(name)
        if let data {
            try data.write(to: dest)
        } else if let source {
            try FileManager.default.copyItem(at: source, to: dest)
        } else {
            throw CocoaError(.fileNoSuchFile)
        }
        // 只保留一份背景文件，换媒体时清掉旧的
        if let old = backgroundAssetURL(), old.lastPathComponent != name {
            try? FileManager.default.removeItem(at: old)
        }
        return name
    }

    func clearBackgroundAsset() {
        if let url = backgroundAssetURL() { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - 导入 / 导出 / 重置

    func exportData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(data)) ?? Data("{}".utf8)
    }

    func importData(_ d: Data) throws {
        let decoded = try JSONDecoder().decode(AppData.self, from: Self.migrationPatched(d))
        data = decoded
        save()
    }

    func resetAll() {
        data = AppData()
        data.account = Account(quota: data.settings.initialTokenQuota, usedQuota: 0)
        data.ledger.append(QuotaLedgerEntry(kind: .initial, amount: data.settings.initialTokenQuota, note: "本地账户初始额度"))
        save()
        logStore.clear()
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}