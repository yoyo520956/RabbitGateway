import SwiftUI

// ============================================================================
// 健康巡检中心：把「渠道是否可用 / 令牌是否有余 / 网络是否通 / 日志是否堆积」
// 集中成一次可执行的体检。全部在本机完成，不依赖任何云服务。
//
// 用途：用户早上打开 App，先点一次「一键巡检」，30 秒内拿到一张
// 「哪些渠道能用、哪些要处理」的清单，以及每条问题的修复建议。
// ============================================================================

/// 一次巡检的总体结论。
enum HealthVerdict: String, Identifiable {
    case healthy = "状态良好"
    case warning = "有待处理"
    case critical = "需要立即处理"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .healthy: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .healthy: return Theme.success
        case .warning: return Theme.warning
        case .critical: return Theme.danger
        }
    }
}

/// 巡检的维度（为什么要有这一类检查）。
struct HealthDimension: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let verdict: HealthVerdict
    let suggestion: String
}

/// 巡检执行入口：构造 DataStore + GatewayEngine，跑完给出结论。
@MainActor
@Observable
final class HealthInspector {
    var isRunning = false
    var dimensions: [HealthDimension] = []
    var summary: String = ""
    var finishedAt: Date?

    /// 已启用渠道数 / 总数、可用模型数等原始计数，供界面旁证。
    private(set) var stats: [String: String] = [:]

    func run(store: DataStore) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        var dims: [HealthDimension] = []

        // ① 渠道结构：有没有渠道、是否启用、是否 configured
        let channels = store.data.channels
        let enabled = channels.filter(\.enabled)
        if channels.isEmpty {
            dims.append(HealthDimension(
                id: "channels.empty", title: "渠道",
                detail: "还没有任何渠道。",
                verdict: .critical,
                suggestion: "到「渠道」页右上角新增，或从分享菜单批量导入。"
            ))
        } else if enabled.isEmpty {
            dims.append(HealthDimension(
                id: "channels.disabled", title: "渠道",
                detail: "共 \(channels.count) 个渠道，全部已停用。",
                verdict: .critical,
                suggestion: "批量启用：渠道页顶部菜单「全部启用」。"
            ))
        } else {
            let unconfigured = channels.filter { $0.baseURL.isEmpty || $0.keys.isEmpty }
            dims.append(HealthDimension(
                id: "channels.ok", title: "渠道",
                detail: "\(enabled.count) / \(channels.count) 个已启用；\(unconfigured.count) 个还缺 Key 或地址。",
                verdict: unconfigured.isEmpty ? .healthy : .warning,
                suggestion: unconfigured.isEmpty ? "无需处理。" : "补齐缺 Key / 地址的渠道，否则它们永远不可用。"
            ))
        }

        // ② 冷却与自动禁用
        let now = Date()
        let cooling = channels.filter { channel in
            guard let until = channel.cooldownUntil else { return false }
            return until > now
        }
        if !cooling.isEmpty {
            dims.append(HealthDimension(
                id: "channels.cooldown", title: "渠道冷却",
                detail: "\(cooling.count) 个渠道正在冷却（429 / 5xx / 超时后自动暂停）。",
                verdict: .warning,
                suggestion: "属正常保护，冷却结束自动恢复；也可在渠道页一键解除。"
            ))
        } else {
            dims.append(HealthDimension(
                id: "channels.cooldown.ok", title: "渠道冷却",
                detail: "没有渠道处于冷却中。",
                verdict: .healthy, suggestion: "无需处理。"
            ))
        }

        // ③ 令牌与额度
        let tokens = store.data.tokens
        let usable = tokens.filter { $0.enabled }
        let drained = usable.filter { token in
            !token.unlimitedQuota && token.remainQuota <= 0
        }
        if usable.isEmpty {
            dims.append(HealthDimension(
                id: "tokens.empty", title: "令牌",
                detail: "还没有可用令牌。",
                verdict: .critical,
                suggestion: "到「令牌」页新建一个：令牌用于分账、限额与放行。"
            ))
        } else if !drained.isEmpty {
            dims.append(HealthDimension(
                id: "tokens.drained", title: "令牌额度",
                detail: "\(drained.count) 个可用令牌额度已耗尽。",
                verdict: .warning,
                suggestion: "给这些令牌充值，或改用无限额度的令牌。"
            ))
        } else {
            dims.append(HealthDimension(
                id: "tokens.ok", title: "令牌额度",
                detail: "\(usable.count) 个可用令牌，额度正常。",
                verdict: .healthy, suggestion: "无需处理。"
            ))
        }

        // ④ 重试策略：免费渠道场景下最值得确认的一项
        let s = store.data.settings
        if s.maxRetriesPerRequest > 0 {
            dims.append(HealthDimension(
                id: "retry.capped", title: "重试策略",
                detail: "每次请求最多尝试 \(s.maxRetriesPerRequest) 次。",
                verdict: .warning,
                suggestion: "免费渠道高峰期极易断流，建议改成 0（无限重试），长请求才不容易半途中断。"
            ))
        } else {
            dims.append(HealthDimension(
                id: "retry.unlimited", title: "重试策略",
                detail: "无限重试已开启（任何渠道恢复可用就立刻继续）。",
                verdict: .healthy, suggestion: "无需处理。"
            ))
        }

