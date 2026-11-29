import Foundation

// ============================================================================
// 兔子网关 · WebDAV 备份载荷（自动备份 / 恢复的序列化格式）
//
// ⚠️ 安全说明（重要）：
//    备份文件里包含全部渠道密钥（API Key / Secret）、访问令牌、模型倍率与账号
//    额度，属于「含密钥的本地私有备份」。请只上传到自己的 WebDAV 私有目录
//    （Nextcloud / 坚果云 / Alist / 群晖的个人账号），不要把备份文件或分享链接
//    发给别人。恢复备份会先清空当前数据（见 `apply(to:)` 的说明）。
//
// 结构（JSON）：
//    {
//      "schema":     "rabbitgateway.backup/1",     // 格式版本，结构变化时 +1
//      "exportedAt": "2026-01-01T12:00:00Z",        // 导出时间（ISO 8601）
//      "appVersion": "1.0.0",                      // 导出时的 App 版本
//      "counts":     { "channels": 12, ... },      // 各表条数，一眼核对完整性
//      "data":       { ... }                       // 完整 AppData（与 gateway-config.json 同构）
//    }
// ============================================================================

/// WebDAV 备份文件的载荷：元信息（版本 / 时间 / 条数）+ 完整本地数据。
struct BackupPayload: Codable, Equatable {

    // MARK: - 格式版本

    /// 备份格式版本号。字段结构变化（增删 AppData 字段、改语义）时 +1。
    /// 新增字段靠 `DataStore.migrationPatched` 补默认值兜底，老备份仍可恢复，
    /// 因此这个号只在「语义不兼容」时才需要递增。
    static let currentSchema = "rabbitgateway.backup/1"

    /// 备份格式标识，形如 `"rabbitgateway.backup/1"`
    var schema: String

    /// 导出时间（撮这份备份的时刻）
    var exportedAt: Date

    /// 导出时的 App 版本（`CFBundleShortVersionString`），便于判断备份新旧
    var appVersion: String

    /// 各表条数，键名与 `AppData` 字段一致；恢复前可用来一眼确认备份是否完整
    var counts: [String: Int]

    /// 完整本地数据（与 `gateway-config.json` 同构，含渠道密钥与令牌）
    var data: AppData

    // MARK: - 构造

    init(
        schema: String = BackupPayload.currentSchema,
        exportedAt: Date = Date(),
        appVersion: String = BackupPayload.currentAppVersion(),
        counts: [String: Int] = [:],
        data: AppData
    ) {
        self.schema = schema
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.counts = counts
        self.data = data
    }

    /// 当前 App 版本号；读不到（比如命令行 / 测试环境）时给个占位，避免备份里出现空串。
    static func currentAppVersion() -> String {
        guard let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !raw.isEmpty else {
            return "未标记版本"
        }
        return raw
    }

    /// 从当前数据仓库生成一份备份载荷（快照 `store.data`，不改动仓库本身）。
    static func make(from store: DataStore) -> BackupPayload {
        let snapshot = store.data
        var payload = BackupPayload(data: snapshot)
        payload.counts = Self.counts(of: snapshot)
        return payload
    }

    /// 统计各表条数。键名与 `AppData` 字段名一致，便于人工比对备份内容。
    static func counts(of data: AppData) -> [String: Int] {
        [
            "channels": data.channels.count,
            "tokens": data.tokens.count,
            "groups": data.groups.count,
            "modelRates": data.modelRates.count,
            "modelMappings": data.modelMappings.count,
            "channelModelRates": data.channelModelRates.count,
            "redemptions": data.redemptions.count,
            "ledger": data.ledger.count,
            "prompts": data.prompts.count
        ]
    }

    // MARK: - 摘要

    /// 中文摘要，用于远端备份列表的副标题与恢复成功的提示。
    var summary: String {
        let channels = counts["channels"] ?? data.channels.count
        let tokens = counts["tokens"] ?? data.tokens.count
        let groups = counts["groups"] ?? data.groups.count
        return "\(channels) 个渠道 · \(tokens) 个令牌 · \(groups) 个分组"
    }

    // MARK: - 序列化

    /// 编成备份 JSON。日期用 ISO 8601，与 `gateway-config.json` 的写法保持一致。
    static func encodeJSON(_ payload: BackupPayload) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(payload)
    }

    /// 从下载到的备份 JSON 还原载荷；格式不认识或内容损坏时返回 nil。
    static func decode(from raw: Data) -> BackupPayload? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BackupPayload.self, from: raw)
    }

    // MARK: - 应用（恢复）

    /// 把这份备份写回数据仓库：整体替换 `store.data`（等价于逐字段覆盖）并立即落盘。
    ///
    /// 兼容处理：先把 `data` 编码成 `AppData` 形态的 JSON，再走
    /// `DataStore.migrationPatched` 把「结构体默认值」合并进去后才解码 ——
    /// 因此老版本备份缺少后加的字段（含数组元素内新增字段）时不会整份解码失败，
    /// 缺的键补默认值，已有的键一律保持不动。
    ///
    /// 注意：恢复会清空当前全部渠道 / 令牌 / 倍率 / 分组 / 兑换码 / 流水与设置，
    /// 并把它们替换成这份备份的内容，操作不可撤销。
    ///
    /// - Returns: `true` = 已替换并保存成功；`false` = 备份格式不兼容，`store` 保持原样。
    @discardableResult
    func apply(to store: DataStore) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let dataJSON = try? encoder.encode(self.data) else { return false }
        let patched = DataStore.migrationPatched(dataJSON)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let merged = try? decoder.decode(AppData.self, from: patched) else { return false }
        store.data = merged
        store.save()
        return true
    }
}