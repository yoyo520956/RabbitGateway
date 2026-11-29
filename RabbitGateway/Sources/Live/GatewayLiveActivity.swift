import Foundation
import SwiftUI
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

// ============================================================================
// 兔子网关 · 灵动岛（Live Activity）与锁屏实时活动
//
// 设计约束（免费个人开发者证书必须能跑）：
//   - 全部实现都在主 App target 内，不新建 App Extension / Widget Extension；
//   - 不用 App Groups、Push、后台模式：实时活动的数据完全走 ActivityKit
//     自带的 ContentState 传输，锁屏展示由系统负责，与沙盒 / 权限无关；
//   - iOS 16.2 以下（或活动被系统 / 用户关闭时）静默降级：不弹错、不崩、
//     只是没有灵动岛，App 内照常运行。
//
// 本文件负责「数据契约 + 文案构造 + 展示」：
//   GatewayActivityAttributes             → ActivityAttributes 契约
//   GatewayActivityAttributes.ContentState → compact / supplemental 中文文案
//   GatewayLiveActivityView               → 锁屏 + 灵动岛（DynamicIsland）视图
// 生命周期（request / update / end）在 LiveActivityController.swift。
// ============================================================================

// MARK: - 实时活动数据契约

/// 网关实时活动的静态属性 + 动态状态。
/// ActivityAttributes 要求 ContentState 为 Codable & Hashable。
struct GatewayActivityAttributes: ActivityAttributes, Sendable {

    /// 动态状态：本轮请求的生命周期里会被反复 update。
    public struct ContentState: Codable, Hashable, Sendable {

        /// 是否正在流式输出（打字机模式）
        var streaming: Bool = false

        /// 当前渠道名（未开始 / 已结束时给空串）
        var channelName: String = ""

        /// 当前模型
        var model: String = ""

        /// 网关本次运行时长（秒，取自 UptimeClock）
        var uptimeSeconds: Int = 0

        /// 本轮已重试次数（换 Key / 换渠道累计）
        var retries: Int = 0

        /// 上下文占用 token 数（prompt + completion）
        var contextTokens: Int = 0

        /// 失败计数（本轮累计失败次数）
        var failures: Int = 0

        /// 空闲态默认值
        static let idle = ContentState()

        /// 全字段构造（便于控制器一次性写入）
        init(
            streaming: Bool = false,
            channelName: String = "",
            model: String = "",
            uptimeSeconds: Int = 0,
            retries: Int = 0,
            contextTokens: Int = 0,
            failures: Int = 0
        ) {
            self.streaming = streaming
            self.channelName = channelName
            self.model = model
            self.uptimeSeconds = uptimeSeconds
            self.retries = retries
            self.contextTokens = contextTokens
            self.failures = failures
        }
    }

    /// 网关名称（创建时写入，之后不变，展示在锁屏顶部）
    var gatewayName: String = "兔子网关"
}

// MARK: - compact / supplemental 状态文案（简体中文）

extension GatewayActivityAttributes.ContentState {

    /// 网关标题（锁屏长按头部）
    var headerTitle: String { "兔子网关 · 实时状态" }

    /// 主状态：流式中 / 调用结束 / 运行中
    var headline: String {
        if streaming { return "流式输出中" }
        if failures > 0 { return "调用结束（有失败）" }
        return channelName.isEmpty ? "网关运行中" : "调用完成"
    }

    /// 渠道文案：没有渠道时给占位
    var channelText: String { channelName.isEmpty ? "尚未选择渠道" : channelName }

    /// 模型文案
    var modelText: String { model.isEmpty ? "未指定模型" : model }

    // MARK: compact（灵动岛两侧）

    /// compactLeading：短状态词
    var compactLeadingText: String { streaming ? "输出中" : "运行中" }

    /// compactLeading 的 SF Symbol（未启用灵动岛时 App 内也用这一个）
    var compactLeadingSymbol: String { streaming ? "dot.radiowaves.left.and.right" : "hare.fill" }

    /// compactTrailing：本次运行时长（倒计时风格）
    var compactTrailingText: String { GatewayWidgetSnapshot.clockText(uptimeSeconds) }

    /// compactTrailing 的 SF Symbol
    var compactTrailingSymbol: String { "clock.fill" }

    // MARK: supplemental（展开区 / 锁屏补充信息）

    /// 补充说明：本次调用累计信息
    var supplementalText: String {
        var parts: [String] = []
        parts.append("重试 \(retries) 次")
        parts.append("失败 \(failures) 次")
        parts.append("上下文 \(GatewayWidgetSnapshot.tokenText(contextTokens)) tokens")
        return parts.joined(separator: " · ")
    }

    /// 展开区主文案（大标题）
    var expandedTitle: String { headline }

    /// 展开区副标题
    var expandedSubtitle: String { "\(channelText) · \(modelText)" }

    /// 展开区底部一行：运行时长 + tokens
    var expandedFooterText: String {
        "运行 \(GatewayWidgetSnapshot.durationText(uptimeSeconds)) · 上下文 \(GatewayWidgetSnapshot.tokenText(contextTokens)) tokens"
    }

