import Foundation
import SwiftUI
import Observation
#if canImport(ActivityKit)
import ActivityKit
#endif

// ============================================================================
// 兔子网关 · 灵动岛（Live Activity）控制器
//
// 生命周期统一入口（主 App 侧）：
//   一次请求开始  → LiveActivityController.shared.start(model:channel:contextTokens:)
//   渠道切换 / 重试 / token 增长 → .update(contextTokens:retries:failures:)
//   请求结束（成功或失败）     → .finish(ok:message:)
//
// 硬性约束：
//   - @MainActor + @Observable：全部状态变更都在主线程，App 内视图可即时观察；
//   - 不可用（系统未开放 / 用户关闭 / 机型不支持）时静默降级：不崩、不弹错；
//   - 开关持久化在 UserDefaults（key 见 LiveActivityController.enabledKey）；
//   - 不需要任何付费能力：无 Push、无 App Groups、无后台模式。
//
// 说明：只使用 Activity 的 request / update / end 三个确定存在的 API，
// 不依赖跨版本容易变动的静态查询接口，保证免费证书 + 老 SDK 都能编过。
// ============================================================================

// MARK: - 非隔离状态箱（ActivityKit 锁屏视图在非主 actor 上下文渲染）

/// ActivityKit 会在非主 actor 上下文构建锁屏视图，因此「最新状态」用一个
/// NSLock 保护的不可变快照箱暴露：既能安全跨 actor 读取，也不需要 @Observable 追踪
/// （系统每次 update 都会重建视图，读到的永远是最新值）。
private final class GatewayActivityStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var state: GatewayActivityAttributes.ContentState = .idle
    private var gatewayName: String = "兔子网关"

    func current() -> GatewayActivityAttributes.ContentState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    func update(_ newValue: GatewayActivityAttributes.ContentState) {
        lock.lock(); state = newValue; lock.unlock()
    }

    func reset() {
        lock.lock(); state = .idle; lock.unlock()
    }

    func title() -> String {
        lock.lock(); defer { lock.unlock() }
        return gatewayName
    }

    func setTitle(_ newValue: String) {
        lock.lock(); gatewayName = newValue; lock.unlock()
    }
}

/// 全局唯一的快照箱（不可变 let + 内部 NSLock → Sendable）
private let gatewayActivityStateBox = GatewayActivityStateBox()

// MARK: - 控制器

@MainActor
@Observable
final class LiveActivityController {

    static let shared = LiveActivityController()

    /// 灵动岛开关的 UserDefaults key（true = 启用，默认启用）
    static let enabledKey = "gateway.liveActivity.enabled"

    // MARK: 非隔离快照（ActivityKit 锁屏视图用）

    /// 供锁屏实时活动读取的最新状态（线程安全，不依赖主 actor）
    nonisolated static var latestState: GatewayActivityAttributes.ContentState {
        gatewayActivityStateBox.current()
    }

    /// 供锁屏实时活动读取的网关名称
    nonisolated static var latestGatewayName: String {
        gatewayActivityStateBox.title()
    }

    // MARK: 可观察状态（App 内预览 / 设置页开关）

    /// 灵动岛 / 锁屏实时活动是否运行中
    private(set) var isRunning = false

    /// 当前实时活动状态（App 内横幅与设置预览直接读它）
    private(set) var state: GatewayActivityAttributes.ContentState = .idle

    /// 最近一次 finish 的结果文案（中文，App 内展示）
    private(set) var lastMessage: String = ""

    /// 系统当前是否允许实时活动（系统开关 / 机型 / iOS 版本）
    private(set) var isAvailable = false

