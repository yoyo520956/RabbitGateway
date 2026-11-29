import SwiftUI

// ============================================================================
// 试式调试页：one-api「在线演示 / 渠道测试」的 iPhone 本地移植。
// 请求完整走本地网关引擎（GatewayEngine）：渠道选择与负载均衡 →
// 密钥轮转 / 失败重试 / 故障转移 → 计费记账 → 日志，与「渠道测试」同一条链路。
// 无服务端、无登录：本地单账户 + 本地令牌表即可试式。
//
// 本轮增强「错误恢复的全程痕迹」：免费 API 崩掉的时候，用户要能一眼看懂
// 引擎刚才做了什么（换 Key / 换渠道 / 退避重试），别只看到一句「请求失败」。
//   - 「调用痕迹」卡：把 ChatOutcome.attempts 的每次尝试按时间线逐行渲染
//     （序号圆点 + 渠道名 + vendor + Key 尾号 + 状态码 + FailureKind 标签
//     + 耗时 + 失败原因），标签按失败类型着色，成功行绿色。
//   - 自动切换徽章：attempts 超过 1 次时，在输出卡顶部显示
//     「自动切换 N 次 · 重试 M 次」。
//   - 渠道冷却提示：本轮失败过的渠道若因容量 / 网络失败进入冷却，
//     依据 settings.cooldownMinutes 与 channel.cooldownUntil 展示剩余时间。
//   - 流式中途失败：outcome.partialError 非空时，在完成卡给出一行橙色警示。
//   - 失败路径：引擎抛错前不会给出 outcome，所以只显示错误卡 +
//     引导去「日志」页查看完整痕迹（日志的 attempts 记录每一次尝试）。
//
// 本轮增强「模型参数库自动匹配」（只依赖 ModelCatalog.lookup 这一个契约）：
//   - 模型选择 Menu 的每个选项下方给出一行参数摘要：
//     「128K · 视觉·工具调用 · $2.50/$10.00」；未收录的模型标注「未收录参数」。
//   - 当前选中模型在表单区显示一行参数卡（glassRow）：上下文窗口、最大输出、
//     能力标签（TagChip 用 ModelCapability.rawValue）、输入 / 输出价格、
//     note 备注（没有就不显示）。contextK = 0 显示「未公布」；
//     价格为 0 显示「免费/未公布」。数值一律 Theme.mono(.caption2)。
//   - 模型用途自动识别：能力含 向量 / 重排 / 绘图 / 视频 / 音频 且不含 对话
//     → 发送按钮旁给醒目提示「该模型不是对话模型，调试会失败」；含 视觉 →
//     提示「该模型支持视觉，但目前调试仅文本输入」；含 推理 → 能力标签用
//     推理色（Theme.warning）。
//   - 完成卡追加一行小字「模型：xxx（上下文 128K）」（匹配到参数库时才出现）。
//
// 本轮增强「端点选择器」（对标 new-api 的非 chat 端点试调）：
//   - 表单区新增「端点」Menu，选项直接来自 EndpointKind.allCases（名称用
//     EndpointKind.rawValue），新增端点自动纳入，无需再改这里：
//     对话 / 向量 / 绘图 / Responses。
//   - 发送分支：.chat 走原有 chat / chatStream；.embeddings / .images /
//     .responses 走 GatewayEngine.genericCall（与 .chat 同一函数，按 endpoint
//     分流；anthropic / gemini 上游协议会拿到「该上游协议暂不支持此端点」）。
//   - 输入框 placeholder 随端点切换：.responses 给「输入内容（Responses API
//     的 input）」，其余端点各有对应文案。
//   - 结果区：非 chat 端点用 GenericOutcome 渲染（摘要 + 延迟 + 渠道 + 字节
//     数），不计费、但同样写日志；.chat 仍用 ChatOutcome 完成卡。
// ============================================================================

struct RelayTesterView: View {
    @Environment(DataStore.self) private var store

    private static let channelsRoute = "channels"

    // MARK: - 表单状态
    @State private var selectedModel = ""
    @State private var selectedChannelID: UUID? = nil          // nil = 自动负载均衡
    @State private var selectedGroup = "default"
    @State private var selectedTokenID: UUID? = nil            // nil = 不使用令牌
    @State private var selectedEndpoint: EndpointKind = .chat   // 端点：对话 / 向量 / 绘图 / Responses
    @State private var prompt = ""
    @State private var systemPrompt = ""
    @State private var showSystemPrompt = false

    /// 提示词库 sheet 是否展示
    @State private var showingPromptLibrary = false
    @State private var streamMode = true

    // MARK: - 运行状态
    @State private var runTask: Task<Void, Never>?
    @State private var phase: Phase = .idle
    @State private var output = ""
    @State private var errorMessage: String?
    @State private var outcome: ChatOutcome?
    @State private var currentChannelName: String?
    @State private var currentVendor: ChannelVendor = .custom
    @State private var usedQuotaBefore = 0.0
    @State private var consumedQuota: Double?
    @State private var livePromptTokens = 0
    @State private var liveCompletionTokens = 0
    @State private var genericResult: GenericOutcome?      // 非 chat 端点（向量 / 绘图 / Responses）的结果
    @State private var blink = false
    @State private var route: [String] = []

    /// 本轮实际发送的模型（完成卡展示「模型：xxx（上下文 N K）」用；
    /// 发送后用户再改选择器也不会串改结果卡）
    @State private var sentModel = ""

    // MARK: - 运行阶段

    private enum Phase: Equatable {
        case idle, running, finished, failed, cancelled
    }

