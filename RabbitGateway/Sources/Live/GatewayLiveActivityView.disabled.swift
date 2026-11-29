// ============================================================================
// ⚠️ 本文件不编入 App target（文件名以 .disabled.swift 结尾，生成器会自动跳过）。
//
// 原因：Live Activity 的自定义呈现（ActivityConfiguration）按 Apple 官方要求
// 应该放在 **Widget Extension** 里；放在 App target 内时，Xcode 16 的类型检查器
// 无法推导 ActivityConfiguration 的 Content 泛型，编译报：
//   “'buildExpression' is unavailable: this expression does not conform to 'View'”
//
// 现在 App target 内保留：
//   · GatewayActivityAttributes（数据契约）
//   · LiveActivityController（请求 / 更新 / 结束实时活动）
// 系统会用默认样式展示实时活动；将来新建 Widget Extension 时，把本文件搬进去，
// 并在 Widget 的 body 里用 ActivityConfiguration 即可恢复完整灵动岛界面。
// ============================================================================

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
        // ActivityConfiguration 的 content / dynamicIsland 两个闭包都用最简写法，
        // 避免 SwiftUI 结果构建器在复杂闭包里推导不出 Content 泛型。
        ActivityConfiguration(
            for: GatewayActivityAttributes.self,
            content: { _ in
                LockScreenActivityView()
            },
            dynamicIsland: { context in
                DynamicIsland {
                    DynamicIslandExpandedRegion(.leading) {
                        Label(context.state.compactLeadingText, systemImage: context.state.compactLeadingSymbol)
                    }
                    DynamicIslandExpandedRegion(.trailing) {
                        Text(context.state.compactTrailingText)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    }
                    DynamicIslandExpandedRegion(.bottom) {
                        Text(context.state.lockScreenSummary)
                            .font(.caption)
                            .lineLimit(1)
                    }
                } compactLeading: {
                    Image(systemName: context.state.compactLeadingSymbol)
                } compactTrailing: {
                    Text(context.state.compactTrailingText)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                } minimal: {
                    Image(systemName: context.state.minimalSymbol)
                }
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