    /// 灵动岛开关（持久化 UserDefaults；关闭会立即结束进行中的活动）
    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { endSilently() }
        }
    }

    /// 网关名称（由主 App 从 DataStore.data.settings.gatewayName 同步进来）
    private(set) var gatewayName: String = "兔子网关"

    // MARK: 内部

    #if canImport(ActivityKit)
    /// 当前实时活动句柄；进程重启后旧的句柄失效，下一次请求会自然新建
    private var activity: Activity<GatewayActivityAttributes>?
    #endif

    // MARK: - 初始化

    private init() {
        if let raw = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool {
            self.isEnabled = raw
        } else {
            self.isEnabled = true
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
        }
        refreshAvailability()
    }

    // MARK: - 可用性

    /// 刷新「系统是否允许实时活动」。建议在 App 启动与回到前台时调用
    /// （用户在系统设置里改了这个开关时会同步）。
    func refreshAvailability() {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            isAvailable = ActivityAuthorizationInfo().areActivitiesEnabled
        } else {
            isAvailable = false
        }
        #else
        isAvailable = false
        #endif
    }

    /// 同步网关名称（来自 DataStore.data.settings.gatewayName）
    func setGatewayName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        gatewayName = trimmed.isEmpty ? "兔子网关" : trimmed
        gatewayActivityStateBox.setTitle(gatewayName)
    }

    // MARK: - 请求开始

    /// 一次调用开始时启动（或刷新）灵动岛。已有进行中的活动时改为更新，避免叠加。
    /// - Parameters:
    ///   - model: 本次使用的模型
    ///   - channel: 本次使用的渠道名
    ///   - contextTokens: 上下文已占用 token 数（可为 0）
    func start(model: String, channel: String, contextTokens: Int = 0) {
        guard isEnabled, isAvailable else { return }
        let next = GatewayActivityAttributes.ContentState(
            streaming: true,
            channelName: channel,
            model: model,
            uptimeSeconds: currentUptimeSeconds(),
            retries: 0,
            contextTokens: contextTokens,
            failures: 0
        )
        publish(next)
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            if let running = activity {
                update(running, with: next, alert: false)
            } else {
                request(next)
            }
        }
        #endif
    }

    // MARK: - 状态更新

    /// 一次调用过程中更新：上下文 token / 重试次数 / 失败次数。传 nil 的字段保持原值。
    func update(contextTokens: Int? = nil, retries: Int? = nil, failures: Int? = nil) {
        guard isEnabled, isAvailable, isRunning else { return }
        var next = state
        next.streaming = true
        next.uptimeSeconds = currentUptimeSeconds()
        if let contextTokens { next.contextTokens = contextTokens }
        if let retries { next.retries = retries }
        if let failures { next.failures = failures }
        publish(next)
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            update(activity, with: next, alert: false)
        }
        #endif
    }

    /// 只刷新运行时长（由主 App 的定时器调用，让锁屏倒计时一直走）
    func updateUptime() {
        guard isEnabled, isAvailable, isRunning else { return }
        var next = state
        next.uptimeSeconds = currentUptimeSeconds()
        publish(next)
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            update(activity, with: next, alert: false)
        }
        #endif
    }

    // MARK: - 请求结束

    /// 一次调用结束时结束灵动岛。
    /// - Parameters:
    ///   - ok: 是否成功（成功 → .default 让结果在锁屏停留片刻；失败 → .immediate 立即收起）
    ///   - message: 结果文案（中文，同时写进 lastMessage 供 App 内展示）
    func finish(ok: Bool, message: String) {
        lastMessage = message
        guard isEnabled, isAvailable else {
            // 开关关闭 / 系统不可用：只记录文案，不动系统活动
            resetLocalState()
            return
        }
        var next = state
        next.streaming = false
        next.uptimeSeconds = currentUptimeSeconds()
        if !ok { next.failures += 1 }
        publish(next)
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            if let running = activity {
                let content = ActivityContent(state: next, staleDate: nil)
                Task { @MainActor in
                    await running.end(content, dismissalPolicy: ok ? .default : .immediate)
                }
            }
        }
        #endif
        resetLocalState()
    }

    /// 关闭开关 / 退出登录时静默结束（不写 lastMessage，不打扰用户）
    func endSilently() {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            if let running = activity {
                let content = ActivityContent(
                    state: GatewayActivityAttributes.ContentState(streaming: false),
                    staleDate: nil
                )
                Task { @MainActor in
                    await running.end(content, dismissalPolicy: .immediate)
                }
            }
        }
        #endif
        resetLocalState()
    }

    // MARK: - 内部实现

    /// 本次 App 启动以来的运行时长（秒）
    private func currentUptimeSeconds() -> Int {
        max(0, Int(UptimeClock.shared.elapsed.rounded(.down)))
    }

    /// 写入可观察状态 + 非隔离快照箱
    private func publish(_ next: GatewayActivityAttributes.ContentState) {
        state = next
        gatewayActivityStateBox.update(next)
    }

    /// 清空本地状态（活动已结束 / 已关闭）
    private func resetLocalState() {
        #if canImport(ActivityKit)
        activity = nil
        #endif
        isRunning = false
        state = .idle
        gatewayActivityStateBox.reset()
    }

    #if canImport(ActivityKit)
    /// 新建实时活动
    private func request(_ state: GatewayActivityAttributes.ContentState) {
        guard #available(iOS 16.2, *) else { return }
        let attributes = GatewayActivityAttributes(gatewayName: gatewayName)
        let content = ActivityContent(state: state, staleDate: nil)
        Task { @MainActor in
            do {
                let created = try await Activity.request(attributes: attributes, content: content, pushType: nil)
                self.activity = created
                self.isRunning = true
            } catch {
                // 静默降级：系统可能同时刻只允许一个活动，或已被用户关闭
                self.activity = nil
                self.isRunning = false
            }
        }
    }

    /// 更新进行中的实时活动
    private func update(_ target: Activity<GatewayActivityAttributes>?, with state: GatewayActivityAttributes.ContentState, alert: Bool) {
        guard #available(iOS 16.2, *), let target else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        Task { @MainActor in
            await target.update(
                content,
                alertConfiguration: alert ? AlertConfiguration(title: "兔子网关", body: "网关状态有更新", sound: .default) : nil
            )
        }
    }
    #endif
}

