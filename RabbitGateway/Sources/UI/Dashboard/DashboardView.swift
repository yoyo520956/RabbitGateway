import SwiftUI
import Charts

/// 仪表盘：one-api 首页数据统计的本地版
/// 余额 / 渠道 / 令牌 / 模型 / 今日调用 / 近 7 日曲线 / 最近日志。
struct DashboardView: View {
    @Environment(DataStore.self) private var store

    private var stats: DashboardStats { store.stats() }
    private var settings: Settings { store.data.settings }

    private struct DayPoint: Identifiable {
        let date: Date
        let calls: Int
        let quota: Double
        var id: Date { date }
    }

    private var dayPoints: [DayPoint] {
        stats.calls7d.map { DayPoint(date: $0.date, calls: $0.calls, quota: $0.quota) }
    }

    /// 趋势图指标（one-api 数据看板：调用量 / 每分钟请求峰值 / 每分钟 Token 量）
    private enum TrendMetric: String, CaseIterable, Identifiable {
        case calls = "调用量", rpm = "每分钟请求峰值", tpm = "每分钟 Token 量"
        var id: String { rawValue }
        var tint: Color {
            switch self {
            case .calls: return Theme.brandCyan
            case .rpm: return Theme.warning
            case .tpm: return Theme.brandPink
            }
        }
    }

    @State private var trendMetric: TrendMetric = .calls

