import SwiftUI
import UniformTypeIdentifiers

/// 日志页 —— one-api「日志管理」的 iPhone 本地移植。
/// 顶部统计（当前筛选命中条数 / 总消耗额度 / 成功率 / 今日条数）、关键字 + 渠道 + 模型筛选、
/// 仅看失败、时间范围、每页 50 条的分页列表、详情 Sheet、一键清空，
/// 以及本迭代新增的两项能力（对齐 one-api）：
///   - 日志导出：把「当前筛选结果」（不含分页截断，最多 2000 条）写成 CSV / JSON，
///     经系统 ShareLink 调起分享面板；
///   - 日志清理：「数据保留」分区按保留天数（7 / 30 / 90 天 / 不自动清理）在 App 启动时
///     自动清理旧日志，也可「立即清理」。
///
/// 调用痕迹（重试过程可视化）：
///   - 列表行：attempts.count > 1 时显示橙色「切换 N 次」小徽章（N = attempts.count - 1），
///     提示这次请求发生过自动换 Key / 换渠道的重试；
///   - 详情 Sheet：新增「调用痕迹」区，按 attempts 顺序逐次渲染
///     （序号 / 渠道 / 厂商 / Key 后四位 / 状态码 / 失败类型标签 / 耗时 / 信息），
///     attempts 为空（旧日志）时整区自动隐藏，保持兼容。
/// 数据全部来自本机 LogStore（沙盒 JSONL），无服务器、无登录。
struct LogsView: View {
    @Environment(DataStore.self) private var store

    private static let pageSize = 50
    private static let topID = "logsTop"

    // MARK: 筛选状态

    @State private var keyword = ""
    @State private var channelName: String?
    @State private var model: String?
    @State private var onlyErrors = false
    @State private var timeRange: TimeRange = .all

    // MARK: 列表 / 交互状态

    @State private var rows: [LogEntry] = []
    @State private var page = 0
    @State private var exhausted = false
    @State private var selected: LogEntry?
    @State private var showClearConfirm = false
    @State private var showPruneConfirm = false
    @State private var didInitialLoad = false
    @State private var retention: RetentionOption = .days30

    /// 时间范围 → LogStore.Filter.since
    private enum TimeRange: String, CaseIterable, Identifiable {
        case all = "全部"
        case today = "今天"
        case week = "近 7 天"

        var id: String { rawValue }

        var since: Date? {
            switch self {
            case .all: return nil
            case .today: return Calendar.current.startOfDay(for: Date())
            case .week: return Calendar.current.date(byAdding: .day, value: -7, to: Date())
            }
        }
    }

