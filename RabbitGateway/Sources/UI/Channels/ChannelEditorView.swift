import SwiftUI

/// 渠道编辑器（one-api 新增 / 编辑渠道）：厂商预设、协议、Base URL、
/// 多上游密钥、模型列表（可拉取）、优先级权重、倍率、自动禁用。
///
/// 模型列表接入「模型参数库」（ModelCatalog）：每个模型自动匹配上下文窗口 /
/// 能力 / 公开价格并单行展示，未收录时明确提示；可一键「按参数库填入倍率」把参数库
/// 算出的倍率写进模型倍率表，无需手填。
struct ChannelEditorView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State var draft: Channel
    private let engine = GatewayEngine.shared

    @State private var newModel = ""
    @State private var newKey = ""
    @State private var showKeys = false
    @State private var fetchLoading = false
    @State private var fetchMessage: String?
    @State private var testLoading = false
    @State private var testMessage: String?

    private var isNew: Bool { store.channel(id: draft.id) == nil }

    init(channel: Channel) {
        _draft = State(initialValue: channel)
    }

    private var baseURLValid: Bool {
        draft.baseURL.trimmingCharacters(in: .whitespaces).hasPrefix("http")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // 基本信息
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "基本信息", systemImage: "building.2.fill", color: Theme.brandBlue)

                            formRow(title: "渠道名称") {
                                TextField("例如：DeepSeek 免费额度", text: $draft.name)
                                    .font(Theme.display(.subheadline))
                                    .autocorrectionDisabled()
                            }

                            formRow(title: "厂商") {
                                Menu {
                                    ForEach(ChannelVendor.allCases) { vendor in
                                        Button {
                                            selectVendor(vendor)
                                        } label: {
                                            if draft.vendor == vendor {
                                                Label(vendor.rawValue, systemImage: "checkmark")
                                            } else {
                                                Text(vendor.rawValue)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: Theme.Space.sm) {
                                        Image(systemName: draft.vendor.symbol)
                                            .foregroundStyle(draft.vendor.brandColor)
                                        Text(draft.vendor.rawValue)
                                            .font(Theme.display(.subheadline, weight: .medium))
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("上游协议：\(draft.vendor.proto.rawValue)")
                                    .font(Theme.display(.caption, weight: .semibold))
                                    .foregroundStyle(Theme.brandCyan)
                                Text(draft.vendor.proto.detail)
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }

                            formRow(title: "Base URL") {
                                VStack(alignment: .leading, spacing: 4) {
                                    TextField(draft.vendor.defaultBaseURL, text: $draft.baseURL)
                                        .font(Theme.display(.subheadline))
                                        .keyboardType(.URL)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                    if !baseURLValid {
                                        Text("请填写完整地址（http/https），留空则使用厂商默认地址。")
                                            .font(Theme.display(.caption2))
                                            .foregroundStyle(Theme.warning)
                                    }
                                }
                            }

                            formRow(title: "分组") {
                                Menu {
                                    ForEach(store.data.groups, id: \.id) { group in
                                        Button {
                                            draft.group = group.name
                                        } label: {
                                            if draft.group == group.name {
                                                Label("\(group.name)（\(String(format: "%.1f", group.rate))×）", systemImage: "checkmark")
                                            } else {
                                                Text("\(group.name)（\(String(format: "%.1f", group.rate))×）")
                                            }
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Text(draft.group)
                                            .font(Theme.display(.subheadline, weight: .medium))
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            Stepper("优先级 \(draft.priority)（越小越优先）", value: $draft.priority, in: 0 ... 10)
                                .font(Theme.display(.caption))
                            Stepper("负载权重 \(draft.weight)（0 = 顺序）", value: $draft.weight, in: 0 ... 100)
                                .font(Theme.display(.caption))
                            Stepper(value: $draft.modelRate, in: 0 ... 20, step: 0.1) {
                                Text("渠道倍率 \(String(format: "%.1f", draft.modelRate))×")
                                    .font(Theme.display(.caption))
                            }

                            Toggle(isOn: $draft.autoDisableOnFailure) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("失败自动禁用")
                                        .font(Theme.display(.subheadline))
                                    Text("连续失败 \(store.data.settings.autoDisableThreshold) 次后自动关闭该渠道")
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tint(Theme.brandBlue)
                        }
                    }

                    // 上游密钥
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "上游密钥", systemImage: "key.fill", color: Theme.brandPurple) {
                                Text("\(draft.keys.filter(\.enabled).count)/\(draft.keys.count)")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }

                            if draft.keys.isEmpty {
                                Text("尚未添加密钥。同一渠道可添加多个密钥，请求时自动轮转。")
                                    .font(Theme.display(.caption))
                                    .foregroundStyle(.secondary)
                            }

                            ForEach($draft.keys) { $key in
                                HStack(spacing: Theme.Space.sm) {
                                    Toggle("", isOn: $key.enabled)
                                        .labelsHidden()
                                        .tint(Theme.brandBlue)
                                    Text(showKeys ? key.value : maskKey(key.value))
                                        .font(.system(.footnote, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button {
                                        showKeys.toggle()
                                    } label: {
                                        Image(systemName: showKeys ? "eye.slash" : "eye")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    Button(role: .destructive) {
                                        draft.keys.removeAll { $0.id == key.id }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.danger)
                                    }
                                }
                            }

                            HStack(spacing: Theme.Space.sm) {
                                TextField("sk-… 粘贴上游 API Key", text: $newKey)
                                    .font(.system(.footnote, design: .monospaced))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                Button {
                                    addKey()
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(Theme.brandBlue)
                                }
                                .disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                    }

                    // 模型列表（接入「模型参数库」：上下文 / 能力 / 价格自动匹配）
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "模型列表", systemImage: "cpu", color: Theme.brandCyan) {
                                HStack(spacing: Theme.Space.sm) {
                                    Text("参数库 \(ModelCatalog.all.count) 个")
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.secondary)
                                    Button {
                                        Task { await fetchModels() }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if fetchLoading { ProgressView().scaleEffect(0.7) }
                                            Image(systemName: "arrow.down.circle")
                                            Text("从上游拉取")
                                                .font(Theme.display(.caption2, weight: .medium))
                                        }
                                    }
                                    .disabled(fetchLoading)
                                }
                            }

                            if draft.models.isEmpty {
                                Text("尚未添加模型。可手动填写，或点击「从上游拉取」；填入后自动匹配模型参数库的上下文 / 能力 / 价格。")
                                    .font(Theme.display(.caption))
                                    .foregroundStyle(.secondary)
                            }

                            // 已添加的模型：chip + 参数库参数行（未收录时提示）
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                ForEach(draft.models, id: \.self) { model in
                                    modelBlock(model)
                                }
                            }

                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                HStack(spacing: Theme.Space.sm) {
                                    TextField("输入模型名，自动匹配上下文/能力/价格", text: $newModel)
                                        .font(Theme.display(.caption))
                                        .autocorrectionDisabled()
                                        .textInputAutocapitalization(.never)
                                    Button {
                                        addModel()
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 20))
                                            .foregroundStyle(Theme.brandCyan)
                                    }
                                    .disabled(trimmedNewModel.isEmpty)
                                }

                                // 边输入边预览匹配结果
                                if !trimmedNewModel.isEmpty {
                                    if let matched = spec(of: trimmedNewModel) {
                                        Text("已匹配参数库：\(summary(of: matched))")
                                            .font(Theme.mono(.caption2))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else {
                                        Text("参数库未收录该模型，仍可手动添加。")
                                            .font(Theme.mono(.caption2))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            if let fetchMessage {
                                Text(fetchMessage)
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // 测试与备注
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "测试与备注", systemImage: "stethoscope", color: Theme.success)

                            Button {
                                Task { await runTest() }
                            } label: {
                                HStack(spacing: Theme.Space.sm) {
                                    if testLoading { ProgressView().scaleEffect(0.8) }
                                    Image(systemName: "paperplane.fill")
                                    Text("发送 one-api 测试提示词")
                                        .font(Theme.display(.subheadline, weight: .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(GlassButtonStyle(compact: true))
                            .disabled(!baseURLValid || draft.models.isEmpty || testLoading)

                            if let testMessage {
                                Text(testMessage)
                                    .font(Theme.display(.caption))
                                    .foregroundStyle(.secondary)
                            }

                            formRow(title: "备注") {
                                TextField("可选", text: $draft.note, axis: .vertical)
                                    .font(Theme.display(.caption))
                                    .lineLimit(2 ... 4)
                            }
                        }
                    }

                    // 保存
                    VStack(spacing: Theme.Space.sm) {
                        Button {
                            save()
                        } label: {
                            Text(isNew ? "创建渠道" : "保存修改")
                                .font(Theme.display(.headline))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!baseURLValid)

                        if !isNew {
                            Button(role: .destructive) {
                                store.deleteChannel(id: draft.id)
                                SoundCenter.shared.warning()
                                dismiss()
                            } label: {
                                Text("删除渠道")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                    .padding(.top, Theme.Space.xs)
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isNew ? "新增渠道" : "编辑渠道")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .disabled(!baseURLValid)
                }
            }
        }
    }

    // MARK: - 片段

    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func maskKey(_ key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: key.count) }
        return key.prefix(6) + "…" + key.suffix(4)
    }

    // MARK: - 模型参数库（自动匹配，无需手填）

    /// 输入框当前文本（去空白）
    private var trimmedNewModel: String {
        newModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从「模型参数库」匹配该模型的公开参数；未收录返回 nil。
    /// vendorHint 传当前渠道厂商，用于同名模型的厂商消歧。
    private func spec(of model: String) -> ModelSpec? {
        ModelCatalog.lookup(model: model, vendorHint: draft.vendor.rawValue)
    }

    /// 参数行单行小字：`上下文 128K · 视觉·工具 · $2.50/$10.00 per M`
    /// - 上下文 / 最大输出为 0 时省略对应段；价格为 0 显示「免费/未公布」。
    private func summary(of spec: ModelSpec) -> String {
        var parts: [String] = []
        if spec.contextK > 0 { parts.append("上下文 \(spec.contextK)K") }
        if spec.maxOutputK > 0 { parts.append("最大输出 \(spec.maxOutputK)K") }
        let capabilities = spec.capabilities.map(\.rawValue).joined(separator: "·")
        if !capabilities.isEmpty { parts.append(capabilities) }
        parts.append(priceText(spec))
        return parts.joined(separator: " · ")
    }

    /// 价格段：都为 0 → 「免费/未公布」；单侧为 0 → 该侧记「免费」。
    private func priceText(_ spec: ModelSpec) -> String {
        if spec.inputPrice == 0 && spec.outputPrice == 0 { return "免费/未公布" }
        if spec.inputPrice == 0 { return String(format: "免费/$%.2f per M", spec.outputPrice) }
        if spec.outputPrice == 0 { return String(format: "$%.2f/免费 per M", spec.inputPrice) }
        return String(format: "$%.2f/$%.2f per M", spec.inputPrice, spec.outputPrice)
    }

    /// 单个模型：chip（删除）+「按参数库填入倍率」+ 参数库自动匹配到的参数行。
    private func modelBlock(_ model: String) -> some View {
        let matched = spec(of: model)
        let currentRate = store.data.modelRates.first { $0.model == model }?.rate
        let tint: Color = matched == nil ? Color.secondary : Theme.brandPurple

        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                // 模型 chip
                HStack(spacing: 4) {
                    Text(model)
                        .font(Theme.display(.caption2))
                        .lineLimit(1)
                    Button {
                        draft.models.removeAll { $0 == model }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.brandCyan.opacity(0.14)))
                .overlay(Capsule().stroke(Theme.brandCyan.opacity(0.3), lineWidth: 1))

                Spacer(minLength: Theme.Space.xs)

                // 按参数库填入倍率：用参数库算出的倍率写进模型倍率表；未收录时置灰
                Button {
                    fillRateFromCatalog(model)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10, weight: .semibold))
                        Text("按参数库填入倍率")
                            .font(Theme.display(.caption2, weight: .medium))
                        if let currentRate {
                            Text(String(format: "%.2f×", currentRate))
                                .font(Theme.mono(.caption2))
                        }
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, Theme.Space.sm)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(tint.opacity(0.14)))
                    .overlay(Capsule().stroke(tint.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(matched == nil)
                .fixedSize(horizontal: true, vertical: false)
            }

            // 参数行（未匹配到参数库时明确提示）
            Text(matched.map { summary(of: $0) } ?? "未收录参数")
                .font(Theme.mono(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, Theme.Space.xs)
        }
    }

    /// 「按参数库填入倍率」：把参数库按补全倍率算出的模型倍率写入倍率表，触觉确认。
    private func fillRateFromCatalog(_ model: String) {
        guard let matched = spec(of: model) else { return }
        let rate = ModelCatalog.autoRate(matched, completionRatio: store.data.settings.completionRatio)
        var entry = ModelRate(model: model, rate: rate, note: "参数库自动填入")
        // 一个模型只保留一条倍率：已有条目就地更新
        if let existing = store.data.modelRates.first(where: { $0.model == model }) {
            entry.id = existing.id
        }
        store.upsertModelRate(entry)
        SoundCenter.shared.success()
    }

    // MARK: - 动作

    private func selectVendor(_ vendor: ChannelVendor) {
        let oldVendor = draft.vendor
        draft.vendor = vendor
        // 地址为空或仍是上一个厂商的默认地址时，跟随厂商自动填充
        if draft.baseURL.isEmpty || draft.baseURL == oldVendor.defaultBaseURL {
            draft.baseURL = vendor.defaultBaseURL
        }
        if !draft.keys.isEmpty {
            draft.keys.removeAll()
        }
    }

    private func addKey() {
        let value = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        draft.keys.append(ChannelKey(value: value))
        newKey = ""
    }

    private func addModel() {
        let value = trimmedNewModel
        guard !value.isEmpty, !draft.models.contains(value) else { return }
        draft.models.append(value)
        newModel = ""
    }

    private func fetchModels() async {
        guard baseURLValid, !draft.keys.isEmpty else {
            fetchMessage = "需要先填写 Base URL 与至少一个密钥。"
            return
        }
        fetchLoading = true
        defer { fetchLoading = false }
        do {
            let list = try await engine.fetchModels(channel: draft)
            let fresh = list.filter { !draft.models.contains($0) }
            draft.models += fresh
            // 拉到的模型同样走参数库自动匹配，这里汇总匹配情况
            let matched = draft.models.filter { spec(of: $0) != nil }.count
            fetchMessage = "从上游拉取到 \(list.count) 个模型（新增 \(fresh.count) 个），其中 \(matched)/\(draft.models.count) 个已匹配参数库。"
        } catch {
            fetchMessage = error.localizedDescription
        }
    }

    private func runTest() async {
        guard !draft.models.isEmpty else { return }
        testLoading = true
        defer { testLoading = false }
        SoundCenter.shared.send()
        let name = draft.name.isEmpty ? draft.vendor.rawValue : draft.name
        let result = await engine.testChannel(draft, store: store, model: draft.models.first)
        draft.lastTestedAt = Date()
        draft.lastTestOK = result.ok
        draft.lastLatencyMs = result.latencyMs
        testMessage = (result.ok ? "✓ \(name)：\(result.message)" : "✗ \(result.message)") + (result.models.isEmpty ? "" : "，检测到 \(result.models.count) 个上游模型")
    }

    private func save() {
        upsertChannel(draft)
        SoundCenter.shared.success()
        dismiss()
    }

    private func upsertChannel(_ channel: Channel) {
        store.upsertChannel(channel)
    }
}

#Preview {
    ChannelEditorView(channel: Channel())
        .environment(DataStore())
}