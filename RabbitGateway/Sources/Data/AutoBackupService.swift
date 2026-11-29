import Foundation
import Observation

// ============================================================================
// 兔子网关 · WebDAV 自动备份服务
//
// 作用：把「每天自动备份到自己的 WebDAV / 手动立即备份 / 列出远端备份 /
//       恢复 / 删除 / 保留份数清理」这些动作收在一个 @MainActor 单例里，
//       供设置页的 BackupAutoCard 直接调用；RootView 启动时调
//       `maybeBackupOnLaunch()` 做一天一次的静默自动备份。
//
// UserDefaults key（与设置页 SettingsView.swift 里的 @AppStorage 完全一致 ——
// 同一份 UserDefaults 是唯一事实来源，设置页改开关这里立刻见效，反之亦然）：
//   server        → "webdav.server"       （WebDAV 地址）
//   user          → "webdav.user"         （WebDAV 账号）
//   password      → "webdav.password"    （WebDAV 密码，只存本机，不写进备份文件）
//   path          → "webdav.path"        （备份目录，默认 /RabbitGateway）
//   autoBackup    → "webdav.autoBackup"  （自动备份开关）
//   lastBackupAt  → "webdav.lastBackupAt"（上次成功备份时间，一天一次节流用）
//   keepCount     → "webdav.keepCount"   （保留份数，默认 7）
//
// 失败策略：自动备份失败只写 `lastBackupMessage` 并 print，不弹窗、不阻塞启动；
// 手动操作失败时把中文原因返回给调用方（卡片自行 alert）。
// ============================================================================

/// WebDAV 连接参数（一次性从 UserDefaults 读出的快照，避免跨 await 反复读）。
struct WebDAVCredentials: Equatable {
    var server: String
    var user: String
    var password: String
    var path: String