    /// 近 7 日趋势序列：按「当日每分钟峰值」统计 RPM / 每分钟 Token 量，调用量按当日总数
    private var trendPoints: [DayPoint] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        guard let first = cal.date(byAdding: .day, value: -6, to: startOfToday) else { return [] }
        var points: [DayPoint] = []
        for i in 0 ..< 7 {
            guard let day = cal.date(byAdding: .day, value: i, to: first) else { continue }
            let next = cal.date(byAdding: .day, value: i + 1, to: first) ?? day
            if trendMetric == .calls {
                let count = store.logStore.entries.filter { $0.date >= day && $0.date < next }.count
                points.append(DayPoint(date: day, calls: count, quota: 0))
            } else {
                var buckets: [Int: Int] = [:]
                for e in store.logStore.entries where e.date >= day && e.date < next {
                    let minute = cal.component(.hour, from: e.date) * 60 + cal.component(.minute, from: e.date)
                    buckets[minute, default: 0] += trendMetric == .tpm ? e.totalTokens : 1
                }
                points.append(DayPoint(date: day, calls: buckets.values.max() ?? 0, quota: 0))
            }
        }
        return points
    }

    /// 渠道消耗前 5 名（额度）
    private var channelTop: [(name: String, quota: Double)] {
        var dict: [String: Double] = [:]
        for e in store.logStore.entries { dict[e.channelName, default: 0] += e.quota }
        return dict
            .map { (name: $0.key, quota: $0.value) }
            .sorted { $0.quota > $1.quota }
            .prefix(5)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                DashboardHeroHeader(title: settings.gatewayName, subtitle: "iPhone 本地 AI 网关 · one-api 功能移植")

                // 本次运行时长（每次启动清零，不叠加）
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: Theme.Space.sm) {
                        ZStack {
                            Circle()
                                .fill(Theme.success.opacity(0.18))
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(Theme.success)
                        }
                        .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("本次正常运行 \(UptimeClock.nowText())")
                                .font(Theme.display(.subheadline, weight: .medium))
                                .monospacedDigit()
                            Text("每次启动清零 · 不叠加")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Theme.Space.sm)
                    .glassRow(cornerRadius: Theme.Radius.chip)
                }

                // 余额
                GlassCard(padding: Theme.Space.lg) {
                    VStack(alignment: .leading, spacing: Theme.Space.md) {
                        SectionHeader(title: "本地账户余额", systemImage: "dollarsign.circle.fill", color: Theme.success)
                        Text(Theme.formatQuota(store.data.account.remainQuota, inUSD: settings.quotaInUSD))
                            .font(Theme.display(.largeTitle, weight: .bold))
                            .minimumScaleFactor(0.6)
                        HStack(spacing: Theme.Space.lg) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("总额度")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                                Text(Theme.formatQuota(store.data.account.quota, inUSD: settings.quotaInUSD))
                                    .font(Theme.display(.subheadline, weight: .semibold))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("已用")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                                Text(Theme.formatQuota(store.data.account.usedQuota, inUSD: settings.quotaInUSD))
                                    .font(Theme.display(.subheadline, weight: .semibold))
                            }
                            Spacer()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("今日消耗")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                                Text(Theme.formatQuota(stats.todayQuota, inUSD: settings.quotaInUSD))
                                    .font(Theme.display(.subheadline, weight: .semibold))
                                    .foregroundStyle(stats.todayQuota > 0 ? Theme.danger : Theme.success)
                            }
                        }
                    }
                }

                // 统计磁贴
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.sm), GridItem(.flexible(), spacing: Theme.Space.sm)], spacing: Theme.Space.sm) {
                    StatTile(title: "启用渠道", value: "\(stats.channelsEnabled)/\(stats.channelsTotal)", systemImage: "server.rack", tint: Theme.brandBlue)
                    StatTile(title: "可用令牌", value: "\(stats.tokensUsable)/\(stats.tokensTotal)", systemImage: "key.fill", tint: Theme.brandPurple)
                    StatTile(title: "可用模型", value: "\(stats.modelsCount)", systemImage: "cpu", tint: Theme.brandCyan)
                    StatTile(title: "今日请求", value: "\(stats.todayCalls)", systemImage: "bolt.fill", tint: Theme.warning)
                    StatTile(title: "今日 Token", value: "\(stats.todayTokens)", systemImage: "text.append", tint: Theme.info)
                    StatTile(title: "7 日成功率", value: String(format: "%.1f%%", stats.successRate7d * 100), systemImage: "checkmark.seal.fill", tint: Theme.success)
                }

                // 近 7 日趋势（调用量 / 每分钟请求峰值 / 每分钟 Token 量 切换）
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(title: "近 7 日趋势", systemImage: "chart.xyaxis.line", color: trendMetric.tint)
                        Picker("指标", selection: $trendMetric) {
                            ForEach(TrendMetric.allCases) { metric in
                                Text(metric.rawValue).tag(metric)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: trendMetric) { _, _ in SoundCenter.shared.select() }
                        if trendPoints.contains(where: { $0.calls > 0 }) {
                            Chart(trendPoints) { point in
                                AreaMark(
                                    x: .value("日期", point.date, unit: .day),
                                    y: .value(trendMetric.rawValue, point.calls)
                                )
                                .foregroundStyle(
                                    LinearGradient(colors: [trendMetric.tint.opacity(0.35), trendMetric.tint.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                                )
                                .interpolationMethod(.catmullRom)
                                LineMark(
                                    x: .value("日期", point.date, unit: .day),
                                    y: .value(trendMetric.rawValue, point.calls)
                                )
                                .foregroundStyle(trendMetric.tint)
                                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                .interpolationMethod(.catmullRom)
                            }
                            .frame(height: 170)
                            .chartXAxis {
                                AxisMarks(values: .stride(by: .day)) { _ in
                                    AxisValueLabel(format: .dateTime.day())
                                        .font(Theme.display(.caption2))
                                }
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading) { _ in
                                    AxisValueLabel()
                                        .font(Theme.display(.caption2))
                                }
                            }
                            Text(trendMetric == .calls ? "按当日请求总数" : "按当日每分钟峰值统计")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.tertiary)
                        } else {
                            Text("还没有调用记录，去「渠道」或「调试」发出第一笔请求。")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, Theme.Space.xl)
                        }
                    }
                }

                // 渠道消耗前 5 名
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(title: "渠道消耗前 5 名", systemImage: "chart.bar.fill", color: Theme.brandPink)
                        if channelTop.isEmpty {
                            Text("暂无消耗数据。")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, Theme.Space.lg)
                        } else {
                            Chart(channelTop, id: \.name) { item in
                                BarMark(
                                    x: .value("额度", item.quota),
                                    y: .value("渠道", item.name)
                                )
                                .foregroundStyle(Theme.brandGradient)
                                .cornerRadius(4)
                            }
                            .chartXAxis {
                                AxisMarks { _ in
                                    AxisValueLabel()
                                        .font(Theme.display(.caption2))
                                }
                            }
                            .frame(height: 26 * CGFloat(channelTop.count) + 20)
                        }
                    }
                }

                // 渠道健康
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(title: "渠道健康", systemImage: "waveform.path.ecg", color: Theme.warning)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let now = context.date
                            let cooling = store.data.channels
                                .filter { ($0.cooldownUntil ?? .distantPast) > now }
                                .sorted { ($0.cooldownUntil ?? .distantPast) < ($1.cooldownUntil ?? .distantPast) }
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                HStack(spacing: Theme.Space.lg) {
                                    Label("\(stats.channelsEnabled) 启用", systemImage: "checkmark.circle.fill")
                                        .font(Theme.display(.caption))
                                        .foregroundStyle(Theme.success)
                                    Label("\(stats.channelsDisabledByFailure) 自动禁用", systemImage: "xmark.circle.fill")
                                        .font(Theme.display(.caption))
                                        .foregroundStyle(Theme.danger)
                                    if !cooling.isEmpty {
                                        Label("\(cooling.count) 冷却中", systemImage: "timer")
                                            .font(Theme.display(.caption))
                                            .foregroundStyle(Theme.warning)
                                    }
                                }
                                ForEach(cooling.prefix(3), id: \.id) { channel in
                                    HStack(spacing: Theme.Space.xs) {
                                        Image(systemName: "timer")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.warning)
                                        Text(channel.name.isEmpty ? channel.vendor.rawValue : channel.name)
                                            .font(Theme.display(.caption2))
                                            .lineLimit(1)
                                        Spacer(minLength: Theme.Space.xs)
                                        Text(cooldownText(channel.cooldownUntil, now: now))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(Theme.warning)
                                        Text(channel.lastFailureReason ?? "")
                                            .font(Theme.display(.caption2))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                        if stats.channelsTotal == 0 {
                            Text("尚未添加任何渠道。one-api 的第一步就是「添加你的 API Key」，支持 OpenAI / DeepSeek / 智谱 / 通义 / 豆包 / Ollama 等 20+ 厂商。")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 快捷入口
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.md) {
                        SectionHeader(title: "快捷入口", systemImage: "square.grid.2x2.fill", color: Theme.brandPurple)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.sm), GridItem(.flexible(), spacing: Theme.Space.sm)], spacing: Theme.Space.sm) {
                            quickLink(title: "额度明细", symbol: "dollarsign.arrow.circlepath", tint: Theme.success) { QuotaView() }
                            quickLink(title: "模型管理", symbol: "cpu", tint: Theme.brandCyan) { ModelsView() }
                            quickLink(title: "模型广场", symbol: "square.grid.3x3.square", tint: Theme.brandPink) { ModelSquareView() }
                            quickLink(title: "调试", symbol: "paperplane.fill", tint: Theme.warning) { RelayTesterView() }
                            quickLink(title: "添加渠道", symbol: "plus.circle", tint: Theme.brandBlue) { ChannelEditorView(channel: Channel()) }
                            quickLink(title: "批量导入", symbol: "rectangle.stack.badge.plus", tint: Theme.brandMint) { ChannelBatchImportSheet() }
                        }
                    }
                }

                // 最近日志
                GlassCard {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(title: "最近调用", systemImage: "clock.arrow.circlepath", color: Theme.info)
                        if store.logStore.entries.isEmpty {
                            Text("暂无日志。")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(store.logStore.entries.prefix(3)) { entry in
                                HStack(spacing: Theme.Space.sm) {
                                    Circle()
                                        .fill(entry.status < 400 ? Theme.success : Theme.danger)
                                        .frame(width: 7, height: 7)
                                    Text(entry.model)
                                        .font(Theme.display(.caption, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(entry.channelName)
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text(entry.date, style: .time)
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                // 公告
                GlassCard(tint: Theme.brandPurple) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        SectionHeader(title: "公告", systemImage: "megaphone.fill", color: Theme.brandPink)
                        Text(settings.announcement)
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                    }
                }

                Text("RabbitGateway 1.0 (1) · iOS 17+ · 参考 one-api (MIT) 移植")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, Theme.Space.sm)
            }
            .padding(Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            // 本地数据实时更新：下拉刷新给一个原生手势确认（触觉 + 重算）
            SoundCenter.shared.tap()
            store.stats()
        }
        .navigationTitle(settings.gatewayName)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// 冷却倒计时文本（mm:ss）
private func cooldownText(_ until: Date?, now: Date) -> String {
    guard let until else { return "" }
    let seconds = max(0, Int(until.timeIntervalSince(now)))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

/// 快捷入口磁贴（仪表盘 → 各功能页）
private func quickLink<Destination: View>(title: String, symbol: String, tint: Color, @ViewBuilder destination: () -> Destination) -> some View {
    NavigationLink {
        destination()
    } label: {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(Theme.display(.caption, weight: .medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
    }
}

/// 页面头部：兔子标识 + 标题（仪表盘 / 占位页共用）
struct DashboardHeroHeader: View {
    var title: String
    var subtitle: String

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            MascotMark(size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(.title2, weight: .bold))
                Text(subtitle)
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

#Preview {
    NavigationStack {
        DashboardView()
            .environment(DataStore())
    }
}