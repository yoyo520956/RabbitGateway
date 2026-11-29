import Foundation

/// 日志存储：App 容器内 JSONL 追加写入，内存中最多保留 2000 条（新的在前）。
/// 对应 one-api 的 logs 表查询（按渠道 / 令牌 / 模型 / 时间 / 关键字筛选）。
final class LogStore {
    private let fileURL: URL
    private(set) var entries: [LogEntry] = []
    private let maxInMemory = 2000
    private let io = DispatchQueue(label: "com.rabbitgateway.logs")

    init(fileName: String = "gateway-logs.jsonl") {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        Self.ensureDir(dir)
        fileURL = dir.appendingPathComponent(fileName)
        load()
    }

    private static func ensureDir(_ dir: URL) {
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func load() {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [LogEntry] = []
        for line in text.split(separator: "\n") {
            guard let d = Data(line.utf8.base64DecodedOrSelf()), let e = try? decoder.decode(LogEntry.self, from: d) else { continue }
            loaded.append(e)
        }
        entries = loaded.reversed()
    }

    func append(_ entry: LogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > maxInMemory { entries.removeLast(entries.count - maxInMemory) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let d = try? encoder.encode(entry), var line = String(data: d, encoding: .utf8) else { return }
        line += "\n"
        io.async { [fileURL] in
            Self.ensureDir(fileURL.deletingLastPathComponent())
            if let h = try? FileHandle(forWritingTo: fileURL) {
                h.seekToEndOfFile()
                if let d2 = line.data(using: .utf8) { try? h.write(contentsOf: d2) }
                try? h.close()
            } else if let d2 = line.data(using: .utf8) {
                try? d2.write(to: fileURL)
            }
        }
    }

    func clear() {
        entries.removeAll()
        io.async { [fileURL] in try? FileManager.default.removeItem(at: fileURL) }
    }

    /// 清理早于某个时间的日志（内存 + 文件整体重写）
    func pruneOlderThan(_ cutoff: Date) {
        let kept = entries.filter { $0.date >= cutoff }
        guard kept.count != entries.count else { return }
        entries = kept
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        io.async { [fileURL] in
            Self.ensureDir(fileURL.deletingLastPathComponent())
            var text = ""
            for e in kept {
                if let d = try? encoder.encode(e), let line = String(data: d, encoding: .utf8) {
                    text += line + "\n"
                }
            }
            try? text.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 查询

    struct Filter {
        var channelName: String?
        var tokenName: String?
        var model: String?
        var keyword: String?
        var onlyErrors = false
        var since: Date?
        func matches(_ e: LogEntry) -> Bool {
            if let channelName, e.channelName != channelName { return false }
            if let tokenName, e.tokenName != tokenName { return false }
            if let model, e.model != model { return false }
            if onlyErrors && e.status < 400 { return false }
            if let since, e.date < since { return false }
            if let keyword, !keyword.isEmpty {
                let k = keyword.lowercased()
                let hay = "\(e.channelName) \(e.model) \(e.tokenName) \(e.error ?? "")".lowercased()
                if !hay.contains(k) { return false }
            }
            return true
        }
    }

    func query(_ filter: Filter = Filter(), limit: Int = 100, offset: Int = 0) -> [LogEntry] {
        var result = entries.filter { filter.matches($0) }
        if offset >= result.count { return [] }
        result = Array(result[min(offset, result.count) ..< min(offset + limit, result.count)])
        return result
    }

    /// 最近 N 天的按日聚合（仪表盘图表用）
    func dailyStats(days: Int = 7, now: Date = Date()) -> [(date: Date, calls: Int, quota: Double)] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        guard let first = cal.date(byAdding: .day, value: -(days - 1), to: startOfToday) else { return [] }
        var buckets: [Date: (calls: Int, quota: Double)] = [:]
        for i in 0 ..< days {
            if let d = cal.date(byAdding: .day, value: i, to: first) { buckets[d] = (0, 0) }
        }
        for e in entries where e.date >= first {
            let key = cal.startOfDay(for: e.date)
            buckets[key, default: (0, 0)].calls += 1
            buckets[key, default: (0, 0)].quota += e.quota
        }
        return buckets.keys.sorted().map { (date: $0, calls: buckets[$0]!.calls, quota: buckets[$0]!.quota) }
    }
}

private extension Data {
    /// JSONL 行在写入时就是原始 UTF-8 JSON，这里保持原样即可
    func base64DecodedOrSelf() -> Data { self }
}