// MARK: - App 内灵动岛横幅（设置页 / 仪表盘预览）

/// App 内展示当前灵动岛状态的小横幅：让不打开灵动岛的用户也能看到同一份数据，
/// 也是设置页里「启用灵动岛」开关的预览位。
struct LiveActivityBannerView: View {
    @State private var controller = LiveActivityController.shared

    /// 只读预览（不带开关），用于仪表盘等不适合放开关的位置
    static func readOnly() -> some View {
        LiveActivityBannerView(hideToggle: true)
    }

    /// 是否隐藏开关（默认显示，设置页用它当开关入口）
    var hideToggle: Bool = false

    var body: some View {
        GlassCard(tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "hare.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.brandBlue)
                    Text("灵动岛 · 实时活动")
                        .font(Theme.display(.headline))
                    Spacer(minLength: Theme.Space.xs)
                    StatusPill(text: statusText, color: statusColor)
                }

                if !controller.isAvailable {
                    Text("此 iPhone 暂不支持实时活动（需要 iOS 16.2 以上，并在系统设置里允许「兔子网关」使用实时活动）。不影响其他功能。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !controller.isEnabled {
                    Text("灵动岛已关闭。开启后，请求进行中可以在灵动岛与锁屏看到渠道、模型、重试与 token 占用。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !controller.isRunning {
                    Text("当前没有进行中的请求。开始一次调用后，这里会同步显示灵动岛上的状态。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    metricGrid
                }

                if !hideToggle, controller.isAvailable {
                    HStack(spacing: Theme.Space.sm) {
                        bannerLabel(title: "启用灵动岛", subtitle: "请求进行中实时显示状态；关闭会立即结束当前活动")
                        Spacer(minLength: Theme.Space.xs)
                        Toggle("", isOn: enabledBinding)
                            .labelsHidden()
                            .tint(Theme.brandBlue)
                            .fixedSize()
                    }

                    if !controller.lastMessage.isEmpty {
                        Text("最近一次结果：\(controller.lastMessage)")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: 开关绑定

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { controller.isEnabled },
            set: { newValue in
                controller.isEnabled = newValue
                SoundCenter.shared.tap()
            }
        )
    }

    // MARK: 标题 + 副标题

    private func bannerLabel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.display(.subheadline, weight: .medium))
            Text(subtitle)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 指标

    private var metricGrid: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            metricRow(symbol: "dot.radiowaves.left.and.right", label: "状态", value: controller.state.headline)
            metricRow(symbol: "server.rack", label: "渠道", value: controller.state.channelText)
            metricRow(symbol: "cpu", label: "模型", value: controller.state.modelText)
            metricRow(
                symbol: "clock.fill",
                label: "运行时长",
                value: GatewayWidgetSnapshot.durationText(controller.state.uptimeSeconds)
            )
            metricRow(
                symbol: "text.insert",
                label: "上下文",
                value: "\(GatewayWidgetSnapshot.tokenText(controller.state.contextTokens)) tokens"
            )
            metricRow(symbol: "arrow.triangle.2.circlepath", label: "本轮重试", value: "\(controller.state.retries) 次")
            metricRow(
                symbol: "exclamationmark.triangle.fill",
                label: "失败计数",
                value: "\(controller.state.failures) 次",
                tint: controller.state.failures > 0 ? Theme.danger : .secondary
            )
        }
    }

    private func metricRow(symbol: String, label: String, value: String, tint: Color = .secondary) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(label)
                .font(Theme.display(.caption))
                .foregroundStyle(.secondary)
            Spacer(minLength: Theme.Space.xs)
            Text(value)
                .font(Theme.display(.caption, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: 状态文案

    private var statusText: String {
        if !controller.isAvailable { return "不可用" }
        if !controller.isEnabled { return "已关闭" }
        return controller.isRunning ? "进行中" : "空闲"
    }

    private var statusColor: Color {
        if !controller.isAvailable { return .secondary }
        if !controller.isEnabled { return Theme.warning }
        return controller.isRunning ? Theme.success : Theme.brandBlue
    }
}

#Preview {
    ScrollView {
        VStack(spacing: Theme.Space.lg) {
            LiveActivityBannerView()
            LiveActivityBannerView(hideToggle: true)
        }
        .padding()
    }
    .background(OceanBackground().ignoresSafeArea())
}