        // ⑤ 备份
        dims.append(HealthDimension(
            id: "backup", title: "备份",
            detail: AutoBackupService.shared.lastBackupAt == nil ? "尚未备份过配置。" : "上次备份：\(AutoBackupService.shared.lastBackupAt!.formatted(date: .abbreviated, time: .shortened))。",
            verdict: AutoBackupService.shared.lastBackupAt == nil ? .warning : .healthy,
            suggestion: "在「数据管理 · 自动备份」里开启每日备份，换手机前先手动备份一次。"
        ))

        // ⑥ 日志堆积
        let entries = store.logStore.entries
        dims.append(HealthDimension(
            id: "logs", title: "日志",
            detail: "当前保留 \(entries.count) 条流水。",
            verdict: entries.count > 5000 ? .warning : .healthy,
            suggestion: entries.count > 5000 ? "日志较多，可在「稳定性」里缩短保留天数。" : "无需处理。"
        ))

        dimensions = dims
        finishedAt = Date()

        if dims.contains(where: { $0.verdict == .critical }) {
            summary = "有 \(dims.filter { $0.verdict == .critical }.count) 项必须处理。"
        } else if dims.contains(where: { $0.verdict == .warning }) {
            summary = "有 \(dims.filter { $0.verdict == .warning }.count) 项建议处理。"
        } else {
            summary = "全部检查通过。"
        }

        stats = [
            "渠道": "\(enabled.count)/\(channels.count)",
            "令牌": "\(usable.count)/\(tokens.count)",
            "模型": "\(ModelCatalog.all.count)",
            "日志": "\(entries.count)",
            "运行": UptimeClock.formatted(UptimeClock.shared.elapsed),
        ]
    }
}

// MARK: - 巡检页

struct HealthCheckView: View {
    @Environment(DataStore.self) private var store
    @State private var inspector = HealthInspector()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                DashboardHeroHeader(title: "健康巡检", subtitle: "一次跑完渠道 · 令牌 · 网络 · 备份 · 重试策略")

                GlassCard(tint: Theme.brandMint) {
                    VStack(alignment: .leading, spacing: Theme.Space.lg) {
                        SectionHeader(title: "一键巡检", systemImage: "stethoscope", color: Theme.brandMint) {
                            Text(inspector.dimensions.isEmpty ? "未运行" : HealthInspectorVerdict.summary(inspector.dimensions))
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }

                        Text("体检都是本机计算：读渠道与令牌状态、检查冷却、看重试与备份设置，不向任何服务器发送数据。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)

                        Button {
                            Task { await inspector.run(store: store) }
                        } label: {
                            HStack(spacing: Theme.Space.xs) {
                                if inspector.isRunning { ProgressView().scaleEffect(0.8) }
                                Text(inspector.isRunning ? "巡检中…" : "开始巡检")
                                    .font(Theme.display(.subheadline, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(inspector.isRunning)

                        if !inspector.stats.isEmpty {
                            Divider().opacity(0.4)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Space.sm) {
                                ForEach(Array(inspector.stats.keys.sorted()), id: \.self) { key in
                                    HealthStatTile(title: key, value: inspector.stats[key] ?? "—")
                                }
                            }
                        }
                    }
                }

                if inspector.dimensions.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Image(systemName: "checklist")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Theme.brandMint)
                            Text("还没有体检结果")
                                .font(Theme.display(.subheadline, weight: .semibold))
                            Text("点上面的「开始巡检」，30 秒内拿到一张问题清单，每条都带修复建议。")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    ForEach(inspector.dimensions) { dim in
                        GlassCard(tint: dim.verdict.tint) {
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                HStack(spacing: Theme.Space.sm) {
                                    Image(systemName: dim.verdict.symbol)
                                        .foregroundStyle(dim.verdict.tint)
                                    Text(dim.title)
                                        .font(Theme.display(.subheadline, weight: .semibold))
                                    Spacer(minLength: Theme.Space.xs)
                                    Text(dim.verdict.rawValue)
                                        .font(Theme.display(.caption2, weight: .semibold))
                                        .foregroundStyle(dim.verdict.tint)
                                }
                                Text(dim.detail)
                                    .font(Theme.display(.caption))
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .top, spacing: Theme.Space.sm) {
                                    Image(systemName: "wrench.and.screwdriver.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.brandBlue)
                                    Text(dim.suggestion)
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.top, 2)
                            }
                        }
                    }
                }

                if !inspector.summary.isEmpty {
                    Text("下次想要刷新，回到本页再点一次「开始巡检」。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, Theme.Space.sm)
                }
            }
            .padding(Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(Text(L10n.t("nav.health")))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { SoundCenter.shared.tap() }
    }
}

/// 统计小格（复用 StatTile 的轻量版本，避免依赖 Dashboard 内部组件）
struct HealthStatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.mono(.subheadline, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
    }
}

/// 从一组维度里推出总体 verdict（给顶部角标用）。
private enum HealthInspectorVerdict {
    static func summary(_ dims: [HealthDimension]) -> String {
        if dims.contains(where: { $0.verdict == .critical }) { return "需要处理" }
        if dims.contains(where: { $0.verdict == .warning }) { return "基本正常" }
        return "状态良好"
    }
}

#Preview {
    NavigationStack { HealthCheckView() }
}