    private var statusText: String {
        switch phase {
        case .idle: return "待发送"
        case .running: return "请求中"
        case .finished: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private var statusColor: Color {
        switch phase {
        case .idle, .running: return Theme.info
        case .finished: return Theme.success
        case .failed: return Theme.danger
        case .cancelled: return Theme.warning
        }
    }

    // MARK: - 数据派生

    private struct ModelOption: Identifiable, Hashable {
        var model: String
        var count: Int
        var id: String { model }
    }

    /// 启用渠道的模型并集（去重排序）+ 每个模型的启用渠道数
    private var modelOptions: [ModelOption] {
        var set = Set<String>()
        for channel in store.data.channels where channel.enabled {
            set.formUnion(channel.models)
        }
        return set.sorted().map { model in
            ModelOption(
                model: model,
                count: store.data.channels.filter { $0.enabled && $0.models.contains(model) }.count
            )
        }
    }

    private var usableTokens: [Token] { store.data.tokens.filter(\.isUsable) }

    private var selectedToken: Token? { usableTokens.first { $0.id == selectedTokenID } }

    /// 当前分组中、支持所选模型的启用渠道（引擎 candidateChannels 的筛选口径）
    private var channelsForModel: [Channel] {
        store.data.channels
            .filter { $0.enabled && $0.models.contains(selectedModel) && $0.group == selectedGroup }
            .sorted { a, b in
                a.priority != b.priority ? a.priority < b.priority : a.createdAt < b.createdAt
            }
    }

    private var selectedChannel: Channel? { channelsForModel.first { $0.id == selectedChannelID } }

    private var canSend: Bool {
        !selectedModel.isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !channelsForModel.isEmpty
    }

    private var sendHint: String? {
        guard !modelOptions.isEmpty, channelsForModel.isEmpty else { return nil }
        return "分组「\(selectedGroup)」下没有支持「\(selectedModel)」的启用渠道，换个分组或模型试试。"
    }

    private var plannedChannelName: String {
        if let channel = selectedChannel {
            return channel.name.isEmpty ? channel.vendor.rawValue : channel.name
        }
        return "自动负载均衡"
    }

    private var displayedChannelName: String { currentChannelName ?? plannedChannelName }

    private var displayedVendor: ChannelVendor {
        currentChannelName != nil ? currentVendor : (selectedChannel?.vendor ?? .custom)
    }

    private var tokenSubtitle: String {
        guard let token = selectedToken else { return "本地令牌表，无需登录" }
        let quota = token.unlimitedQuota ? "无限额度" : "剩余 \(Theme.formatQuota(token.remainQuota, inUSD: store.data.settings.quotaInUSD))"
        return "\(quota) · \(token.group) 组"
    }

    // MARK: - 端点选择（对话 / 向量 / 绘图 / Responses）

    /// 是否非 chat 端点（向量 / 绘图 / Responses）：走 genericCall，不计费
    private var isGenericEndpoint: Bool { selectedEndpoint != .chat }

    /// 端点名称展示（EndpointKind.rawValue，与 Menu、痕迹、日志同源）
    private var endpointTitle: String { selectedEndpoint.rawValue }

    /// 端点副标题：说明这一端点实际打到的上游路径与限制
    private var endpointSubtitle: String {
        switch selectedEndpoint {
        case .chat: return "对话补全（/chat/completions），计费 + 日志同链路"
        case .embeddings: return "向量（/embeddings），不计费"
        case .images: return "绘图（/images/generations），不计费"
        case .responses: return "Responses（/responses），不计费"
        }
    }

    /// 端点对应的 SF Symbol（Menu 行与表单行共用）
    private func endpointSymbol(_ endpoint: EndpointKind) -> String {
        switch endpoint {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .embeddings: return "square.stack.3d.up"
        case .images: return "photo.fill"
        case .responses: return "text.badge.star"
        }
    }

    /// 端点强调色（与 capabilityColor 同一套主题色）
    private func endpointTint(_ endpoint: EndpointKind) -> Color {
        switch endpoint {
        case .chat: return Theme.brandCyan
        case .embeddings: return Theme.brandMint
        case .images: return Theme.brandPink
        case .responses: return Theme.brandPurple
        }
    }

    /// 输入框占位文案：Responses 用 OpenAI Responses API 的 input 口径
    private var promptPlaceholder: String {
        switch selectedEndpoint {
        case .chat: return "给兔子网关发一条消息，例如：用一句话解释什么是中继网关"
        case .embeddings: return "输入要向量化的文本（/embeddings 的 input）"
        case .images: return "输入绘图提示词（/images/generations 的 prompt）"
        case .responses: return "输入内容（Responses API 的 input）"
        }
    }

    /// 发送按钮附带的端点提示（非 chat 端点说明「不计费但写日志」）
    private var endpointHint: String? {
        guard isGenericEndpoint else { return nil }
        return "「\(selectedEndpoint.rawValue)」端点只发一次请求、不重试不换渠道，不计费但会写日志。"
    }

    // MARK: - 模型参数库（ModelCatalog 自动匹配）

    /// 模型匹配的厂商提示：优先当前选中渠道的 vendor；取不到时退到
    /// 「当前分组内支持该模型的第一个启用渠道」，都没有就是 nil。
    private func vendorHint(for model: String) -> String? {
        if let channel = selectedChannel, channel.models.contains(model) {
            return channel.vendor.rawValue
        }
        let fallback = store.data.channels
            .filter { $0.enabled && $0.models.contains(model) && $0.group == selectedGroup }
            .sorted { a, b in
                a.priority != b.priority ? a.priority < b.priority : a.createdAt < b.createdAt
            }
            .first
        return fallback?.vendor.rawValue
    }

    /// 任意一个模型在参数库里的记录（未收录返回 nil）
    private func spec(of model: String) -> ModelSpec? {
        guard !model.isEmpty else { return nil }
        return ModelCatalog.lookup(model: model, vendorHint: vendorHint(for: model))
    }

    /// 当前选中模型在参数库里的记录
    private var selectedSpec: ModelSpec? { spec(of: selectedModel) }

    /// 本轮发送模型在参数库里的记录（完成卡用）
    private var sentSpec: ModelSpec? { spec(of: sentModel) }

    /// 上下文窗口文案：0 = 未公布
    private func contextText(_ spec: ModelSpec) -> String {
        spec.contextK > 0 ? "\(spec.contextK)K" : "未公布"
    }

    /// 最大输出文案：0 = 未公布
    private func maxOutputText(_ spec: ModelSpec) -> String {
        spec.maxOutputK > 0 ? "\(spec.maxOutputK)K" : "未公布"
    }

    /// 价格文案：两边都是 0 → 「免费/未公布」；某一边是 0 → 「免费」
    private func priceText(_ spec: ModelSpec) -> String {
        if spec.inputPrice == 0 && spec.outputPrice == 0 { return "免费/未公布" }
        let input = spec.inputPrice == 0 ? "免费" : String(format: "$%.2f", spec.inputPrice)
        let output = spec.outputPrice == 0 ? "免费" : String(format: "$%.2f", spec.outputPrice)
        return "\(input)/\(output)"
    }

    /// 能力标签文案（中文 rawValue 用「·」连接；超过 4 个截断，避免菜单行过长）
    private func capabilitySummary(_ spec: ModelSpec) -> String {
        let names = spec.capabilities.map(\.rawValue)
        if names.isEmpty { return "能力未标注" }
        if names.count > 4 { return names.prefix(4).joined(separator: "·") + "…" }
        return names.joined(separator: "·")
    }

    /// 模型选择 Menu 里每个选项的参数摘要行
    private func specSummary(_ spec: ModelSpec) -> String {
        "\(contextText(spec)) · \(capabilitySummary(spec)) · \(priceText(spec))"
    }

    /// 能力标签的着色：推理用推理色，其余按能力分主题色
    private func capabilityColor(_ capability: ModelCapability) -> Color {
        switch capability {
        case .thinking: return Theme.warning          // 推理色
        case .chat: return Theme.brandCyan
        case .vision: return Theme.brandPurple
        case .tools: return Theme.brandBlue
        case .longContext: return Theme.info
        case .audio: return Theme.brandPink
        case .image: return Theme.brandPink
        case .video: return Theme.brandPurple
        case .embedding: return Theme.brandMint
        case .rerank: return Theme.brandMint
        }
    }

    /// 能力标签（流式排列：放得下一行就一行，放不下按 3 个一行折行）
    private func capabilityTags(_ capabilities: [ModelCapability]) -> some View {
        let chunks = chunked(capabilities, size: 3)
        return ViewThatFits(in: .horizontal) {
            capabilityChips(capabilities)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ForEach(chunks.indices, id: \.self) { index in
                    capabilityChips(chunks[index])
                }
            }
        }
    }

    private func capabilityChips(_ capabilities: [ModelCapability]) -> some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(capabilities, id: \.self) { capability in
                TagChip(text: capability.rawValue, color: capabilityColor(capability))
            }
        }
    }

    private func chunked<Item>(_ items: [Item], size: Int) -> [[Item]] {
        guard size > 0 else { return items.isEmpty ? [] : [items] }
        guard !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: size).map {
            Array(items[$0 ..< min($0 + size, items.count)])
        }
    }

    // MARK: - 模型用途自动识别（非对话模型 / 视觉模型提示）

    /// 发送按钮旁的用途提示：醒目（会失败）在前，弱提示（仅文本输入）在后
    private struct CapabilityNote: Identifiable {
        let id = UUID()
        var text: String
        var symbol: String
        var color: Color
        var prominent: Bool
    }

    private var capabilityNotes: [CapabilityNote] {
        guard let spec = selectedSpec else { return [] }
        let caps = Set(spec.capabilities)
        let nonChat: Set<ModelCapability> = [.embedding, .rerank, .image, .video, .audio]
        var notes: [CapabilityNote] = []
        if !caps.contains(.chat), !caps.isDisjoint(with: nonChat) {
            notes.append(
                CapabilityNote(
                    text: "该模型不是对话模型，调试会失败",
                    symbol: "xmark.octagon.fill",
                    color: Theme.warning,
                    prominent: true
                )
            )
        }
        if caps.contains(.vision) {
            notes.append(
                CapabilityNote(
                    text: "该模型支持视觉，但目前调试仅文本输入",
                    symbol: "eye.fill",
                    color: Theme.info,
                    prominent: false
                )
            )
        }
        return notes
    }

    // MARK: - 调用痕迹（AttemptTrace）派生

    /// 本次调用的全部尝试痕迹。成功路径来自引擎返回的 outcome；
    /// 失败路径引擎直接抛错、没有 outcome（痕迹只落在日志的 attempts 里）。
    private var currentAttempts: [AttemptTrace] {
        outcome?.attempts ?? []
    }

    /// 相邻两次尝试渠道名不同的次数（换渠道 / 故障转移）
    private var channelSwitchCount: Int {
        let attempts = currentAttempts
        guard attempts.count > 1 else { return 0 }
        var switches = 0
        for index in 1 ..< attempts.count where attempts[index].channelName != attempts[index - 1].channelName {
            switches += 1
        }
        return switches
    }

    /// 同一渠道内的重试次数（换 Key 轮转；= 除首次外的尝试数 − 换渠道次数）
    private var retryCount: Int {
        max(0, currentAttempts.count - 1 - channelSwitchCount)
    }

    /// 输出卡顶部的「自动切换 N 次 · 重试 M 次」徽章（超过一次尝试才出现）
    private var switchBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10, weight: .bold))
            Text("自动切换 \(channelSwitchCount) 次 · 重试 \(retryCount) 次")
                .font(Theme.display(.caption2, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.warning)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.warning.opacity(0.16)))
        .overlay(Capsule().stroke(Theme.warning.opacity(0.40), lineWidth: 1))
    }

    /// 渠道冷却提示（容量 / 网络类失败后进入冷却的渠道）
    private struct CooldownNote: Identifiable {
        let id = UUID()
        var channelName: String
        var minutes: Int
    }

    /// 本轮痕迹里失败过、且当前仍处于冷却中的渠道（找不到渠道记录就跳过）
    private var cooldownNotes: [CooldownNote] {
        let attempts = currentAttempts
        guard !attempts.isEmpty else { return [] }
        let now = Date()
        let minutesCap = max(1, store.data.settings.cooldownMinutes)
        var seen = Set<String>()
        var notes: [CooldownNote] = []
        for attempt in attempts where attempt.kind?.isRetriable == true {
            let name = attempt.channelName
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            guard let channel = store.data.channels.first(where: { $0.name == name }) else { continue }
            guard let until = channel.cooldownUntil, until > now else { continue }
            // 剩余分钟按 cooldownUntil 推算，并受设置里的冷却时长约束
            let remaining = Int(ceil(until.timeIntervalSince(now) / 60))
            notes.append(CooldownNote(channelName: name, minutes: max(1, min(minutesCap, remaining))))
        }
        return notes
    }

    // MARK: - 主体

    var body: some View {
        NavigationStack(path: $route) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    DashboardHeroHeader(
                        title: "试式调试",
                        subtitle: "完整走网关引擎 · 选择渠道 / 负载均衡 / 重试 / 计费 / 日志"
                    )

                    formCard
                    sendSection

                    outputCard
                    if !currentAttempts.isEmpty {
                        traceCard
                    }
                    recentCard
                    chainCard

                    Text("对应 one-api 在线试式：模型 / 渠道 / 分组 / 令牌 / 流式均可调，扣费与日志同链路生效。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, Theme.Space.xs)
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationDestination(for: String.self) { destination in
                if destination == Self.channelsRoute {
                    ChannelsView()
                }
            }
            .navigationTitle(Text(L10n.t("nav.relay")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingPromptLibrary = true
                    } label: {
                        Label("插入提示词", systemImage: "text.bubble.fill")
                            .font(Theme.display(.caption))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        clearOutput()
                    } label: {
                        Label("清除", systemImage: "eraser")
                            .font(Theme.display(.caption))
                    }
                    .disabled(output.isEmpty && outcome == nil && errorMessage == nil)
                }
            }
            .sheet(isPresented: $showingPromptLibrary) {
                PromptLibraryView(
                    store: store,
                    onInsert: { preset in
                        // 追加到末尾而不是覆盖：便于把系统提示与用户提示拼在一起
                        prompt = prompt.isEmpty ? preset.content : prompt + "\n\n" + preset.content
                        showingPromptLibrary = false
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .onAppear { reconcileSelection() }
            .onChange(of: modelOptions) { reconcileSelection() }
            .onChange(of: selectedModel) { reconcileSelection() }
            .onChange(of: selectedGroup) { reconcileSelection() }
        }
    }

    // MARK: - 表单区

    private var formCard: some View {
        GlassCard(tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "请求参数", systemImage: "slider.horizontal.3", color: Theme.brandPurple)

                if modelOptions.isEmpty {
                    EmptyStateView(
                        systemImage: "server.rack",
                        title: "还没有可用模型",
                        message: "先去「渠道」页添加一个启用中的渠道并填入模型，再回来试式。",
                        action: { route.append(Self.channelsRoute) },
                        actionTitle: "前往渠道页"
                    )
                } else {
                    endpointMenu
                    modelMenu
                    modelSpecCard
                    channelMenu
                    groupMenu
                    tokenMenu
                    messageEditor
                    systemPromptSection
                    if !isGenericEndpoint {
                        streamToggle
                    }
                }
            }
        }
    }

    /// 端点选择器：选项来自 EndpointKind.allCases（新增端点自动纳入），
    /// 名称展示用 EndpointKind.rawValue；切到非 chat 端点时发送走 genericCall。
    private var endpointMenu: some View {
        formRow(title: "端点") {
            Menu {
                ForEach(EndpointKind.allCases) { endpoint in
                    Button {
                        selectedEndpoint = endpoint
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if selectedEndpoint == endpoint {
                                Image(systemName: "checkmark")
                            }
                            Image(systemName: endpointSymbol(endpoint))
                                .foregroundStyle(endpointTint(endpoint))
                            Text(endpoint.rawValue)
                            Spacer(minLength: 0)
                        }
                    }
                }
            } label: {
                menuLabel(
                    symbol: endpointSymbol(selectedEndpoint),
                    tint: endpointTint(selectedEndpoint),
                    title: endpointTitle,
                    subtitle: endpointSubtitle
                )
            }
        }
    }

    private var modelMenu: some View {
        formRow(title: "模型（来自启用渠道）") {
            Menu {
                ForEach(modelOptions) { option in
                    Button {
                        selectedModel = option.model
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if selectedModel == option.model {
                                Image(systemName: "checkmark")
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: Theme.Space.xs) {
                                    Text(option.model)
                                    if option.count > 0 {
                                        Text("· \(option.count) 个渠道")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                // 模型参数库自动匹配：上下文窗口 · 能力 · 价格
                                if let spec = spec(of: option.model) {
                                    Text(specSummary(spec))
                                        .font(Theme.mono(.caption2))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else {
                                    Text("未收录参数")
                                        .font(Theme.mono(.caption2))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            } label: {
                menuLabel(
                    symbol: "cpu",
                    tint: Theme.brandCyan,
                    title: selectedModel.isEmpty ? "选择模型" : selectedModel,
                    subtitle: modelOptions.first { $0.model == selectedModel }.map { "\($0.count) 个启用渠道支持" } ?? "暂未选择模型"
                )
            }
        }
    }

    /// 当前选中模型的参数卡：上下文窗口 / 最大输出 / 能力标签 / 价格 / 备注
    private var modelSpecCard: some View {
        Group {
            if selectedModel.isEmpty {
                EmptyView()
            } else if let spec = selectedSpec {
                matchedSpecCard(spec)
            } else {
                unmatchedSpecCard
            }
        }
    }

    private func matchedSpecCard(_ spec: ModelSpec) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            // 标题行：参数库 + 规范名 / 厂商
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandPurple)
                Text("模型参数库")
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(Theme.brandPurple)
                Text(spec.model)
                    .font(Theme.mono(.caption2))
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.xs)
                Text(spec.vendor)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // 数值行：上下文窗口 / 最大输出 / 输入输出价格（等宽小字）
            HStack(alignment: .top, spacing: Theme.Space.md) {
                specMetric(
                    title: "上下文窗口",
                    value: contextText(spec),
                    symbol: "arrow.up.left.and.arrow.down.right"
                )
                specMetric(
                    title: "最大输出",
                    value: maxOutputText(spec),
                    symbol: "arrow.up.right"
                )
                Spacer(minLength: 0)
                specMetric(
                    title: "价格 $/1M",
                    value: priceText(spec),
                    symbol: "dollarsign.arrow.circlepath"
                )
            }

            // 能力标签（用途标注）
            if !spec.capabilities.isEmpty {
                capabilityTags(spec.capabilities)
            }

            // 备注（没有就不显示）
            if let note = spec.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: Theme.Space.xs) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(note)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.tile)
    }

    private var unmatchedSpecCard: some View {
        HStack(alignment: .top, spacing: Theme.Space.xs) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text("模型参数库 · 未收录参数")
                    .font(Theme.display(.caption, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("参数库暂未收录「\(selectedModel)」的公开参数，上下文窗口 / 能力 / 价格请以上游文档为准。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.tile)
    }

    /// 单个数值指标（标题小字 + 等宽数值）
    private func specMetric(title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(title)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(Theme.mono(.caption2, weight: .semibold))
                .foregroundStyle(value == "未公布" || value == "免费/未公布" ? .tertiary : .primary)
                .lineLimit(1)
        }
    }

    private var channelMenu: some View {
        formRow(title: "渠道（当前分组 · 支持该模型）") {
            Menu {
                Button {
                    selectedChannelID = nil
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        if selectedChannelID == nil {
                            Image(systemName: "checkmark")
                        }
                        Text("自动负载均衡（默认）")
                        Text("· \(channelsForModel.count) 个候选")
                            .foregroundStyle(.secondary)
                    }
                }
                if channelsForModel.isEmpty {
                    Text("当前分组下没有支持「\(selectedModel)」的渠道")
                        .foregroundStyle(.secondary)
                }
                ForEach(channelsForModel) { channel in
                    Button {
                        selectedChannelID = channel.id
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if selectedChannelID == channel.id {
                                Image(systemName: "checkmark")
                            }
                            Image(systemName: channel.vendor.symbol)
                                .foregroundStyle(channel.vendor.brandColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(channel.name.isEmpty ? channel.vendor.rawValue : channel.name)
                                    .font(Theme.display(.subheadline, weight: .medium))
                                Text("\(channel.vendor.rawValue) · \(channel.group) 组 · 优先级 \(channel.priority) · 权重 \(channel.weight)")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            } label: {
                menuLabel(
                    symbol: "square.stack.3d.up.fill",
                    tint: Theme.brandBlue,
                    title: channelMenuTitle,
                    subtitle: channelMenuSubtitle
                )
            }
            .disabled(channelsForModel.isEmpty)
        }
    }

    private var channelMenuTitle: String {
        if let channel = selectedChannel {
            return channel.name.isEmpty ? channel.vendor.rawValue : channel.name
        }
        return "自动负载均衡（默认）"
    }

    private var channelMenuSubtitle: String {
        if let channel = selectedChannel {
            return "\(channel.vendor.rawValue) · 优先级 \(channel.priority) · 权重 \(channel.weight)"
        }
        return "优先级 + 权重随机，失败自动重试转移"
    }

    private var groupMenu: some View {
        formRow(title: "分组") {
            Menu {
                ForEach(store.data.groups) { group in
                    Button {
                        selectedGroup = group.name
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if selectedGroup == group.name {
                                Image(systemName: "checkmark")
                            }
                            Text("\(group.name)（\(String(format: "%.1f", group.rate))×）")
                        }
                    }
                }
            } label: {
                menuLabel(symbol: "square.grid.2x2.fill", tint: Theme.brandMint, title: selectedGroup, subtitle: "渠道分组与分组倍率")
            }
        }
    }

    private var tokenMenu: some View {
        formRow(title: "令牌") {
            Menu {
                Button {
                    selectedTokenID = nil
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        if selectedTokenID == nil {
                            Image(systemName: "checkmark")
                        }
                        Text("不使用令牌")
                        Text("· 走本地账户")
                            .foregroundStyle(.secondary)
                    }
                }
                if usableTokens.isEmpty {
                    Text("暂不可用的令牌")
                        .foregroundStyle(.secondary)
                }
                ForEach(usableTokens) { token in
                    Button {
                        selectedTokenID = token.id
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if selectedTokenID == token.id {
                                Image(systemName: "checkmark")
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(token.name)
                                    .font(Theme.display(.subheadline, weight: .medium))
                                Text("剩余 \(Theme.formatQuota(token.remainQuota, inUSD: store.data.settings.quotaInUSD)) · \(token.group) 组")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            } label: {
                menuLabel(symbol: "key.fill", tint: Theme.brandPink, title: selectedToken?.name ?? "不使用令牌", subtitle: tokenSubtitle)
            }
        }
    }

    /// 消息输入：多行 TextEditor + 自绘圆角玻璃底 + placeholder
    private var messageEditor: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Text("消息")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                Spacer(minLength: Theme.Space.xs)
                if !prompt.isEmpty {
                    Button {
                        prompt = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            ZStack(alignment: .topLeading) {
                if prompt.isEmpty {
                    Text(promptPlaceholder)
                        .font(Theme.display(.subheadline))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $prompt)
                    .font(Theme.display(.subheadline))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 96, maxHeight: 160)
                    .padding(.horizontal, 4)
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.tile)
    }

    /// 可选「系统提示」折叠 TextField
    private var systemPromptSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Button {
                withAnimation(.spring(duration: 0.28, bounce: 0.3)) {
                    showSystemPrompt.toggle()
                }
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: showSystemPrompt ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                    Text(showSystemPrompt ? "收起系统提示" : "系统提示（可选）")
                        .font(Theme.display(.caption, weight: .medium))
                    Spacer(minLength: Theme.Space.xs)
                    if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        TagChip(text: "已设置", color: Theme.brandMint)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if showSystemPrompt {
                TextField("例如：你是一只严谨的兔子网关助手", text: $systemPrompt)
                    .font(Theme.display(.subheadline))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(Theme.Space.sm)
                    .glassRow(cornerRadius: Theme.Radius.chip)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var streamToggle: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.brandCyan)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("流式响应")
                    .font(Theme.display(.subheadline))
                Text("SSE 打字机实时输出，和非流式走同一条计费链路")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.sm)
            Toggle("", isOn: $streamMode)
                .labelsHidden()
                .tint(Theme.brandBlue)
                .disabled(phase == .running)
        }
    }

    // MARK: - 发送按钮

    private var sendSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Button {
                if phase == .running {
                    stop()
                } else {
                    send()
                }
            } label: {
                HStack(spacing: Theme.Space.sm) {
                    if phase == .running {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text("停止")
                    } else {
                        Image(systemName: "paperplane.fill")
                        Text(canSend && isGenericEndpoint ? "发送（\(selectedEndpoint.rawValue)）" : "发送请求")
                    }
                }
            }
            .buttonStyle(.brandPrimary)
            .disabled(phase != .running && !canSend)

            // 端点提示：非 chat 端点只发一次、不计费
            if let endpointHint {
                HStack(alignment: .top, spacing: Theme.Space.xs) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(endpointTint(selectedEndpoint))
                    Text(endpointHint)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(Theme.Space.xs)
            }

            // 模型用途自动识别提示（非对话模型 / 视觉模型）
            if !isGenericEndpoint {
                ForEach(capabilityNotes) { note in
                    capabilityNoteRow(note)
                }
            }

            if let sendHint {
                Text(sendHint)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    /// 用途提示行：醒目的「会失败」用加粗 + 浓 tint，弱提示用普通小字
    private func capabilityNoteRow(_ note: CapabilityNote) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.xs) {
            Image(systemName: note.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(note.color)
            Text(note.text)
                .font(note.prominent ? Theme.display(.caption, weight: .semibold) : Theme.display(.caption))
                .foregroundStyle(note.prominent ? note.color : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.sm)
        .background(
            note.color.opacity(note.prominent ? 0.14 : 0.10),
            in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(note.color.opacity(note.prominent ? 0.45 : 0.30), lineWidth: 1)
        }
    }

    // MARK: - 输出区

    private var outputCard: some View {
        GlassCard(tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "响应输出", systemImage: "text.bubble.fill", color: Theme.brandCyan) {
                    HStack(spacing: Theme.Space.xs) {
                        // 一次请求里发生过的自动切换 / 重试
                        if currentAttempts.count > 1 {
                            switchBadge
                        }
                        StatusPill(text: statusText, color: statusColor)
                    }
                }

                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: displayedVendor.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(displayedVendor.brandColor)
                    Text(displayedChannelName)
                        .font(Theme.display(.caption, weight: .medium))
                        .lineLimit(1)
                    if isGenericEndpoint {
                        TagChip(text: selectedEndpoint.rawValue, color: endpointTint(selectedEndpoint))
                    }
                    Spacer(minLength: Theme.Space.xs)
                    if phase == .running {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Theme.brandCyan)
                    }
                }

                ScrollView {
                    ScrollViewReader { proxy in
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            outputText
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(Theme.Space.md)
                        .animation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true), value: blink)
                        .onChange(of: output) {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                    }
                }
                .frame(minHeight: 128, maxHeight: 260)
                .glassRow(cornerRadius: Theme.Radius.tile)

                if phase == .running && livePromptTokens + liveCompletionTokens > 0 {
                    Text("已接收 tokens：\(livePromptTokens) 提示 + \(liveCompletionTokens) 补全")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    errorCard(message: errorMessage)

                    // 失败路径没有 outcome：引擎抛错前不返回结果，
                    // 每次尝试的完整痕迹写在本次调用的日志里（日志页可逐条查看）。
                    if phase == .failed {
                        failureTraceHint
                    }
                }

                if let outcome {
                    completionCard(result: outcome)
                }

                // 非 chat 端点（向量 / 绘图 / Responses）结果：GenericOutcome
                if let genericResult {
                    genericResultCard(result: genericResult)
                }
            }
        }
    }

    private var outputText: some View {
        Group {
            if output.isEmpty {
                Text(phase == .running ? "等待上游首个字节…" : "尚未发送请求。选好模型与渠道，写点什么发出去试式。")
                    .font(Theme.display(.subheadline))
                    .foregroundStyle(.tertiary)
            } else {
                (Text(output) + caret)
                    .font(Theme.display(.subheadline))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // 注意：caret 必须是 Text（要和 Text(output) + caret 拼接），
    // 所以用 foregroundColor 而不是 opacity —— 后者会把 Text 变成 some View。
    private var caret: Text {
        guard phase == .running else { return Text("") }
        return Text("▍")
            .foregroundColor(Theme.brandCyan.opacity(blink ? 1 : 0.15))
    }

    /// 失败路径的引导：完整痕迹去「日志」页看
    private var failureTraceHint: some View {
        HStack(alignment: .top, spacing: Theme.Space.xs) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.info)
            VStack(alignment: .leading, spacing: 2) {
                Text("去「日志」页查看完整痕迹")
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(Theme.info)
                Text("这次请求里引擎换了哪个 Key、切到哪个渠道、每次失败的原因，都已写进本次调用的日志（含每次尝试明细）。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.sm)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(Theme.info.opacity(0.40), lineWidth: 1)
        }
    }

    // MARK: - 调用痕迹（时间线）

    private var traceCard: some View {
        GlassCard(tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "调用痕迹", systemImage: "arrow.triangle.branch", color: Theme.brandPurple) {
                    Text("\(currentAttempts.count) 次尝试")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    ForEach(currentAttempts.indices, id: \.self) { index in
                        attemptRow(
                            currentAttempts[index],
                            index: index,
                            isLast: index == currentAttempts.count - 1
                        )
                    }
                }

                ForEach(cooldownNotes) { note in
                    cooldownNoteRow(note)
                }

                Text("引擎每换一次 Key / 切一个渠道 / 退避重试一次，都会记一条痕迹；日志页同步留存全部明细。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// 单次尝试：序号圆点 + 渠道 / vendor / Key 尾号 / 状态码 / 失败类型 / 耗时 / 原因
    private func attemptRow(_ attempt: AttemptTrace, index: Int, isLast: Bool) -> some View {
        let succeeded = attempt.kind == nil
        let accent = attemptAccent(attempt)

        return HStack(alignment: .top, spacing: Theme.Space.sm) {
            // 左侧时间线：序号圆点 + 连接线
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(accent.opacity(0.18))
                    Text("\(index + 1)")
                        .font(Theme.display(.caption2, weight: .bold))
                        .foregroundStyle(accent)
                }
                .frame(width: 22, height: 22)

                if !isLast {
                    Rectangle()
                        .fill(accent.opacity(0.30))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 2)
                }
            }
            .frame(width: 22)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 1)

            // 右侧内容
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Theme.Space.xs) {
                    Text(attempt.channelName.isEmpty ? "未知渠道" : attempt.channelName)
                        .font(Theme.display(.caption, weight: .semibold))
                        .lineLimit(1)
                    if !attempt.vendor.isEmpty {
                        Text(attempt.vendor)
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Theme.Space.xs)
                    Text(attemptStatusText(attempt))
                        .font(Theme.display(.caption2, weight: .semibold))
                        .foregroundStyle(succeeded ? Theme.success : Theme.danger)
                }

                HStack(spacing: Theme.Space.xs) {
                    Text(keySuffixText(attempt))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    TagChip(text: succeeded ? "成功" : (attempt.kind?.rawValue ?? "失败"), color: accent)
                    Spacer(minLength: Theme.Space.xs)
                    Text("\(attempt.latencyMs) ms")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if !attempt.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(attempt.message)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
    }

    /// 一次尝试的强调色：成功绿；失败按 FailureKind（鉴权橙 / 容量红 / 网络蓝 / 其他灰）
    private func attemptAccent(_ attempt: AttemptTrace) -> Color {
        guard let kind = attempt.kind else { return Theme.success }
        switch kind {
        case .keyAuth: return Theme.warning
        case .capacity: return Theme.danger
        case .network: return Theme.info
        case .unknown: return .secondary
        }
    }

    /// 状态码文案：没有状态码说明这一跳没到 HTTP 层（网络 / 超时）
    private func attemptStatusText(_ attempt: AttemptTrace) -> String {
        if let status = attempt.status {
            return "HTTP \(status)"
        }
        return "网络错误"
    }

    /// Key 尾号文案（等宽小字展示）
    private func keySuffixText(_ attempt: AttemptTrace) -> String {
        if attempt.keySuffix.isEmpty || attempt.keySuffix == "—" {
            return "无 Key"
        }
        return "尾号 \(attempt.keySuffix)"
    }

    /// 渠道冷却提示行（成功那次来自的渠道若在本轮失败过并进入冷却，也一并提示）
    private func cooldownNoteRow(_ note: CooldownNote) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.xs) {
            Image(systemName: "snowflake")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(note.channelName) 渠道已进入 \(note.minutes) 分钟冷却")
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                Text("容量 / 网络类失败后自动转入冷却，期间不参与自动选择；冷却结束或手动测试成功即恢复。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.sm)
        .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .stroke(Theme.warning.opacity(0.40), lineWidth: 1)
        }
    }

    /// 非 chat 端点结果卡：GenericOutcome（摘要 + 延迟 + 渠道 + 原始字节数）
    private func genericResultCard(result: GenericOutcome) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            SectionHeader(title: "调用结果", systemImage: "checkmark.seal.fill", color: Theme.success) {
                Text(result.channelName)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Theme.Space.sm),
                    GridItem(.flexible(), spacing: Theme.Space.sm),
                ],
                spacing: Theme.Space.sm
            ) {
                StatTile(title: "耗时", value: "\(result.latencyMs) ms", systemImage: "timer", tint: Theme.brandBlue)
                StatTile(title: "响应字节", value: "\(result.rawBytes) B", systemImage: "doc.fill", tint: Theme.brandPink)
            }

            // 摘要：embeddings 给维度 / 条数，images 给张数与 URL / base64，
            // Responses 给 output_text（或首个 content 块文本）
            HStack(alignment: .top, spacing: Theme.Space.xs) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandCyan)
                Text(result.summary)
                    .font(Theme.display(.caption))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.sm)
            .glassRow(cornerRadius: Theme.Radius.chip)

            HStack(spacing: Theme.Space.xs) {
                TagChip(text: selectedEndpoint.rawValue, color: endpointTint(selectedEndpoint))
                TagChip(text: "已写日志（不计费）", color: Theme.success)
                Spacer(minLength: 0)
            }
        }
        .padding(.top, Theme.Space.xs)
    }

    private func completionCard(result: ChatOutcome) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            SectionHeader(title: "调用结果", systemImage: "checkmark.seal.fill", color: Theme.success) {
                Text(result.vendor.rawValue)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Theme.Space.sm),
                    GridItem(.flexible(), spacing: Theme.Space.sm),
                ],
                spacing: Theme.Space.sm
            ) {
                StatTile(title: "耗时", value: "\(result.latencyMs) ms", systemImage: "timer", tint: Theme.brandBlue)
                StatTile(title: "提示 Tokens", value: "\(result.promptTokens)", systemImage: "text.insert", tint: Theme.brandPurple)
                StatTile(
                    title: result.tokensEstimated ? "补全 Tokens（估算）" : "补全 Tokens",
                    value: "\(result.completionTokens)",
                    systemImage: "text.append",
                    tint: Theme.brandCyan
                )
                StatTile(title: "总计 Tokens", value: "\(result.totalTokens)", systemImage: "number", tint: Theme.info)
            }

            // 模型参数库匹配到的参数：模型名 + 上下文窗口（匹配不到就不显示）
            if let spec = sentSpec {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "cpu")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text("模型：\(spec.model)（上下文 \(contextText(spec))）")
                        .font(Theme.mono(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }

            // 流式输出中途失败：已收到的部分内容仍然保留
            if let partialError = result.partialError, !partialError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: Theme.Space.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.warning)
                    Text("流式输出中途失败：\(partialError)（已保留已收到的部分内容）")
                        .font(Theme.display(.caption))
                        .foregroundStyle(Theme.warning)
                    Spacer(minLength: 0)
                }
                .padding(Theme.Space.sm)
                .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .stroke(Theme.warning.opacity(0.40), lineWidth: 1)
                }
            }

            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "dollarsign.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                Text("本次消耗")
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(Theme.formatQuota(consumedQuota ?? 0, inUSD: store.data.settings.quotaInUSD))
                    .font(Theme.display(.subheadline, weight: .bold))
                    .foregroundStyle(Theme.warning)
            }

            HStack(spacing: Theme.Space.xs) {
                if result.tokensEstimated {
                    TagChip(text: "结果估算", color: Theme.warning)
                }
                TagChip(text: streamMode ? "流式" : "非流式", color: Theme.brandCyan)
                TagChip(text: "已自动扣费记账", color: Theme.success)
                Spacer(minLength: 0)
            }

            Text("扣费与日志由网关引擎按 one-api 公式自动处理，可在「日志」「额度」页复核。")
                .font(Theme.display(.caption2))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, Theme.Space.xs)
    }

    private func errorCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                Text("请求失败")
                    .font(Theme.display(.caption, weight: .semibold))
            }
            .foregroundStyle(Theme.danger)

            Text(message)
                .font(Theme.display(.caption))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.sm)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .stroke(Theme.danger.opacity(0.45), lineWidth: 1)
        }
    }

    // MARK: - 最近调用预览

    private var recentCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "最近调用", systemImage: "clock.arrow.circlepath", color: Theme.info) {
                    Text("最近 5 条")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                let entries = store.logStore.entries.prefix(5)
                if entries.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("暂无调用记录")
                            .font(Theme.display(.subheadline, weight: .medium))
                        Text("发出第一笔请求后，这里会显示模型 / 渠道 / 状态 / 耗时。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Space.sm)
                } else {
                    ForEach(Array(entries)) { entry in
                        recentRow(entry)
                    }
                }
            }
        }
    }

    private func recentRow(_ entry: LogEntry) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Circle()
                .fill(entry.status < 400 ? Theme.success : Theme.danger)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.model.isEmpty ? "—" : entry.model)
                    .font(Theme.display(.caption, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: Theme.Space.xs) {
                    Text(entry.channelName.isEmpty ? "—" : entry.channelName)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if entry.stream {
                        Text("流式")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(Theme.brandCyan)
                    }
                }
            }

            Spacer(minLength: Theme.Space.xs)

            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.status < 400 ? "成功" : "失败 \(entry.status)")
                    .font(Theme.display(.caption2, weight: .semibold))
                    .foregroundStyle(entry.status < 400 ? Theme.success : Theme.danger)
                Text("\(entry.latencyMs) ms · \(entry.date, style: .time)")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
    }

    // MARK: - 链路说明

    private var chainCard: some View {
        GlassCard(tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "调试链路（one-api 映射）", systemImage: "arrow.triangle.branch", color: Theme.brandPurple)
                CheckRow(
                    title: "渠道选择 / 负载均衡",
                    subtitle: "按模型筛选 → 优先级升序 → 同优先级权重随机",
                    systemImage: "server.rack",
                    tint: Theme.brandBlue
                )
                CheckRow(
                    title: "失败重试 / 故障转移",
                    subtitle: "同渠道轮换密钥，失败自动切到下一渠道",
                    systemImage: "arrow.clockwise",
                    tint: Theme.warning
                )
                CheckRow(
                    title: "计费 / 日志",
                    subtitle: "one-api 额度公式自动扣费，日志写入本地 JSONL",
                    systemImage: "dollarsign.arrow.circlepath",
                    tint: Theme.success
                )
                CheckRow(
                    title: "非 chat 端点 / Responses",
                    subtitle: "向量 / 绘图 / Responses 走 genericCall 单次试调，不计费但写日志",
                    systemImage: "square.stack.3d.up",
                    tint: Theme.brandMint
                )
            }
        }
    }

    // MARK: - 片段

    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func menuLabel(symbol: String, tint: Color, title: String, subtitle: String?) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(.subheadline, weight: .medium))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Space.sm)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
    }

    // MARK: - 选择校验

    private func reconcileSelection() {
        if !modelOptions.contains(where: { $0.model == selectedModel }) {
            selectedModel = modelOptions.first?.model ?? ""
        }
        // 端点枚举不可能被外部改坏，这里只兜底「将来新增 case」的情况
        if !EndpointKind.allCases.contains(selectedEndpoint) {
            selectedEndpoint = .chat
        }
        if !store.data.groups.contains(where: { $0.name == selectedGroup }) {
            selectedGroup = store.data.groups.first?.name ?? "default"
        }
        if let id = selectedChannelID, !channelsForModel.contains(where: { $0.id == id }) {
            selectedChannelID = nil
        }
        if let id = selectedTokenID, !usableTokens.contains(where: { $0.id == id }) {
            selectedTokenID = nil
        }
    }

    // MARK: - 动作

    private func send() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !selectedModel.isEmpty else { return }

        // 重置上一轮输出
        output = ""
        errorMessage = nil
        outcome = nil
        genericResult = nil
        consumedQuota = nil
        livePromptTokens = 0
        liveCompletionTokens = 0
        currentChannelName = nil
        sentModel = selectedModel
        usedQuotaBefore = store.data.account.usedQuota
        phase = .running
        blink = true
        SoundCenter.shared.send()

        let model = selectedModel
        let group = selectedGroup
        let endpoint = selectedEndpoint

        // 非 chat 端点（向量 / 绘图 / Responses）：走 genericCall，一次请求不分流
        if endpoint != .chat {
            // genericCall 需要具体渠道：选中了就用选中的，否则取当前分组第一个候选
            guard let channel = selectedChannel ?? channelsForModel.first else {
                phase = .failed
                errorMessage = "分组「\(group)」下没有支持「\(model)」的可用渠道。"
                SoundCenter.shared.failure()
                return
            }
            runTask = Task { @MainActor in
                await runGeneric(endpoint: endpoint, channel: channel, model: model, input: text)
            }
            return
        }

        let channelID = selectedChannelID
        let token = selectedToken
        let streaming = streamMode
        let system = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var messages: [ChatMessage] = []
        if !system.isEmpty {
            messages.append(ChatMessage(role: "system", content: system))
        }
        messages.append(ChatMessage(role: "user", content: text))

        runTask = Task { @MainActor in
            if streaming {
                await runStream(messages: messages, model: model, group: group, channelID: channelID, token: token)
            } else {
                await runOnce(messages: messages, model: model, group: group, channelID: channelID, token: token)
            }
        }
    }

    /// 非 chat 端点（向量 / 绘图 / Responses）：genericCall 单次试调。
    /// anthropic / gemini 上游协议会拿到 GatewayError.transport
    /// 「该上游协议暂不支持此端点」。
    @MainActor
    private func runGeneric(endpoint: EndpointKind, channel: Channel, model: String, input: String) async {
        do {
            let result = try await GatewayEngine.shared.genericCall(
                endpoint: endpoint, channel: channel, model: model, input: input, store: store
            )
            if Task.isCancelled {
                phase = .cancelled
                return
            }
            genericResult = result
            output = result.summary
            currentChannelName = result.channelName
            currentVendor = channel.vendor
            phase = .finished
            blink = false
            runTask = nil
            SoundCenter.shared.success()
            LiveActivityController.shared.finish(ok: true, message: result.summary)
            GatewayWidgetSnapshot.makeSnapshot(from: store).apply(to: store)
        } catch {
            handleFailure(error)
        }
    }

    private func stop() {
        runTask?.cancel()
        runTask = nil
        blink = false
        SoundCenter.shared.warning()
        if phase == .running {
            phase = .cancelled
        }
    }

    private func clearOutput() {
        runTask?.cancel()
        runTask = nil
        output = ""
        errorMessage = nil
        outcome = nil
        genericResult = nil
        consumedQuota = nil
        livePromptTokens = 0
        liveCompletionTokens = 0
        currentChannelName = nil
        sentModel = ""
        phase = .idle
        blink = false
    }

    // MARK: - 请求：流式 / 非流式

    @MainActor
    private func runStream(messages: [ChatMessage], model: String, group: String, channelID: UUID?, token: Token?) async {
        let stream = GatewayEngine.shared.chatStream(
            messages: messages, model: model, group: group, channel: channelID, token: token, store: store
        )
        do {
            for try await event in stream {
                switch event {
                case .channel(let name):
                    currentChannelName = name
                    if let channel = store.data.channels.first(where: { $0.name == name }) {
                        currentVendor = channel.vendor
                    }
                    // 灵动岛：开始 / 故障转移换渠道（重复调用安全：有活动则更新）
                    LiveActivityController.shared.start(
                        model: model, channel: name, contextTokens: livePromptTokens + liveCompletionTokens
                    )
                case .delta(let text):
                    output += text
                    SoundCenter.shared.streamTick()
                case .usage(let promptTokens, let completionTokens):
                    livePromptTokens = promptTokens
                    liveCompletionTokens = completionTokens
                    LiveActivityController.shared.update(contextTokens: promptTokens + completionTokens)
                case .finished(let result):
                    outcome = result
                    currentChannelName = result.channelName
                    currentVendor = result.vendor
                    output = result.text
                    // 无限重试下 attempts 里含每次失败痕迹：重试次数 = 痕迹数 - 1
                    LiveActivityController.shared.update(
                        contextTokens: result.promptTokens + result.completionTokens,
                        retries: max(0, result.attempts.count - 1)
                    )
                }
            }
            finishSuccess()
        } catch {
            handleFailure(error)
        }
    }

    @MainActor
    private func runOnce(messages: [ChatMessage], model: String, group: String, channelID: UUID?, token: Token?) async {
        let presetChannel = channelID.flatMap { id in store.data.channels.first { $0.id == id } }
        LiveActivityController.shared.start(
            model: model, channel: presetChannel?.name ?? "", contextTokens: livePromptTokens + liveCompletionTokens
        )
        do {
            let result = try await GatewayEngine.shared.chat(
                messages: messages, model: model, group: group, channel: channelID, token: token, store: store
            )
            outcome = result
            output = result.text
            finishSuccess()
        } catch {
            handleFailure(error)
        }
    }

    @MainActor
    private func finishSuccess() {
        runTask = nil
        blink = false
        // 取消时流也可能直接静默结束，这里统一按取消处理
        if Task.isCancelled {
            phase = .cancelled
            SoundCenter.shared.warning()
            LiveActivityController.shared.finish(ok: false, message: "已取消")
            return
        }
        phase = .finished
        SoundCenter.shared.success()
        if let outcome {
            currentChannelName = outcome.channelName
            currentVendor = outcome.vendor
        }
        // 灵动岛收尾 + 桌面小组件快照刷新（渠道统计 / 今日请求数都变了）
        LiveActivityController.shared.finish(ok: true, message: "已完成 · \(outcome?.latencyMs ?? 0) ms")
        GatewayWidgetSnapshot.makeSnapshot(from: store).apply(to: store)
        // 引擎已在链路内自动扣费记账，这里只读取账户变化
        consumedQuota = max(0, store.data.account.usedQuota - usedQuotaBefore)
    }

    @MainActor
    private func handleFailure(_ error: Error) {
        runTask = nil
        blink = false
        if Task.isCancelled || error is CancellationError {
            phase = .cancelled
            SoundCenter.shared.warning()
            LiveActivityController.shared.finish(ok: false, message: "已取消")
            return
        }
        phase = .failed
        SoundCenter.shared.failure()
        LiveActivityController.shared.finish(ok: false, message: error.localizedDescription)
        GatewayWidgetSnapshot.makeSnapshot(from: store).apply(to: store)
        errorMessage = error.localizedDescription
    }
}

#Preview {
    RelayTesterView()
        .environment(DataStore())
}