    /// 只填了地址也算可用（部分 WebDAV 允许匿名访问）；地址为空 = 未配置。
    var isConfigured: Bool {
        !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
@Observable
final class AutoBackupService {

    // MARK: - 单例

    static let shared = AutoBackupService()

    // MARK: - UserDefaults key

    /// WebDAV 服务器地址（对应设置页 `@AppStorage("webdav.server")`）
    static let serverKey = "webdav.server"
    /// WebDAV 账号（对应设置页 `@AppStorage("webdav.user")`）
    static let userKey = "webdav.user"
    /// WebDAV 密码（对应设置页 `@AppStorage("webdav.password")`，仅本机）
    static let passwordKey = "webdav.password"
    /// WebDAV 备份目录（对应设置页 `@AppStorage("webdav.path")`，默认 `/RabbitGateway`）
    static let pathKey = "webdav.path"
    /// 自动备份开关（对应设置页 `@AppStorage("webdav.autoBackup")`）
    static let autoBackupKey = "webdav.autoBackup"
    /// 上次成功备份的时间，做「一天一次」节流；值类型 Date
    static let lastBackupAtKey = "webdav.lastBackupAt"
    /// 保留份数，超过就删最旧的；默认 7
    static let keepCountKey = "webdav.keepCount"
    /// 保留份数默认值
    static let defaultKeepCount = 7

    /// 备份文件名前缀，用来在列目录时过滤掉用户放在同目录下的其它文件
    static let backupNamePrefix = "gateway-backup-"

    /// 一天一次的节流窗口（秒）。刻意取 24 小时而不是自然日，避免
    /// 「昨天 23:00 备份、今天 09:00 启动又备一份」的抖动。
    static let throttleInterval: TimeInterval = 24 * 60 * 60

    // MARK: - UI 可观察状态

    /// 上次成功备份时间（nil = 还没备份过）
    var lastBackupAt: Date?

    /// 最近一次操作的结论（成功文件名 / 失败中文原因），供卡片展示
    var lastBackupMessage: String = "尚未备份"

    /// 是否正在忙（备份 / 恢复 / 删除中），卡片用来显示 ProgressView
    var isBusy: Bool = false

    // MARK: - 内部状态

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let store: DataStore

    private init(store: DataStore = DataStore.shared) {
        self.store = store
        self.lastBackupAt = defaults.object(forKey: Self.lastBackupAtKey) as? Date
    }

    // MARK: - 凭据

    /// 从 UserDefaults 读出 WebDAV 连接参数（trim 服务器与目录，避免空格导致 URL 非法）。
    func credentials() -> WebDAVCredentials {
        WebDAVCredentials(
            server: defaults.string(forKey: Self.serverKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            user: defaults.string(forKey: Self.userKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            password: defaults.string(forKey: Self.passwordKey) ?? "",
            path: defaults.string(forKey: Self.pathKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "/RabbitGateway"
        )
    }

    /// 保留份数（读不到或小于 1 时回落默认值 7）。设置页的 Picker 写同一个 key。
    static var keepCount: Int {
        let stored = UserDefaults.standard.integer(forKey: Self.keepCountKey)
        return stored >= 1 ? stored : Self.defaultKeepCount
    }

    // MARK: - 启动时自动备份

    /// App 启动时调用：开关没开 / 没填地址 / 一天内已备过 → 直接返回；
    /// 否则后台静默备份一次。任何失败都只落 `lastBackupMessage` + print，不弹窗、不阻塞。
    func maybeBackupOnLaunch() async {
        guard defaults.bool(forKey: Self.autoBackupKey) else { return }
        guard credentials().isConfigured else {
            lastBackupMessage = "未填写 WebDAV 服务器地址，已跳过自动备份"
            return
        }
        // 一天一次节流
        if let last = lastBackupAt, Date().timeIntervalSince(last) < Self.throttleInterval { return }

        let result = await backupNow()
        // 静默：只进日志与控制台，启动路径上不弹任何错误
        print("[WebDAV] 启动自动备份：\(result)")
    }

    // MARK: - 立即备份

    /// 立即备份一份到 WebDAV。成功返回「已备份：<文件名>」，失败返回中文原因。
    func backupNow() async -> String {
        guard !isBusy else { return "正在处理，请稍候" }
        let creds = credentials()
        guard creds.isConfigured else {
            lastBackupMessage = "还没填 WebDAV 地址，请先在设置里填好服务器 / 账号 / 密码"
            return lastBackupMessage
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let payload = BackupPayload.make(from: store)
            guard let json = BackupPayload.encodeJSON(payload) else {
                throw WebDAVError.protocol("备份内容编码失败")
            }
            let client = makeClient(creds)
            let name = WebDAVClient.backupFileName()
            try await client.upload(data: json, name: name)

            let now = Date()
            lastBackupAt = now
            defaults.set(now, forKey: Self.lastBackupAtKey)
            lastBackupMessage = "已备份：\(name)"

            // 顺手清理：超过保留份数时删最旧的
            await autoDeleteOld(keep: Self.keepCount)
            return lastBackupMessage
        } catch {
            lastBackupMessage = "备份失败：\(Self.describe(error))"
            print("[WebDAV] \(lastBackupMessage)")
            return lastBackupMessage
        }
    }

    // MARK: - 远端备份列表

    /// 拉取远端备份列表（按时间倒序）。没填地址或失败时返回空数组。
    func listBackups() async -> [WebDAVBackupItem] {
        let creds = credentials()
        guard creds.isConfigured else { return [] }
        do {
            let items = try await makeClient(creds).list()
            // 目录里可能混有用户放的其它文件，只认备份命名
            return items.filter {
                $0.name.hasPrefix(Self.backupNamePrefix) && $0.name.hasSuffix(".json")
            }.sorted { $0.modified > $1.modified }
        } catch {
            print("[WebDAV] 获取备份列表失败：\(Self.describe(error))")
            return []
        }
    }

    // MARK: - 恢复

    /// 从指定备份恢复。恢复前会清空当前数据（见 `BackupPayload.apply(to:)`）。
    /// 成功 / 失败都返回一句中文结论。
    func restore(from item: WebDAVBackupItem) async -> String {
        guard !isBusy else { return "正在处理，请稍候" }
        let creds = credentials()
        guard creds.isConfigured else { return "还没填 WebDAV 地址，无法恢复" }

        isBusy = true
        defer { isBusy = false }

        do {
            let raw = try await makeClient(creds).download(name: item.name)
            guard let payload = BackupPayload.decode(from: raw) else {
                lastBackupMessage = "备份文件已损坏或格式不兼容：\(item.name)"
                return lastBackupMessage
            }
            guard payload.apply(to: store) else {
                lastBackupMessage = "备份内容与本机数据格式不兼容，未做任何改动"
                return lastBackupMessage
            }
            lastBackupMessage = "已从 \(item.name) 恢复（\(payload.summary)）"
            return lastBackupMessage
        } catch {
            lastBackupMessage = "恢复失败：\(Self.describe(error))"
            print("[WebDAV] \(lastBackupMessage)")
            return lastBackupMessage
        }
    }

    // MARK: - 删除

    /// 删除远端一份备份；返回一句中文结论。
    func delete(_ item: WebDAVBackupItem) async -> String {
        guard !isBusy else { return "正在处理，请稍候" }
        let creds = credentials()
        guard creds.isConfigured else { return "还没填 WebDAV 地址，无法删除" }

        isBusy = true
        defer { isBusy = false }

        do {
            try await makeClient(creds).delete(name: item.name)
            lastBackupMessage = "已删除 \(item.name)"
            return lastBackupMessage
        } catch {
            lastBackupMessage = "删除失败：\(Self.describe(error))"
            print("[WebDAV] \(lastBackupMessage)")
            return lastBackupMessage
        }
    }

    // MARK: - 保留份数清理

    /// 超过保留份数就删最旧的（列表已按时间倒序，`dropFirst(keep)` 之后的就是最旧的）。
    /// 备份成功后内部调用，失败静默；`keep <= 0` 视为不清理。
    func autoDeleteOld(keep: Int) async {
        guard keep > 0 else { return }
        let creds = credentials()
        guard creds.isConfigured else { return }
        do {
            let client = makeClient(creds)
            let items = try await client.list()
            let stale = items
                .filter { $0.name.hasPrefix(Self.backupNamePrefix) && $0.name.hasSuffix(".json") }
                .sorted { $0.modified > $1.modified }
                .dropFirst(keep)
            for item in stale {
                try await client.delete(name: item.name)
                print("[WebDAV] 自动清理旧备份：\(item.name)")
            }
            if !stale.isEmpty {
                lastBackupMessage += " · 清理旧备份 \(stale.count) 份"
            }
        } catch {
            // 清理失败不影响「备份成功」这个结论，只记日志
            print("[WebDAV] 清理旧备份失败：\(Self.describe(error))")
        }
    }

    // MARK: - 测试连接

    /// 测试当前填写的 WebDAV 是否可用；返回成功提示或中文失败原因。
    func testConnection() async -> String {
        let creds = credentials()
        guard creds.isConfigured else {
            return "还没填 WebDAV 地址，先填好服务器 / 账号 / 密码"
        }
        do {
            return try await makeClient(creds).testConnection()
        } catch {
            let reason = Self.describe(error)
            print("[WebDAV] 连接测试失败：\(reason)")
            return "连接失败：\(reason)"
        }
    }

    // MARK: - 私有工具

    /// 由凭据构造客户端。`WebDAVClient` 的方法本身就是 async（URLSession 原生
    /// async/await），不需要额外 continuation 包装；客户端只在本调用栈内创建和
    /// 使用，不跨隔离域传递，因此 Sendable 无虞。
    private func makeClient(_ creds: WebDAVCredentials) -> WebDAVClient {
        WebDAVClient(
            server: creds.server,
            user: creds.user,
            password: creds.password,
            path: creds.path
        )
    }

    /// 错误 → 中文原因（WebDAVError 自带 errorDescription，直接用）。
    private static func describe(_ error: Error) -> String {
        (error as? WebDAVError)?.errorDescription ?? error.localizedDescription
    }
}