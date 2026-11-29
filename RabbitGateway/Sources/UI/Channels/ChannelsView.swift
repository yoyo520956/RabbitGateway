import SwiftUI

/// 渠道列表（one-api 渠道管理）：搜索 / 筛选 / 排序 / 编辑 / 测试 / 删除 / 启停。
/// 行状态显式呈现：冷却中（含 mm:ss 剩余倒计时，TimelineView 每秒刷新）→ 失败计数 → 测试失败 → 启停，
/// 副标题附最近失败原因；contextMenu 支持一键「解除冷却并重置失败计数」
/// （引擎代理：GatewayEngine.shared.resetCooldown(channelID:store:)）。
///
/// 本轮新增两块入口（引擎与计费契约都不动，只做 UI）：
///
///  A.「测活全部」：toolbar 按钮（topBarTrailing · arrow.triangle.2.circlepath）→ 确认后
///     串行遍历「已启用 + 有模型 + 未冷却」的渠道，逐个调用
///     GatewayEngine.shared.testChannel(channel:store:model: channel.models.first)；
///     过程中按钮变成 ProgressView + 「N/M」，列表上方同步一条进度卡，
///     完成后 alert 汇总「成功 X · 失败 Y · 跳过 Z（冷却中 / 禁用 / 未添加模型）」。
///     正在冷却与已禁用的渠道一律跳过（引擎自己也会拒绝测试这两类渠道，
///     这里前置过滤，避免把「本来就该跳过」算成失败）。
///
///  B.「渠道 × 模型独立倍率」（one-api ability 表的本地移植）：行内胶囊「倍率 N」
///     与 contextMenu「渠道 × 模型倍率」都打开 ChannelModelRateSheet——逐模型展示
///     当前生效倍率（渠道 × 模型 > 全局模型倍率 > 渠道倍率），行内 Stepper / Slider
///     写 store.upsertChannelModelRate(ChannelModelRate(channelID:model:rate:))，
///     长按 / 垃圾桶删除后回落到下一级优先级。
///
/// 视觉沿用设计系统：GlassCard / glassRow / StatusPill / SectionHeader / EmptyStateView。
struct ChannelsView: View {
    @Environment(DataStore.self) private var store
    @State private var keyword = ""
    @State private var filter: ChannelFilter = .all
    @State private var editing: Channel?
    @State private var showingBatchImport = false
    @State private var alertItem: AlertItem?

    // MARK: - 批量测试所有渠道（本轮新增）

    @State private var batchTesting = false        // 是否正在批量测活（按钮变 ProgressView）
    @State private var batchProgress = BatchTestProgress()
    @State private var batchResult: BatchTestSummary?   // 结束后的汇总（alert 展示）
    @State private var batchCurrentName: String?        // 当前正在测的渠道名
    @State private var confirmingBatchTest = false      // 确认弹窗

    // MARK: - 渠道 × 模型独立倍率（本轮新增）

    @State private var rateChannel: Channel?   // nil = 关闭「渠道倍率」sheet

    enum ChannelFilter: String, CaseIterable {
        case all = "全部"
        case enabled = "已启用"
        case disabled = "已禁用"
        case priority = "按优先级"
        case cooldown = "冷却中"
        var symbol: String {
            switch self {
            case .all: return "tray.full.fill"
            case .enabled: return "checkmark.circle.fill"
            case .disabled: return "pause.circle.fill"
            case .priority: return "arrow.up.circle.fill"
            case .cooldown: return "timer"
            }
        }
    }

    struct AlertItem: Identifiable {
        var id = UUID()
        var title: String
        var message: String
    }

    /// 批量测活进度：当前第 N 个 / 共 M 个
    struct BatchTestProgress: Equatable {
        var current: Int = 0
        var total: Int = 0
    }

    /// 批量测活汇总：成功 / 失败 / 跳过 + 失败明细（最多 5 条）
    struct BatchTestSummary: Identifiable, Equatable {
        var id = UUID()
        var ok: Int = 0
        var failed: Int = 0
        var skipped: Int = 0
        var details: [String] = []

