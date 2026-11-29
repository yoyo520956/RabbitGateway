import SwiftUI
import WidgetKit

// ============================================================================
// 兔子网关 · 桌面 / 锁屏小组件（WidgetKit，iOS 17）
//
// 为什么能跑在免费个人证书上：
//   - 小组件与主 App 同 target、同沙盒，直接读 UserDefaults.standard 的
//     gatewaywidget.snapshot.v1（见 WidgetSnapshot.swift），零权限；
//   - 不需要 App Groups、不需要 Widget Extension、不需要后台模式、不需要 Push。
//
// 尺寸分工：
//   小        = 网关运行状态与渠道在线数
//   中        = 今日请求 / 失败与延迟
//   中(锁屏)  = accessoryCircular / accessoryRectangular（可选开启）
//   大        = 最近日志摘要与 令牌余量
//
// 刷新策略：主 App 每次写快照即 reloadTimelines；15 分钟兜底自动刷新；
// 读不到快照时显示空态，绝不白屏或崩溃。
// ============================================================================

// MARK: - 组件标识

/// 小组件的稳定标识（kind）：主 App 刷新时间线与 WidgetKit 配置都用它。
/// 单独命名（不与 Widget 结构体同名），避免同模块内标识符冲突。
enum GatewayWidgetIdentity {
    /// WidgetKit kind / TimelineProvider 的标识
    static let widgetKind = "GatewayWidget"

    /// 展示名（WidgetKit Gallery）
    static let displayName = "兔子网关"

    /// 一句话描述
    static let summary = "网关运行状态、今日调用与最近日志摘要"
}

// MARK: - 时间线条目

/// 一条时间线：某个时间点上的网关快照（nil = 空态）
struct GatewayWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: GatewayWidgetSnapshot?

    /// 空态条目（小组件刚装好 / 主 App 还没写过数据）
    static let empty = GatewayWidgetEntry(date: Date(), snapshot: nil)

    /// 占位条目（Gallery / 预览）
    static let placeholder = GatewayWidgetEntry(date: Date(), snapshot: GatewayWidgetSnapshot.placeholder)
}

// MARK: - TimelineProvider

/// 时间线提供者：读取共享快照，15 分钟兜底刷新（状态变化由主 App 主动触发）。
struct GatewayTimelineProvider: TimelineProvider {

    /// 兜底刷新间隔（分钟）
    static let refreshIntervalMinutes = 15

    func placeholder(in context: Context) -> GatewayWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (GatewayWidgetEntry) -> Void) {
        completion(
            GatewayWidgetEntry(
                date: Date(),
                snapshot: context.isPreview ? GatewayWidgetSnapshot.placeholder : GatewayWidgetSnapshot.load()
            )
        )
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GatewayWidgetEntry>) -> Void) {
        let entry = GatewayWidgetEntry(date: Date(), snapshot: GatewayWidgetSnapshot.load())
        // 15 分钟后兜底刷新一次；主 App 写快照时会立刻 reloadTimelines，
        // 所以真实场景是「状态变化即时刷新」，这里的 after 只是防呆。
        let next = Calendar.current.date(
            byAdding: .minute,
            value: Self.refreshIntervalMinutes,
            to: Date()
        ) ?? Date().addingTimeInterval(TimeInterval(Self.refreshIntervalMinutes * 60))
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - 小组件定义

/// 兔子网关小组件。WidgetBundle 里不写 @main：主 App target 已经有
/// @main 的 RabbitGatewayApp，同一个模块只能有一个入口。
struct GatewayWidget: Widget {

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GatewayWidgetIdentity.widgetKind, provider: GatewayTimelineProvider()) { entry in
            GatewayWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(GatewayWidgetIdentity.displayName)
        .description(GatewayWidgetIdentity.summary)
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryCircular,
            .accessoryRectangular
        ])
    }
}

// MARK: - 说明：为什么不写 WidgetBundle
//
// 主 App target 已经有 @main 的 RabbitGatewayApp，同一模块只能有一个入口，
// 因此这里不加 @main 的 GatewayWidgetBundle。将来若把小组件拆成独立
// Widget Extension，在那个新 target 里写：
//     @main struct GatewayWidgetBundle: WidgetBundle { var body: some Widget { GatewayWidget() } }