    /// 日志保留天数（one-api 的日志清理）：0 = 不自动清理
    private enum RetentionOption: Int, CaseIterable, Identifiable {
        case days7 = 7
        case days30 = 30
        case days90 = 90
        case never = 0

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .days7: return "7 天"
            case .days30: return "30 天"
            case .days90: return "90 天"
            case .never: return "不清理"
            }
        }
    }

    // MARK: 数据派生

    private var quotaInUSD: Bool { store.data.settings.quotaInUSD }

    private var trimmedKeyword: String { keyword.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filter: LogStore.Filter {
        var f = LogStore.Filter()
        f.channelName = channelName
        f.model = model
        f.keyword = trimmedKeyword.isEmpty ? nil : trimmedKeyword
        f.onlyErrors = onlyErrors
        f.since = timeRange.since
        return f
    }

    /// 当前筛选命中全部条目（entries 上限 2000，limit 给足即可）
    private var allFiltered: [LogEntry] {
        store.logStore.query(filter, limit: 2000, offset: 0)
    }

    private struct Stats {
        var count = 0
        var quota: Double = 0
        var success: Double = 0
        var today = 0
    }

    private var stats: Stats {
        let list = allFiltered
        var s = Stats()
        s.count = list.count
        s.quota = list.reduce(0) { $0 + $1.quota }
        let ok = list.filter { $0.status < 400 }.count
        s.success = list.isEmpty ? 0 : Double(ok) / Double(list.count)
        let todayStart = Calendar.current.startOfDay(for: Date())
        s.today = list.filter { $0.date >= todayStart }.count
        return s
    }

    private var channelOptions: [String] {
        Array(Set(store.data.channels.map(\.name))).filter { !$0.isEmpty }.sorted()
    }

    private var modelOptions: [String] {
        Array(Set(store.logStore.entries.map(\.model))).filter { !$0.isEmpty }.sorted()
    }

    private var hasActiveFilter: Bool {
        !trimmedKeyword.isEmpty || channelName != nil || model != nil || onlyErrors || timeRange != .all
    }

    /// 保留天数文案（0 = 不自动清理）
    private var retentionSummary: String {
        let days = store.data.settings.logRetentionDays
        return days == 0 ? "不自动清理" : "保留 \(days) 天"
    }

    /// 按当前保留天数即将被清理的旧日志条数（0 = 不自动清理时为 0）
    private var prunableCount: Int {
        let days = store.data.settings.logRetentionDays
        guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return 0 }
        return store.logStore.entries.filter { $0.date < cutoff }.count
    }

    // MARK: 分页（每页 50 条，滚到底部加载更多）

    private func reload() {
        page = 0
        exhausted = false
        rows.removeAll()
        loadMore()
    }

    private func loadMore() {
        guard !exhausted else { return }
        let batch = store.logStore.query(filter, limit: Self.pageSize, offset: page * Self.pageSize)
        if batch.isEmpty {
            exhausted = true
            return
        }
        rows.append(contentsOf: batch)
        page += 1
        if batch.count < Self.pageSize { exhausted = true }
    }

    private func resetFilters() {
        keyword = ""
        channelName = nil
        model = nil
        onlyErrors = false
        timeRange = .all
    }

    // MARK: 设置写入通道

    /// 统一写设置：DataStore.data 是 private(set)，本文件不改动 DataStore.swift，
    /// 因此以「全量快照 → 改 settings → JSON → importData」完成持久化（与设置页同款）；
    /// JSONEncoder 与 importData 内 JSONDecoder 的日期策略一致，数据无损往返。
    private func setSettings(_ mutate: (inout Settings) -> Void) {
        var snapshot = store.data
        mutate(&snapshot.settings)
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }
        try? store.importData(payload)
        store.save()
    }

    private func syncRetention() {
        retention = RetentionOption(rawValue: store.data.settings.logRetentionDays) ?? .days30
    }

    // MARK: 导出（CSV / JSON，对齐 one-api 的日志导出）

    private static let iso8601Formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// 当前筛选结果 → CSV：one-api 风格表头 + RFC4180 转义（逗号 / 引号 / 换行）
    private func renderCSV(_ entries: [LogEntry]) -> Data {
        let header = [
            "日期", "渠道", "厂商", "令牌", "模型", "分组", "流式",
            "提示 Tokens", "补全 Tokens", "缓存 Tokens", "总计 Tokens",
            "额度", "耗时 ms", "状态", "错误"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        for e in entries {
            let fields = [
                Self.iso8601Formatter.string(from: e.date),
                e.channelName,
                e.vendor ?? "",
                e.tokenName,
                e.model,
                e.group,
                e.stream ? "是" : "否",
                String(e.promptTokens),
                String(e.completionTokens),
                String(e.cachedTokens),
                String(e.totalTokens),
                Self.csvNumber(e.quota),
                String(e.latencyMs),
                String(e.status),
                e.error ?? ""
            ]
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        // RFC4180 行尾用 CRLF，结尾补一个换行，表格软件识别更稳
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    /// 当前筛选结果 → JSON（prettyPrinted + sortedKeys，日期 ISO8601）
    private func renderJSON(_ entries: [LogEntry]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(entries)) ?? Data()
    }

    /// RFC4180 转义：含逗号 / 引号 / 换行的字段用双引号包裹，内部引号翻倍
    private static func csvField(_ raw: String) -> String {
        guard raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") else {
            return raw
        }
        return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// CSV 数字：整数值不带小数点，小数保持 "." 分隔（不受当前地区格式影响）
    private static func csvNumber(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 { return String(Int(value)) }
        return String(value)
    }

    // MARK: 视图

    var body: some View {
        ScrollView {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    DashboardHeroHeader(title: "日志", subtitle: "one-api 日志 · 全部记录只保存在本机（最多 2000 条）")

                    statsGrid
                    retentionCard
                    filterCard
                    recordsSection
                }
                .padding(Theme.Space.lg)
                .id(Self.topID)
                .onChange(of: keyword) { _, _ in
                    reload()
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
                .onChange(of: channelName) { _, _ in
                    reload()
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
                .onChange(of: model) { _, _ in
                    reload()
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
                .onChange(of: onlyErrors) { _, _ in
                    reload()
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
                .onChange(of: timeRange) { _, _ in
                    reload()
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(Text(L10n.t("nav.logs")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                exportMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showClearConfirm = true
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .font(Theme.display(.caption, weight: .semibold))
                .tint(Theme.danger)
                .disabled(store.logStore.entries.isEmpty)
            }
        }
        .confirmationDialog("清空全部日志？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空 \(store.logStore.entries.count) 条日志", role: .destructive) {
                store.logStore.clear()
                reload()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("对应 one-api 的日志清理，仅删除本机记录，不可恢复。")
        }
        .confirmationDialog("按当前保留天数清理旧日志？", isPresented: $showPruneConfirm, titleVisibility: .visible) {
            Button("清理 \(store.data.settings.logRetentionDays) 天前的日志", role: .destructive) {
                let days = store.data.settings.logRetentionDays
                guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
                store.logStore.pruneOlderThan(cutoff)
                reload()
                SoundCenter.shared.warning()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("对应 one-api 的日志清理，立即生效，不可恢复。")
        }
        .sheet(item: $selected) { entry in
            LogDetailSheet(entry: entry, quotaInUSD: quotaInUSD)
        }
        .onAppear {
            if !didInitialLoad {
                didInitialLoad = true
                syncRetention()
                reload()
            }
        }
    }

    // MARK: 顶部统计卡

    private var statsGrid: some View {
        let s = stats
        return LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Theme.Space.sm),
                GridItem(.flexible(), spacing: Theme.Space.sm)
            ],
            spacing: Theme.Space.sm
        ) {
            StatTile(title: "命中条数", value: "\(s.count)", systemImage: "number", tint: Theme.brandBlue)
            StatTile(title: "总消耗额度", value: Theme.formatQuota(s.quota, inUSD: quotaInUSD), systemImage: "dollarsign.circle.fill", tint: Theme.brandPink)
            StatTile(title: "成功率", value: String(format: "%.1f%%", s.success * 100), systemImage: "checkmark.seal.fill", tint: Theme.success)
            StatTile(title: "今日条数", value: "\(s.today)", systemImage: "clock.fill", tint: Theme.warning)
        }
    }

    // MARK: 数据保留（one-api 的日志清理）

    /// 保留天数切换（7 / 30 / 90 天 / 不清理，0 = 不自动清理）+ 立即清理。
    private var retentionCard: some View {
        let days = store.data.settings.logRetentionDays
        let disabled = days == 0
        let pending = prunableCount
        return GlassCard(padding: Theme.Space.lg) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "数据保留", systemImage: "clock.arrow.circlepath", color: Theme.brandCyan) {
                    Text(retentionSummary)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Picker("保留天数", selection: $retention) {
                    ForEach(RetentionOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .font(Theme.display(.caption, weight: .medium))
                .onChange(of: retention) { _, newValue in
                    SoundCenter.shared.select()
                    setSettings { $0.logRetentionDays = newValue.rawValue }
                }

                HStack(spacing: Theme.Space.sm) {
                    Button {
                        showPruneConfirm = true
                    } label: {
                        Label("立即清理", systemImage: "eraser.fill")
                            .font(Theme.display(.caption, weight: .semibold))
                            .foregroundStyle(disabled ? .secondary : Theme.danger)
                            .padding(.horizontal, Theme.Space.md)
                            .padding(.vertical, Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)

                    Text(pending > 0
                         ? "预计清理 \(pending) 条 · 超过保留天数的日志在 App 启动时自动清理。"
                         : "超过保留天数的日志在 App 启动时自动清理。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: 导出菜单（系统 ShareLink）

    /// 把「当前筛选结果」（不含分页截断，最多 2000 条）交给系统分享面板：
    /// 无数据时禁用；导出确认（用户在分享面板里选定去向）后给一次成功触觉。
    private var exportMenu: some View {
        let entries = allFiltered
        return Menu {
            ShareLink(item: LogsCSVFile(data: Data(renderCSV(entries).utf8)), preview: SharePreview("导出日志 CSV")) {
                Label("导出 CSV", systemImage: "tablecells")
            }
            ShareLink(item: LogsJSONFile(data: Data(renderJSON(entries).utf8)), preview: SharePreview("导出日志 JSON")) {
                Label("导出 JSON", systemImage: "curlybraces")
            }
        } label: {
            Label("导出", systemImage: "square.and.arrow.up")
                .font(Theme.display(.caption, weight: .semibold))
        }
        .disabled(entries.isEmpty)
    }

    // MARK: 筛选区

    private var filterCard: some View {
        GlassCard(padding: Theme.Space.lg) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "筛选", systemImage: "line.3.horizontal.decrease.circle", color: Theme.brandCyan) {
                    if hasActiveFilter {
                        Button("重置") { resetFilters() }
                            .font(Theme.display(.caption, weight: .medium))
                            .foregroundStyle(Theme.brandCyan)
                            .buttonStyle(.plain)
                    }
                }

                // 关键字（匹配 渠道 / 模型 / 令牌 / 错误信息）
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("搜索模型 / 渠道 / 令牌 / 错误信息", text: $keyword)
                        .font(Theme.display(.subheadline))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                    if !keyword.isEmpty {
                        Button {
                            keyword = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.Space.sm)
                .glassRow(cornerRadius: Theme.Radius.chip)

                // 渠道 + 模型
                HStack(spacing: Theme.Space.sm) {
                    filterMenu(title: "渠道", systemImage: "server.rack", options: channelOptions, selection: $channelName)
                    filterMenu(title: "模型", systemImage: "cpu", options: modelOptions, selection: $model)
                }

                // 时间范围
                Picker("时间范围", selection: $timeRange) {
                    ForEach(TimeRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .font(Theme.display(.caption, weight: .medium))

                // 仅看失败
                Toggle("仅看失败（状态码 ≥ 400）", isOn: $onlyErrors)
                    .font(Theme.display(.subheadline, weight: .medium))
                    .tint(Theme.danger)
            }
        }
    }

    /// 玻璃质感下拉菜单（全部 + 去重选项）
    private func filterMenu(title: String, systemImage: String, options: [String], selection: Binding<String?>) -> some View {
        Menu {
            Button {
                selection.wrappedValue = nil
            } label: {
                if selection.wrappedValue == nil {
                    Label("全部\(title)", systemImage: "checkmark")
                } else {
                    Text("全部\(title)")
                }
            }
            ForEach(options, id: \.self) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    if selection.wrappedValue == option {
                        Label(option, systemImage: "checkmark")
                    } else {
                        Text(option)
                    }
                }
            }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandBlue)
                Text(selection.wrappedValue ?? "全部\(title)")
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.xs)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(Theme.display(.caption, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, Theme.Space.sm)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassRow(cornerRadius: Theme.Radius.chip)
        }
    }

    // MARK: 记录列表

    private var recordsSection: some View {
        let s = stats
        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            SectionHeader(title: "调用记录", systemImage: "list.bullet.rectangle.portrait.fill", color: Theme.info) {
                Text("共 \(s.count) 条")
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
            }

            if rows.isEmpty {
                if store.logStore.entries.isEmpty || didInitialLoad {
                    if store.logStore.entries.isEmpty {
                        EmptyStateView(
                            systemImage: "list.bullet.rectangle.portrait",
                            title: "暂无日志",
                            message: "去「调试」页发出第一笔请求，这里会记录模型、渠道、令牌、耗时与消耗额度。"
                        )
                    } else {
                        EmptyStateView(
                            systemImage: "magnifyingglass",
                            title: "暂无日志",
                            message: "换个关键字，或放宽渠道 / 模型 / 时间范围试试。",
                            action: { resetFilters() },
                            actionTitle: "重置筛选"
                        )
                    }
                } else {
                    HStack {
                        Spacer(minLength: 0)
                        ProgressView()
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Theme.Space.xl)
                }
            } else {
                LazyVStack(spacing: Theme.Space.sm) {
                    ForEach(rows) { logRow($0) }
                    if !exhausted {
                        HStack {
                            Spacer(minLength: 0)
                            ProgressView()
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, Theme.Space.md)
                        .onAppear { loadMore() }
                    }
                }
                Text("已加载 \(rows.count) / \(s.count) 条 · 每页 \(Self.pageSize) 条，滚到底部加载更多")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    /// 单行：状态圆点 / 模型 / 渠道 / 令牌 / 耗时 / token 用量 / 消耗额度 / 相对时间；
    /// 发生过重试（attempts.count > 1）时追加橙色「切换 N 次」徽章。
    private func logRow(_ entry: LogEntry) -> some View {
        let ok = entry.status < 400
        return HStack(spacing: Theme.Space.md) {
            Circle()
                .fill(ok ? Theme.success : Theme.danger)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.model.isEmpty ? "未知模型" : entry.model)
                    .font(Theme.display(.subheadline, weight: .semibold))
                    .lineLimit(1)
                Text("\(entry.channelName.isEmpty ? "未知渠道" : entry.channelName) · \(entry.tokenName.isEmpty ? "未命名令牌" : entry.tokenName)")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("\(entry.latencyMs) ms · \(entry.totalTokens) Tokens")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
                if entry.attempts.count > 1 {
                    switchBadge(times: entry.attempts.count - 1)
                }
            }

            Spacer(minLength: Theme.Space.xs)

            VStack(alignment: .trailing, spacing: 4) {
                Text(Theme.formatQuota(entry.quota, inUSD: quotaInUSD))
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(entry.quota > 0 ? .primary : .secondary)
                Text(relativeTime(entry.date))
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Space.md)
        .glassRow()
        .contentShape(Rectangle())
        .onTapGesture { selected = entry }
    }

    /// 「切换 N 次」橙色小徽章：这次请求发生过自动换 Key / 换渠道的重试。
    private func switchBadge(times: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 9, weight: .bold))
            Text("切换 \(times) 次")
                .font(Theme.display(.caption2, weight: .semibold))
        }
        .foregroundStyle(Theme.warning)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.warning.opacity(0.16)))
        .overlay(Capsule().stroke(Theme.warning.opacity(0.35), lineWidth: 1))
    }

    /// 相对时间（7 天内「x 分钟前」，更早显示 月-日 时:分）
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .full
        return f
    }()

    private func relativeTime(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if abs(days) >= 7 {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "MM-dd HH:mm"
            return f.string(from: date)
        }
        return Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - 详情 Sheet

/// 日志详情：one-api 日志行的全部字段 + 完整错误信息 + 「调用痕迹」重试过程。
struct LogDetailSheet: View {
    let entry: LogEntry
    let quotaInUSD: Bool

    @Environment(\.dismiss) private var dismiss

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private var ok: Bool { entry.status < 400 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // 概览卡
                    GlassCard(padding: Theme.Space.lg, tint: ok ? Theme.success : Theme.danger) {
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            SectionHeader(title: "调用概览", systemImage: "waveform.path.ecg", color: ok ? Theme.success : Theme.danger) {
                                StatusPill(text: "HTTP \(entry.status)", color: ok ? Theme.success : Theme.danger, filled: !ok)
                            }
                            row("状态", value: ok ? "成功" : "失败", valueColor: ok ? Theme.success : Theme.danger)
                            row("时间", value: Self.dateFormatter.string(from: entry.date))
                            row("模型", value: entry.model.isEmpty ? "—" : entry.model)
                            row("渠道", value: entry.channelName.isEmpty ? "—" : entry.channelName)
                            if let vendor = entry.vendor, !vendor.isEmpty {
                                row("厂商", value: vendor)
                            }
                            if let channelID = entry.channelID, !channelID.isEmpty {
                                row("渠道 ID", value: channelID)
                            }
                            row("令牌", value: entry.tokenName.isEmpty ? "—" : entry.tokenName)
                            row("分组", value: entry.group)
                            row("流式响应", value: entry.stream ? "是" : "否")
                            row("提示 Tokens", value: "\(entry.promptTokens)")
                            row("补全 Tokens", value: "\(entry.completionTokens)")
                            // 缓存命中（cachedTokens > 0 才有意义）
                            if entry.cachedTokens > 0 {
                                row("缓存命中", value: "\(entry.cachedTokens) Tokens", valueColor: Theme.brandCyan)
                            }
                            row("总计 Tokens", value: "\(entry.totalTokens)")
                            row("耗时", value: "\(entry.latencyMs) ms")
                            // 发生过自动切换时给出提示（旧日志无 attempts 时不显示）
                            if entry.attempts.count > 1 {
                                row("自动切换", value: "\(entry.attempts.count - 1) 次", valueColor: Theme.warning)
                            }
                            row(
                                "消耗额度",
                                value: Theme.formatQuota(entry.quota, inUSD: quotaInUSD),
                                valueColor: entry.quota > 0 ? Theme.danger : .primary
                            )
                        }
                    }

                    // 调用痕迹（自动换 Key / 换渠道的重试过程；旧日志无 attempts 时整区隐藏）
                    if !entry.attempts.isEmpty {
                        attemptsCard
                    }

                    // 完整错误信息
                    if let error = entry.error, !error.isEmpty {
                        GlassCard {
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                SectionHeader(title: "错误信息", systemImage: "exclamationmark.triangle.fill", color: Theme.danger)
                                ScrollView {
                                    Text(error)
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundStyle(Theme.danger)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                        .padding(Theme.Space.sm)
                                }
                                .frame(maxHeight: 200)
                                .glassRow(cornerRadius: Theme.Radius.control)
                            }
                        }
                    }
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("日志详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: 调用痕迹

    /// 「调用痕迹」区：attempts 为本次请求的全部尝试（含成功那次），按顺序逐行渲染。
    private var attemptsCard: some View {
        GlassCard(padding: Theme.Space.lg, tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "调用痕迹", systemImage: "arrow.triangle.branch", color: Theme.brandPurple) {
                    HStack(spacing: Theme.Space.xs) {
                        if entry.attempts.count > 1 {
                            TagChip(text: "切换 \(entry.attempts.count - 1) 次", color: Theme.warning)
                        }
                        TagChip(text: "\(entry.attempts.count) 次尝试", color: Theme.brandPurple)
                    }
                }

                Text("网关按顺序尝试：同一渠道内先换 Key，再到其他渠道重试；容量 / 网络类失败会让渠道暂时冷却。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    ForEach(entry.attempts.indices, id: \.self) { index in
                        attemptRow(entry.attempts[index], index: index)
                    }
                }
            }
        }
    }

    /// 单次尝试：序号 / 渠道 / 厂商 / Key 后四位 / 状态码 / 失败类型标签 / 耗时 / 信息。
    private func attemptRow(_ attempt: AttemptTrace, index: Int) -> some View {
        let accent: Color
        if let kind = attempt.kind {
            accent = failureColor(kind)
        } else {
            accent = Theme.success
        }
        return HStack(alignment: .top, spacing: Theme.Space.sm) {
            // 序号（第几次尝试）
            ZStack {
                Circle().fill(accent.opacity(0.18))
                Text("\(index + 1)")
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(accent)
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 4) {
                // 渠道 + 厂商 + Key 后四位（等宽）
                HStack(spacing: Theme.Space.xs) {
                    Text(attempt.channelName.isEmpty ? "未知渠道" : attempt.channelName)
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .lineLimit(1)
                    if !attempt.vendor.isEmpty {
                        Text(attempt.vendor)
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Theme.Space.xs)
                    Text(keySuffixLabel(attempt.keySuffix))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // 状态码（nil = 网络错误）+ 失败类型 / 成功 + 耗时
                HStack(spacing: Theme.Space.xs) {
                    Text(attempt.status.map { "HTTP \($0)" } ?? "网络错误")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    if let kind = attempt.kind {
                        StatusPill(text: kind.rawValue, color: failureColor(kind))
                        if kind.isRetriable {
                            TagChip(text: "触发冷却", color: Theme.brandCyan)
                        }
                    } else {
                        StatusPill(text: "成功", color: Theme.success, filled: true)
                    }
                    Spacer(minLength: Theme.Space.xs)
                    Text("\(attempt.latencyMs) ms")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                // 本次尝试的信息（次要色，最多两行）
                if !attempt.message.isEmpty {
                    Text(attempt.message)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    /// 失败类型 → 标签色：keyAuth 橙 / capacity 红 / network 蓝 / unknown 灰
    private func failureColor(_ kind: FailureKind) -> Color {
        switch kind {
        case .keyAuth: return Theme.warning
        case .capacity: return Theme.danger
        case .network: return Theme.info
        case .unknown: return Color(hex: 0x9CA3AF)
        }
    }

    /// Key 后四位脱敏展示（等宽）；无 Key（如 Ollama，契约以「—」表示）显示「无 Key」
    private func keySuffixLabel(_ suffix: String) -> String {
        suffix == "—" || suffix.isEmpty ? "无 Key" : "Key …\(suffix)"
    }

    private func row(_ title: String, value: String, valueColor: Color = .primary) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Text(title)
                .font(Theme.display(.subheadline))
                .foregroundStyle(.secondary)
            Spacer(minLength: Theme.Space.sm)
            Text(value)
                .font(Theme.display(.subheadline, weight: .medium))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 导出文件（系统 ShareLink）

/// 日志 CSV：当前筛选结果（最多 2000 条）的 RFC4180 文本。
private struct LogsCSVFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in
            // 用户在分享面板里选定去向 = 导出成功
            SoundCenter.shared.success()
            return file.data
        }
    }
}

/// 日志 JSON：当前筛选结果（最多 2000 条）的 prettyPrinted + sortedKeys 文本。
private struct LogsJSONFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            // 用户在分享面板里选定去向 = 导出成功
            SoundCenter.shared.success()
            return file.data
        }
    }
}

#Preview {
    NavigationStack {
        LogsView()
            .environment(DataStore())
    }
}