        var summaryText: String {
            var text = "成功 \(ok) · 失败 \(failed) · 跳过 \(skipped)（冷却中 / 禁用 / 未添加模型）"
            if !details.isEmpty {
                text += "\n\n" + details.joined(separator: "\n")
                if failed > details.count {
                    text += "\n…另有 \(failed - details.count) 个失败，详见「日志」页"
                }
            }
            return text
        }
    }

    /// 本轮准备测的渠道 + 被跳过的数量
    struct BatchPlan: Equatable {
        var targets: [Channel] = []
        var skipped: Int = 0
    }

    private var channels: [Channel] { store.data.channels }

    /// 预设结构：厂商 + 常见免费模型 + 说明
    private struct ChannelPreset: Identifiable {
        var id: String { vendor.rawValue }
        let vendor: ChannelVendor
        let models: [String]
        let caption: String
    }

    private let presets: [ChannelPreset] = [
        ChannelPreset(vendor: .deepseek, models: ["deepseek-chat"], caption: "deepseek-chat · 注册送额度"),
        ChannelPreset(vendor: .siliconflow, models: ["Qwen/Qwen2.5-7B-Instruct", "deepseek-ai/DeepSeek-V2.5"], caption: "Qwen / DeepSeek 等免费模型"),
        ChannelPreset(vendor: .zhipu, models: ["glm-4-flash"], caption: "glm-4-flash 免费"),
        ChannelPreset(vendor: .groq, models: ["llama-3.3-70b-versatile"], caption: "llama-3.3-70b 免费额度"),
        ChannelPreset(vendor: .ollama, models: ["qwen2.5:7b"], caption: "本机 Ollama · 无需密钥"),
    ]

    // MARK: - 冷却判定与倒计时

    /// 是否处于冷却中：cooldownUntil 晚于当前时间（容量 / 网络类失败后暂时跳过）
    private func isCooling(_ channel: Channel, now: Date) -> Bool {
        guard let until = channel.cooldownUntil else { return false }
        return until > now
    }

    /// 冷却剩余时间文本（mm:ss），随 TimelineView 每秒刷新
    private func cooldownRemainText(_ channel: Channel, now: Date) -> String {
        guard let until = channel.cooldownUntil else { return "0:00" }
        let seconds = max(0, Int(until.timeIntervalSince(now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// 当前处于冷却中的渠道数（标题副标题展示）
    private var coolingCount: Int {
        let now = Date()
        return channels.filter { ($0.cooldownUntil ?? .distantPast) > now }.count
    }

    /// 统一排序：优先级升序（one-api priority，越小越优先），同优先级按创建时间
    private func byPriority(_ list: [Channel]) -> [Channel] {
        list.sorted { $0.priority != $1.priority ? $0.priority < $1.priority : $0.createdAt < $1.createdAt }
    }

    private var filtered: [Channel] {
        var list = channels
        if !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            let k = keyword.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(k)
                    || $0.vendor.rawValue.lowercased().contains(k)
                    || $0.models.contains { $0.lowercased().contains(k) }
            }
        }
        switch filter {
        case .all: break
        case .enabled: list = list.filter { $0.enabled }
        case .disabled: list = list.filter { !$0.enabled }
        case .priority: break
        case .cooldown: list = list.filter { isCooling($0, now: Date()) }
        }
        return byPriority(list)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                DashboardHeroHeader(
                    title: "渠道",
                    subtitle: coolingCount > 0
                        ? "\(channels.count) 个渠道 · \(coolingCount) 冷却中 · 负载均衡 · 故障转移"
                        : "\(channels.count) 个渠道 · 负载均衡 · 故障转移"
                )

                // 搜索
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索渠道 / 厂商 / 模型", text: $keyword)
                        .font(Theme.display(.subheadline))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !keyword.isEmpty {
                        Button { keyword = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(Theme.Space.sm)
                .glassRow(cornerRadius: Theme.Radius.chip)

                // 筛选（全部 / 已启用 / 已禁用 / 按优先级 / 冷却中）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.sm) {
                        ForEach(ChannelFilter.allCases, id: \.self) { f in
                            Button {
                                filter = f
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: f.symbol)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(f.rawValue)
                                        .font(Theme.display(.caption, weight: .medium))
                                }
                                .padding(.horizontal, Theme.Space.sm)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(filter == f ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(.ultraThinMaterial)))
                                .overlay(Capsule().stroke(Color.white.opacity(filter == f ? 0.3 : 0.16), lineWidth: 1))
                                .foregroundStyle(filter == f ? Color.white : Color.primary)
                            }
                        }
                    }
                }