    /// minimal（最小形态）显示的内容：有重试 / 失败时给数字，否则留空走兔子标识
    var minimalText: String {
        if failures > 0 { return "!\(failures)" }
        if retries > 0 { return "×\(retries)" }
        return ""
    }

    /// minimal 用的 SF Symbol（text 为空时展示）
    var minimalSymbol: String {
        if failures > 0 { return "exclamationmark.triangle.fill" }
        if retries > 0 { return "arrow.triangle.2.circlepath" }
        return "hare.fill"
    }

    /// 锁屏整块内容的中文摘要
    var lockScreenSummary: String { "\(channelText) · \(modelText) · \(supplementalText)" }
}

// MARK: - 灵动岛语义色

/// 流式中 = 品牌蓝；有失败 = 警示；否则成功
enum GatewayIslandTint {
    static func color(for state: GatewayActivityAttributes.ContentState) -> Color {
        if state.failures > 0 { return Theme.warning }
        if state.streaming { return Theme.brandBlue }
        return Theme.success
    }
}

// MARK: - 锁屏 + 灵动岛视图

/// 锁屏实时活动与灵动岛展示。放在主 App target 内即可被 ActivityKit 发现，
/// 不需要单独的 Widget Extension。
///
/// 说明：两个闭包参数都不直接使用（锁屏文案从控制器的「非隔离快照」读，
/// 灵动岛只用 `context.state`），这样无论系统如何演进闭包参数类型都不会踩坑。
@available(iOS 16.2, *)
struct GatewayLiveActivityView: View {

    init() {}

    var body: some View {
        // 注意：ActivityConfiguration 有多个重载，用「跟踪闭包」写法会歧义，
        // 导致 Content 泛型推导失败（编译器报 “does not conform to View”）。
        // 因此这里显式写出 content: / dynamicIsland: 两个参数名。
        ActivityConfiguration(
            for: GatewayActivityAttributes.self,
            content: { _ in
                // 锁屏实时活动
                LockScreenActivityView()
            },
            dynamicIsland: { context in
                DynamicIsland {
                    // 展开态 · 左上
                    DynamicIslandExpandedRegion(.leading) {
                        GlassIslandBadge(
                            symbol: context.state.compactLeadingSymbol,
                            tint: GatewayIslandTint.color(for: context.state)
                        )
                    }
                    // 展开态 · 右上
                    DynamicIslandExpandedRegion(.trailing) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(context.state.compactTrailingText)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("上下文 \(GatewayWidgetSnapshot.tokenText(context.state.contextTokens))")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    // 展开态 · 中间
                    DynamicIslandExpandedRegion(.center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(context.state.expandedTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(context.state.expandedSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(context.state.expandedFooterText)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // 展开态 · 底部
                    DynamicIslandExpandedRegion(.bottom) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: Theme.Space.sm) {
                                IslandMetric(label: "重试", value: "\(context.state.retries)")
                                IslandMetric(label: "失败", value: "\(context.state.failures)")
                                IslandMetric(
                                    label: "上下文 tokens",
                                    value: GatewayWidgetSnapshot.tokenText(context.state.contextTokens)
                                )
                            }
                            Text("兔子网关 · 实时状态")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } compactLeading: {
                    // 紧凑左：短状态 + 符号
                    HStack(spacing: 4) {
                        Image(systemName: context.state.compactLeadingSymbol)
                            .font(.system(size: 12, weight: .semibold))
                        Text(context.state.compactLeadingText)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(GatewayIslandTint.color(for: context.state))
                } compactTrailing: {
                    // 紧凑右：本次运行时长
                    HStack(spacing: 4) {
                        Text(context.state.compactTrailingText)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(.secondary)
                } minimal: {
                    // 最小形态：默认兔子标识；有重试 / 失败时换成数字
                    if context.state.minimalText.isEmpty {
                        Image(systemName: context.state.minimalSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(GatewayIslandTint.color(for: context.state))
                    } else {
                        ZStack {
                            Circle().fill(GatewayIslandTint.color(for: context.state))
                            Text(context.state.minimalText)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .keylineTint(GatewayIslandTint.color(for: context.state))
            }
        )
    }
}

/// 锁屏实时活动的横向布局（状态 + 渠道 / 模型 + 累计指标）。
/// 只读控制器的「非隔离快照」，因此在 ActivityKit 的非主 actor 渲染上下文里也安全。
private struct LockScreenActivityView: View {
    var body: some View {
        let state = LiveActivityController.latestState
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "hare.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.brandBlue)
                Text("兔子网关")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text("实时")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.brandBlue.opacity(0.16)))
                    .foregroundStyle(Theme.brandBlue)
            }
            Text(state.lockScreenSummary)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Text("运行 \(GatewayWidgetSnapshot.durationText(state.uptimeSeconds))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(Theme.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 展开区左上角小徽标
@available(iOS 16.2, *)
private struct GlassIslandBadge: View {
    let symbol: String
    let tint: Color

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.20))
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 34, height: 34)
    }
}

/// 展开区底部的小指标
@available(iOS 16.2, *)
private struct IslandMetric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}