// MARK: - 条目视图（按尺寸分发）

struct GatewayWidgetEntryView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetFamily) private var family

    var entry: GatewayWidgetEntry

    /// 锁屏附件类尺寸（不需要 containerBackground）
    private var isAccessoryFamily: Bool {
        family == .accessoryCircular || family == .accessoryRectangular
    }

    var body: some View {
        Group {
            if isAccessoryFamily {
                content
            } else {
                content
                    .containerBackground(for: .widget) {
                        widgetBackground
                    }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall:
            GatewaySmallView(snapshot: entry.snapshot)
        case .systemMedium:
            GatewayMediumView(snapshot: entry.snapshot)
        case .systemLarge:
            GatewayLargeView(snapshot: entry.snapshot)
        case .accessoryCircular:
            GatewayCircularView(snapshot: entry.snapshot)
        case .accessoryRectangular:
            GatewayRectangularView(snapshot: entry.snapshot)
        default:
            GatewaySmallView(snapshot: entry.snapshot)
        }
    }

    /// 小组件背景：深空渐变（浅色模式下换成近白淡彩，保证两种模式都好看）
    private var widgetBackground: some View {
        let stops: [Color] = scheme == .dark
            ? [Theme.bgTop, Theme.bgBottom]
            : [Color(hex: 0xF6F8FF), Color(hex: 0xE7ECFA)]
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - 小尺寸：网关运行状态 + 渠道在线数

private struct GatewaySmallView: View {
    var snapshot: GatewayWidgetSnapshot?

    var body: some View {
        if let snapshot {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "hare.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.brandBlue)
                    Text("兔子网关")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: snapshot.isRunning ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(snapshot.isRunning ? Theme.success : Theme.warning)
                    Text(snapshot.runningText)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                HStack(spacing: 5) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brandBlue)
                    Text("渠道 \(snapshot.channelText) 在线")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if snapshot.channelsCooling > 0 {
                    Text("\(snapshot.channelsCooling) 个冷却中")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.warning)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            GatewayEmptyView()
        }
    }
}

// MARK: - 中尺寸：今日请求 / 失败 / 延迟

private struct GatewayMediumView: View {
    var snapshot: GatewayWidgetSnapshot?

    var body: some View {
        if let snapshot {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetMetric(
                        title: "今日请求",
                        value: "\(snapshot.todayRequests)",
                        symbol: "paperplane.fill",
                        tint: Theme.brandBlue
                    )
                    WidgetMetric(
                        title: "失败",
                        value: "\(snapshot.todayFailures)",
                        symbol: "xmark.circle.fill",
                        tint: Theme.danger
                    )
                    WidgetMetric(
                        title: "成功率",
                        value: snapshot.successRateText(),
                        symbol: "chart.pie.fill",
                        tint: Theme.success
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()
                    .overlay(Color.white.opacity(0.18))

                VStack(alignment: .leading, spacing: 8) {
                    WidgetMetric(
                        title: "平均延迟",
                        value: "\(snapshot.avgLatencyMs) ms",
                        symbol: "timer",
                        tint: Theme.brandCyan
                    )
                    WidgetMetric(
                        title: "上下文 token",
                        value: GatewayWidgetSnapshot.tokenText(snapshot.todayPromptTokens + snapshot.todayCompletionTokens),
                        symbol: "text.insert",
                        tint: Theme.brandPurple
                    )
                    WidgetMetric(
                        title: "运行时长",
                        value: GatewayWidgetSnapshot.durationText(snapshot.uptimeSeconds),
                        symbol: "clock.fill",
                        tint: Theme.brandMint
                    )
                    Text(snapshot.freshnessText)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(4)
        } else {
            GatewayEmptyView()
        }
    }
}

// MARK: - 大尺寸：最近日志摘要 + 令牌余量

private struct GatewayLargeView: View {
    var snapshot: GatewayWidgetSnapshot?

    var body: some View {
        if let snapshot {
            VStack(alignment: .leading, spacing: 10) {
                // 顶部：运行状态 + 令牌余量
                HStack(spacing: 8) {
                    Image(systemName: "hare.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.brandBlue)
                    Text(snapshot.runningText)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "key.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brandMint)
                    Text("令牌余量 \(GatewayWidgetSnapshot.quotaText(snapshot.tokenRemainTotal))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                // 中部：今日汇总
                HStack(spacing: 8) {
                    WidgetMetric(
                        title: "今日请求",
                        value: "\(snapshot.todayRequests)",
                        symbol: "paperplane.fill",
                        tint: Theme.brandBlue
                    )
                    WidgetMetric(
                        title: "失败",
                        value: "\(snapshot.todayFailures)",
                        symbol: "xmark.circle.fill",
                        tint: Theme.danger
                    )
                    WidgetMetric(
                        title: "平均延迟",
                        value: "\(snapshot.avgLatencyMs) ms",
                        symbol: "timer",
                        tint: Theme.brandCyan
                    )
                    WidgetMetric(
                        title: "冷却中",
                        value: "\(snapshot.channelsCooling)",
                        symbol: "pause.circle.fill",
                        tint: Theme.warning
                    )
                }

                Divider()
                    .overlay(Color.white.opacity(0.18))

                // 底部：最近日志摘要
                if snapshot.recentLogs.isEmpty {
                    Text("今天还没有调用记录")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(snapshot.recentLogs) { log in
                            HStack(spacing: 6) {
                                Image(systemName: log.isFailure ? "xmark.circle.fill" : "checkmark.circle.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(log.isFailure ? Theme.danger : Theme.success)
                                    .frame(width: 12)
                                Text(log.model)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text("· \(log.channelName)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer(minLength: 4)
                                Text(log.latencyText)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 0)

                Text(snapshot.freshnessText)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            GatewayEmptyView()
        }
    }
}

// MARK: - 锁屏附件（可选）

/// 锁屏圆形：渠道在线比例的仪表盘
private struct GatewayCircularView: View {
    var snapshot: GatewayWidgetSnapshot?

    var body: some View {
        if let snapshot, snapshot.channelsTotal > 0 {
            let progress = min(1, Double(snapshot.channelsEnabled) / Double(snapshot.channelsTotal))
            Gauge(value: progress) {
                Image(systemName: "server.rack")
            } currentValueLabel: {
                Text("\(snapshot.channelsEnabled)/\(snapshot.channelsTotal)")
            }
            .gaugeStyle(.accessoryCircular)
        } else if let snapshot {
            Gauge(value: 1.0) {
                Image(systemName: "hare.fill")
            } currentValueLabel: {
                Text("\(snapshot.todayRequests)")
            }
            .gaugeStyle(.accessoryCircular)
        } else {
            Image(systemName: "hare.fill")
        }
    }
}

/// 锁屏矩形：状态 + 今日请求 / 失败
private struct GatewayRectangularView: View {
    var snapshot: GatewayWidgetSnapshot?

    var body: some View {
        if let snapshot {
            VStack(alignment: .leading, spacing: 2) {
                Text("兔子网关 · \(snapshot.runningText)")
                    .font(.headline)
                    .lineLimit(1)
                Text("今日 \(snapshot.todayRequests) 次 · 失败 \(snapshot.todayFailures) 次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("成功率 \(snapshot.successRateText()) · \(snapshot.avgLatencyMs) ms")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("兔子网关")
                    .font(.headline)
                Text("暂无数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 共用组件（空态 / 指标块）

/// 小组件空态：主 App 还没写过快照时显示
struct GatewayEmptyView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("暂无数据")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("打开兔子网关后自动更新")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 标题 + 数值的小指标块（中 / 大尺寸复用）
struct WidgetMetric: View {
    var title: String
    var value: String
    var symbol: String
    var tint: Color = Theme.brandBlue

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 预览

// #Preview(as:) 只接受单个 WidgetFamily，不能传数组；
// 想预览多种尺寸就写多个 #Preview。
#Preview(as: .systemMedium) {
    GatewayWidget()
} timeline: {
    GatewayWidgetEntry.placeholder
    GatewayWidgetEntry.empty
}

#Preview(as: .accessoryCircular) {
    GatewayWidget()
} timeline: {
    GatewayWidgetEntry.placeholder
    GatewayWidgetEntry.empty
}