                // 批量测活进度（只有进行中才出现）
                if batchTesting {
                    batchProgressCard
                }

                if filtered.isEmpty {
                    if channels.isEmpty {
                        EmptyStateView(
                            systemImage: "server.rack",
                            title: "还没有渠道",
                            message: "添加各厂商的 API Key，把所有免费模型聚合到一个本地网关。",
                            action: { editing = Channel() },
                            actionTitle: "新增渠道"
                        )
                        presetsCard
                    } else {
                        EmptyStateView(systemImage: "magnifyingglass", title: "没有匹配的渠道", message: "换个关键词或筛选条件试试。")
                    }
                } else {
                    // 每秒刷新：冷却剩余倒计时 / 冷却中筛选随过期自动收敛
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ForEach(filtered) { channel in
                            channelRow(channel, now: context.date)
                        }
                    }
                }

                HStack(spacing: Theme.Space.sm) {
                    Button {
                        editing = Channel()
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: "plus")
                            Text("新增渠道")
                                .font(Theme.display(.subheadline, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(GlassButtonStyle(compact: true))

                    Button {
                        showingBatchImport = true
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: "rectangle.stack.badge.plus")
                            Text("批量导入")
                                .font(Theme.display(.subheadline, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                }
            }
            .padding(Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                batchTestButton
            }
        }
        .sheet(item: $editing) { channel in
            ChannelEditorView(channel: channel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $rateChannel) { channel in
            ChannelModelRateSheet(channel: channel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingBatchImport) {
            ChannelBatchImportSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog("批量测试所有渠道？", isPresented: $confirmingBatchTest, titleVisibility: .visible) {
            Button("开始测试 \(batchPlan.targets.count) 个渠道") { runBatchTest() }
                .disabled(batchPlan.targets.isEmpty)
            Button("取消", role: .cancel) { }
        } message: {
            Text(batchPlanMessage)
        }
        .alert(item: $alertItem) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
        }
        .alert(item: $batchResult) { summary in
            Alert(
                title: Text(summary.failed == 0 ? "✓ 全部测活完成" : (summary.ok > 0 ? "测活完成 · 部分失败" : "✗ 测活失败")),
                message: Text(summary.summaryText),
                dismissButton: .default(Text("好"))
            )
        }
    }

    // MARK: - 批量测活：toolbar 按钮 + 进度卡

    /// toolbar「测活全部」：测活中变成 ProgressView + 「N/M」
    private var batchTestButton: some View {
        Button {
            guard !batchTesting else { return }
            confirmingBatchTest = true
        } label: {
            if batchTesting {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                    Text("\(batchProgress.current)/\(batchProgress.total)")
                        .font(Theme.mono(.caption, weight: .semibold))
                }
            } else {
                Label("测活全部", systemImage: "arrow.triangle.2.circlepath")
                    .font(Theme.display(.subheadline, weight: .semibold))
            }
        }
        .accessibilityLabel(batchTesting ? "正在批量测活" : "测活全部")
    }

    /// 批量测活进度卡：进度条 + 当前渠道名
    private var batchProgressCard: some View {
        GlassCard(padding: Theme.Space.md, cornerRadius: Theme.Radius.tile) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                HStack(spacing: Theme.Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("批量测活中 \(batchProgress.current)/\(batchProgress.total)")
                        .font(Theme.display(.caption, weight: .semibold))
                    Spacer(minLength: Theme.Space.xs)
                    if let name = batchCurrentName {
                        Text(name)
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                ProgressView(value: Double(batchProgress.current), total: Double(max(1, batchProgress.total)))
                    .tint(Theme.brandBlue)
                Text("串行逐个发送设置里的测试提示词，请保持 App 在前台。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// 本轮要测的渠道：已启用 + 有模型 + 未冷却；其余记为跳过
    private var batchPlan: BatchPlan {
        let now = Date()
        let targets = byPriority(channels.filter { $0.enabled && !$0.models.isEmpty && !isCooling($0, now: now) })
        return BatchPlan(targets: targets, skipped: channels.count - targets.count)
    }

    private var batchPlanMessage: String {
        let plan = batchPlan
        if plan.skipped > 0 {
            return "串行逐个发送设置里的测试提示词，可能耗时较久；有 \(plan.skipped) 个渠道会被跳过（已禁用 / 冷却中 / 未添加模型）。"
        }
        return "串行逐个发送设置里的测试提示词，可能耗时较久；每个渠道只测它的第一个模型。"
    }

    // MARK: - 单行

    /// 常见免费 / 本机渠道预设（one-api 社区文化：聚合免费额度）。
    /// 一键创建后自动打开编辑器，只需粘贴上游 Key。
    private func presetsCard() -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "一键预设", systemImage: "wand.and.stars", color: Theme.brandMint)
                Text("免费额度 / 本机渠道，创建后只需粘贴 Key。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                ForEach(presets) { preset in
                    Button {
                        addPreset(preset)
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            ZStack {
                                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                                    .fill(preset.vendor.brandColor.opacity(0.20))
                                Image(systemName: preset.vendor.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(preset.vendor.brandColor)
                            }
                            .frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.vendor.rawValue)
                                    .font(Theme.display(.subheadline, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text(preset.caption)
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: Theme.Space.xs)
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.brandMint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func addPreset(_ preset: ChannelPreset) {
        let channel = Channel(
            name: preset.vendor.rawValue,
            vendor: preset.vendor,
            baseURL: preset.vendor.defaultBaseURL,
            models: preset.models,
            group: "default"
        )
        editing = store.upsertChannel(channel)
    }

    /// 该渠道已单独设过倍率的模型数（行内「倍率 N」胶囊用）
    private func channelModelRateCount(_ channel: Channel) -> Int {
        store.data.channelModelRates.filter { $0.channelID == channel.id && channel.models.contains($0.model) }.count
    }

    private func channelRow(_ channel: Channel, now: Date) -> some View {
        let cooling = isCooling(channel, now: now)
        let rateCount = channelModelRateCount(channel)
        return HStack(spacing: Theme.Space.md) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(channel.vendor.brandColor.opacity(0.20))
                Image(systemName: channel.vendor.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(channel.vendor.brandColor)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(channel.name.isEmpty ? channel.vendor.rawValue : channel.name)
                    .font(Theme.display(.subheadline, weight: .semibold))
                    .lineLimit(1)
                Text("\(channel.vendor.proto.rawValue) · \(channel.models.count) 个模型 · 优先级 \(channel.priority)")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                // 最近一次失败原因（人读，截断一行）
                if let reason = channel.lastFailureReason, !reason.isEmpty {
                    Text(reason)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(Theme.danger)
                        .lineLimit(1)
                }
                // 按状态呈现：冷却中 → 失败 N → 测试失败 → 启用 / 禁用
                HStack(spacing: Theme.Space.xs) {
                    if cooling {
                        StatusPill(
                            text: "冷却中 剩余 \(cooldownRemainText(channel, now: now))",
                            color: Theme.warning,
                            filled: true
                        )
                    } else if channel.consecutiveFailures > 0 {
                        StatusPill(text: "失败 \(channel.consecutiveFailures)", color: Theme.danger)
                    } else if channel.lastTestOK == false {
                        StatusPill(text: "测试失败", color: Theme.warning)
                    }
                    StatusPill(
                        text: channel.enabled ? "启用" : "禁用",
                        color: channel.enabled ? Theme.success : Color.secondary
                    )
                    // 已单独设过独立倍率的模型数（点按进入「渠道 × 模型倍率」）
                    if rateCount > 0 {
                        Button {
                            rateChannel = channel
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "percent")
                                    .font(.system(size: 9, weight: .bold))
                                Text("倍率 \(rateCount)")
                                    .font(Theme.display(.caption2, weight: .semibold))
                            }
                            .padding(.horizontal, Theme.Space.sm)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.brandCyan.opacity(0.14)))
                            .overlay(Capsule().stroke(Theme.brandCyan.opacity(0.35), lineWidth: 1))
                            .foregroundStyle(Theme.brandCyan)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("该渠道已为 \(rateCount) 个模型单独设定倍率，点按编辑")
                    }
                }
            }

            Spacer(minLength: Theme.Space.xs)

            VStack(alignment: .trailing, spacing: 4) {
                if let latency = channel.lastLatencyMs {
                    Text("\(latency) ms")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(Theme.Space.md)
        .glassRow()
        .contentShape(Rectangle())
        .onTapGesture { editing = channel }
        .contextMenu {
            Button {
                editing = channel
            } label: {
                Label("编辑", systemImage: "pencil")
            }
            // 渠道 × 模型独立倍率（one-api ability：同一模型在同一渠道单独定价）
            Button {
                rateChannel = channel
            } label: {
                Label("渠道 × 模型倍率", systemImage: "percent")
            }
            Button {
                runTest(channel)
            } label: {
                Label("测试渠道", systemImage: "stethoscope")
            }
            // 一键解除冷却并重置失败计数（仅当有冷却或有失败计数时出现）
            if cooling || channel.consecutiveFailures > 0 {
                Button {
                    GatewayEngine.shared.resetCooldown(channelID: channel.id, store: store)
                } label: {
                    Label("解除冷却并重置失败计数", systemImage: "arrow.clockwise.circle")
                }
            }
            Button {
                var c = channel
                c.enabled.toggle()
                store.upsertChannel(c)
            } label: {
                Label(channel.enabled ? "禁用" : "启用", systemImage: channel.enabled ? "pause.circle" : "play.circle")
            }
            Button(role: .destructive) {
                store.deleteChannel(id: channel.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // MARK: - 测试

    private func runTest(_ channel: Channel) {
        guard !channel.models.isEmpty else {
            alertItem = AlertItem(title: "无法测试", message: "请先为渠道添加至少一个模型。")
            return
        }
        alertItem = AlertItem(title: "正在测试「\(channel.name.isEmpty ? channel.vendor.rawValue : channel.name)」…", message: "测试内容取自设置里的「测试提示词」（不预置任何提示词，可自行修改）。")
        Task {
            let result = await GatewayEngine.shared.testChannel(channel, store: store)
            alertItem = AlertItem(
                title: result.ok ? "✓ 测试通过（\(result.latencyMs) ms）" : "✗ 测试失败",
                message: result.message
            )
        }
    }

    // MARK: - 批量测试所有渠道（串行，逐个 await）

    private func runBatchTest() {
        guard !batchTesting else { return }
        let plan = batchPlan
        guard !plan.targets.isEmpty else {
            batchResult = BatchTestSummary(ok: 0, failed: 0, skipped: plan.skipped, details: [])
            SoundCenter.shared.warning()
            return
        }
        batchTesting = true
        batchProgress = BatchTestProgress(current: 0, total: plan.targets.count)
        batchResult = nil
        batchCurrentName = nil
        SoundCenter.shared.send()
        Task { @MainActor in
            await runBatchTestSerial(plan.targets, initialSkipped: plan.skipped)
        }
    }

    @MainActor
    private func runBatchTestSerial(_ targets: [Channel], initialSkipped: Int) async {
        var ok = 0
        var failed = 0
        var skipped = initialSkipped
        var details: [String] = []
        for channel in targets {
            batchProgress.current += 1
            let name = channel.name.isEmpty ? channel.vendor.rawValue : channel.name
            batchCurrentName = name
            // 逐个读取最新状态：上一个渠道的失败可能已让当前渠道被自动禁用 / 进入冷却
            guard let current = store.channel(id: channel.id), current.enabled else {
                skipped += 1
                continue
            }
            guard !isCooling(current, now: Date()) else {
                skipped += 1
                continue
            }
            let result = await GatewayEngine.shared.testChannel(current, store: store, model: current.models.first)
            if result.ok {
                ok += 1
            } else {
                failed += 1
                if details.count < 5 {
                    details.append("✗ \(name)：\(result.message)")
                }
            }
        }
        batchTesting = false
        batchCurrentName = nil
        batchProgress = BatchTestProgress(current: batchProgress.total, total: batchProgress.total)
        batchResult = BatchTestSummary(ok: ok, failed: failed, skipped: skipped, details: details)
        (failed == 0 ? SoundCenter.shared.success() : SoundCenter.shared.warning())
    }
}

// ============================================================================
// 渠道 × 模型独立倍率（one-api ability 表的本地移植）
// 生效优先级：渠道 × 模型 > 全局模型倍率 > 渠道倍率。
// 每行展示当前生效倍率与来源；点行展开迷你编辑（Stepper 0...20 step 0.1 / Slider），
// 变更去抖 0.3s 后写 store.upsertChannelModelRate；长按 / 垃圾桶删除后回落到下一级。
// ============================================================================
struct ChannelModelRateSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let channel: Channel

    @State private var editingModel: String? = nil
    @State private var draft: Double = 1.0
    @State private var commitTask: Task<Void, Never>?

    /// 实时读取渠道（sheet 打开期间渠道本身可能被改动）
    private var live: Channel { store.channel(id: channel.id) ?? channel }

    private var channelName: String { live.name.isEmpty ? live.vendor.rawValue : live.name }

    /// 去重后的模型列表（保持录入顺序，避免 ForEach id 重复）
    private var models: [String] {
        var seen = Set<String>()
        return live.models.filter { seen.insert($0).inserted }
    }

    /// 已单独设过倍率、且仍在该渠道模型列表里的数量
    private var overrideCount: Int {
        store.data.channelModelRates.filter { $0.channelID == channel.id && models.contains($0.model) }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    priorityCard
                    modelsCard
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("渠道倍率 · \(channelName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        flush()
                        dismiss()
                    }
                    .font(Theme.display(.subheadline, weight: .semibold))
                }
            }
            .onChange(of: draft) { _, newValue in
                guard let model = editingModel else { return }
                commitTask?.cancel()
                commitTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    store.upsertChannelModelRate(ChannelModelRate(channelID: channel.id, model: model, rate: newValue))
                    SoundCenter.shared.select()
                }
            }
            .onDisappear { flush() }
        }
    }

    // MARK: - 优先级说明

    private var priorityCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "生效优先级", systemImage: "arrow.down.forward.circle.fill", color: Theme.brandCyan)
                CheckRow(
                    title: "① 渠道 × 模型",
                    subtitle: "本页设定的独立倍率，优先级最高（one-api ability）",
                    systemImage: "1.circle.fill",
                    tint: Theme.brandCyan
                )
                CheckRow(
                    title: "② 全局模型倍率",
                    subtitle: "「模型」页里按模型名统一设定的倍率",
                    systemImage: "2.circle.fill",
                    tint: Theme.info
                )
                CheckRow(
                    title: "③ 渠道倍率",
                    subtitle: "渠道编辑器里的兜底倍率（当前 \(String(format: "%.1f", live.modelRate))×）",
                    systemImage: "3.circle.fill",
                    tint: Theme.brandPurple
                )
                Text("同一个模型可以在同一条渠道上单独定价。删除某条设置后，该模型回落到全局模型倍率，再回落到渠道倍率。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 模型列表

    private var modelsCard: some View {
        GlassCard(padding: Theme.Space.md) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "模型倍率", systemImage: "percent", color: Theme.brandBlue) {
                    Text("\(overrideCount) / \(models.count) 已单独设定")
                        .font(Theme.mono(.caption2))
                        .foregroundStyle(.secondary)
                }
                if models.isEmpty {
                    EmptyStateView(
                        systemImage: "square.stack.3d.up.slash",
                        title: "这个渠道还没有模型",
                        message: "先在渠道编辑器里添加模型，再来设定独立倍率。"
                    )
                } else {
                    ForEach(models, id: \.self) { model in
                        modelRow(model)
                    }
                    Text("点一行展开迷你编辑；长按已设定的行或点垃圾桶 = 删除独立倍率，回落到全局模型倍率 → 渠道倍率。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                        .padding(.top, Theme.Space.xs)
                }
            }
        }
    }

    private func modelRow(_ model: String) -> some View {
        let rate = effectiveRate(model)
        let isEditing = editingModel == model
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                        .fill(rate.color.opacity(0.18))
                    Image(systemName: rate.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(rate.color)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model)
                        .font(Theme.display(.subheadline, weight: .medium))
                        .lineLimit(1)
                    Text("\(String(format: "%.1f", rate.value))× · 来自\(rate.source)")
                        .font(Theme.mono(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Space.xs)
                if store.channelModelRate(channelID: channel.id, model: model) != nil {
                    Button {
                        resetToDefault(model)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                            .padding(7)
                            .background(Circle().fill(Theme.danger.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除「\(model)」的独立倍率，恢复默认")
                }
                Image(systemName: isEditing ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .onTapGesture { selectRow(model) }
            .onLongPressGesture { resetToDefault(model) }

            if isEditing {
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    HStack(spacing: Theme.Space.sm) {
                        Text("0")
                            .font(Theme.mono(.caption2))
                            .foregroundStyle(.tertiary)
                        Slider(value: $draft, in: 0 ... 20, step: 0.1)
                            .tint(Theme.brandBlue)
                        Text("20")
                            .font(Theme.mono(.caption2))
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: Theme.Space.sm) {
                        Text("渠道 × 模型倍率")
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: Theme.Space.xs)
                        Text("\(String(format: "%.1f", draft))×")
                            .font(Theme.mono(.headline, weight: .bold))
                            .foregroundStyle(Theme.brandCyan)
                    }
                    Stepper(value: $draft, in: 0 ... 20, step: 0.1) {
                        Text("微调 ±0.1×")
                            .font(Theme.display(.caption))
                    }
                    HStack(spacing: Theme.Space.xs) {
                        ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { quick in
                            Button {
                                draft = quick
                                SoundCenter.shared.select()
                            } label: {
                                Text("\(String(format: "%.1f", quick))×")
                                    .font(Theme.mono(.caption2, weight: .semibold))
                                    .padding(.horizontal, Theme.Space.sm)
                                    .padding(.vertical, 5)
                                    .background {
                                        if draft == quick {
                                            Capsule().fill(Theme.brandGradient)
                                        } else {
                                            Capsule().fill(.ultraThinMaterial)
                                        }
                                    }
                                    .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
                                    .foregroundStyle(draft == quick ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - 读写

    /// 当前生效倍率与来源：渠道 × 模型 > 全局模型倍率 > 渠道倍率
    private func effectiveRate(_ model: String) -> (value: Double, source: String, color: Color, symbol: String) {
        if let r = store.channelModelRate(channelID: channel.id, model: model) {
            return (r, "渠道 × 模型", Theme.brandCyan, "1.circle.fill")
        }
        if let r = store.data.modelRates.first(where: { $0.model == model })?.rate {
            return (r, "全局模型倍率", Theme.info, "2.circle.fill")
        }
        return (live.modelRate, "渠道倍率", Theme.brandPurple, "3.circle.fill")
    }

    /// 点行：展开 / 收起迷你编辑器，草稿取当前生效倍率
    private func selectRow(_ model: String) {
        flush()
        if editingModel == model {
            editingModel = nil
            return
        }
        editingModel = model
        draft = effectiveRate(model).value
        SoundCenter.shared.tap()
    }

    /// 立即落盘正在编辑的倍率（防止关闭 sheet 时丢最后一次拖动）
    private func flush() {
        commitTask?.cancel()
        commitTask = nil
        guard let model = editingModel else { return }
        store.upsertChannelModelRate(ChannelModelRate(channelID: channel.id, model: model, rate: draft))
    }

    /// 删除独立倍率 → 回落到「全局模型倍率 → 渠道倍率」
    private func resetToDefault(_ model: String) {
        guard store.channelModelRate(channelID: channel.id, model: model) != nil else { return }
        commitTask?.cancel()
        commitTask = nil
        store.deleteChannelModelRate(channelID: channel.id, model: model)
        if editingModel == model {
            editingModel = nil
            draft = effectiveRate(model).value
        }
        SoundCenter.shared.success()
    }
}

#Preview {
    NavigationStack {
        ChannelsView()
            .environment(DataStore())
    }
}