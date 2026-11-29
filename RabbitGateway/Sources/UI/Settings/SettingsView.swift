import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

// ============================================================================
// 兔子网关 · 设置页（对应 one-api「系统设置」）
// 覆盖 one-api option 表里的本地子集：
//   外观（主题 / 额度单位）、网关参数（初始额度 / 网关名称 / 补全倍率 /
//   报警通知 / 公告）、稳定性 · 自动重试与恢复（失败换 Key / 渠道冷却 / 流式切换 /
//   失败重试 / 自动禁用阈值 / 报警 Webhook）、计费方式（倍率 / 表达式 / 缓存折扣）、
//   渠道亲和与降权、敏感词过滤、用户分组与分组倍率（group + group_ratio）、
//   备份与恢复（WebDAV，对齐 Cherry Studio 的 WebDAV 备份）、
//   数据管理（导出 / 重置）、关于（参考项目、MIT、本机存储）。
// 本地、无服务器、无登录：所有改动立即生效并写回本机 gateway-config.json。
// ============================================================================

struct SettingsView: View {
    @Environment(DataStore.self) private var store

    @State private var initialQuotaText = ""
    @State private var newSensitiveWord = ""
    @State private var groupEditor: GroupEditorContext?
    @State private var deleteTarget: ChannelGroup?
    @State private var showingDeleteConfirm = false
    @State private var showingResetConfirm = false
    @State private var alertItem: AlertItem?
    @State private var pickedImage: PhotosPickerItem?
    @State private var pickedVideo: PhotosPickerItem?
    @State private var showingImporter = false

    // MARK: - WebDAV 备份（凭据只写本机 UserDefaults，不进入 gateway-config.json）

    @AppStorage("webdav.server") private var webdavServer = ""
    @AppStorage("webdav.user") private var webdavUser = ""
    /// 密码同样只存本机 UserDefaults（随 App 沙盒删除），仅用于向用户自建 WebDAV 服务器鉴权。
    @AppStorage("webdav.password") private var webdavPassword = ""
    @AppStorage("webdav.path") private var webdavPath = "/RabbitGateway"

    @State private var isTestingWebDAV = false
    @State private var isBackingUp = false
    @State private var isLoadingBackups = false
    @State private var backupItems: [WebDAVBackupItem] = []
    @State private var backupsLoaded = false
    @State private var activeBackupID: String?
    @State private var isRestoring = false

    // MARK: - 设置写入通道

    /// 统一写设置：改哪个字段都走这里，保证「修改即生效 + 落盘」。
    /// DataStore.data 是 private(set)，本文件不改动 DataStore.swift，
    /// 因此以「全量快照 → 改 settings → JSON → importData」完成持久化；
    /// JSONEncoder 与 importData 内 JSONDecoder 的日期策略一致，数据无损往返。
    private func setSettings(_ mutate: (inout Settings) -> Void) {
        var snapshot = store.data
        mutate(&snapshot.settings)
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }
        try? store.importData(payload)
        store.save()
    }

    /// 任意 Settings 字段的双向绑定（Picker / Toggle / Stepper / TextField 通用）。
    private func settingsBinding<V>(_ keyPath: WritableKeyPath<Settings, V>) -> Binding<V> {
        Binding(
            get: { store.data.settings[keyPath: keyPath] },
            set: { newValue in setSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    private var deleteTitle: String {
        deleteTarget.map { "删除分组「\($0.name)」？" } ?? "删除分组？"
    }

    // MARK: - 页面

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    DashboardHeroHeader(title: "设置", subtitle: "one-api 系统设置 · 分组倍率 · 数据管理（本地版）")

                    appearanceCard
                    feedbackCard
                    backgroundCard
                    gatewayCard
                    liveActivityCard
                    stabilityCard
                    billingCard
                    affinityCard
                    sensitiveCard
                    languageCard
                    groupsCard
                    promptLibraryCard
                    webdavBackupCard
                    dataCard
                    backupAutoCard
                    healthCard
                    aboutCard
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(L10n.t("nav.settings")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .sheet(item: $groupEditor) { context in
            GroupEditorSheet(group: context.group)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(deleteTitle, isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("删除分组", role: .destructive) {
                if let group = deleteTarget {
                    store.deleteGroup(id: group.id)
                }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("删除后该分组下的渠道将回到 default 分组。此操作无法撤销。")
        }
        .confirmationDialog("重置全部数据？", isPresented: $showingResetConfirm, titleVisibility: .visible) {
            Button("全部重置", role: .destructive) {
                store.resetAll()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空渠道、令牌、模型倍率、分组、兑换码、额度流水，并同时清空全部调用日志，随后恢复默认设置。此操作不可撤销，建议先导出备份。")
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { importConfig(from: url) }
            case .failure(let error):
                alertItem = AlertItem(title: "导入失败", message: error.localizedDescription)
            }
        }
        .alert(item: $alertItem) { item in
            Alert(
                title: Text(item.title),
                message: Text(item.message),
                dismissButton: .default(Text("好"))
            )
        }
    }

    // MARK: - 外观

    private var appearanceCard: some View {
        GlassCard(tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "外观", systemImage: "paintbrush.fill", color: Theme.brandPurple)

                Picker("主题", selection: settingsBinding(\.theme)) {
                    ForEach(AppTheme.allCases, id: \.self) { theme in
                        Text(theme.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .tint(Theme.brandBlue)
                Text("跟随系统时，深色玻璃风与 iPhone 外观设置保持一致。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)

                HStack(spacing: Theme.Space.sm) {
                    labelBlock(title: "以美元显示额度", subtitle: "关闭后以额度显示（1 美元 = 500,000 点）")
                    Spacer(minLength: Theme.Space.sm)
                    Toggle("", isOn: settingsBinding(\.quotaInUSD))
                        .labelsHidden()
                        .tint(Theme.brandBlue)
                        .fixedSize()
                }

                Text("当前账户余额显示为：\(Theme.formatQuota(store.data.account.remainQuota, inUSD: store.data.settings.quotaInUSD))")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(Theme.brandMint)
            }
        }
    }

    // MARK: - 音效与触觉

    /// 全部操作的反馈配置：音效 / 触觉总开关、触觉强度、逐条试听。
    private var feedbackCard: some View {
        GlassCard(tint: Theme.warning) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "音效与触觉", systemImage: "speaker.wave.2.fill", color: Theme.warning) {
                    Text(feedbackSummary)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                FeedbackPreviewView()
            }
        }
    }

    /// 音效 / 触觉当前状态摘要（右上角小字）。
    private var feedbackSummary: String {
        let sound = SoundCenter.shared.soundEnabled ? "音效开" : "音效关"
        let haptic = SoundCenter.shared.hapticEnabled ? "触觉开" : "触觉关"
        return "\(sound) · \(haptic)"
    }

    // MARK: - 灵动岛与实时活动

    /// 灵动岛 / 锁屏实时活动开关与状态预览（不需要任何额外权限）。
    private var liveActivityCard: some View {
        GlassCard(tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "灵动岛 · 实时活动", systemImage: "iphone.gen3.radiowaves.left.and.right", color: Theme.brandCyan) {
                    Text(LiveActivityController.shared.isAvailable ? "本机支持" : "本机不支持")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                LiveActivityBannerView()
                Text("开启后，发送请求、流式输出、重试与失败都会同步到灵动岛、锁屏和桌面小组件。全部在本机计算，不上传任何数据。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 语言

    /// 界面语言：跟随系统 / 简体中文 / English。选择即时生效，无需重启。
    private var languageCard: some View {
        GlassCard(tint: Theme.brandBlue) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "语言", systemImage: "character.book.closed.fill", color: Theme.brandBlue) {
                    Text("本地词库 · 无需联网下载")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                LanguageSettingsPreview(store: LocalizationStore.shared)
            }
        }
    }

    // MARK: - 网关参数

    private var gatewayCard: some View {
        let ratioText = String(format: "%.2f", store.data.settings.completionRatio)
        return GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "网关参数", systemImage: "slider.horizontal.3", color: Theme.brandBlue) {
                    Text("one-api 系统选项")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 网关名称
                HStack(spacing: Theme.Space.sm) {
                    labelBlock(title: "网关名称", subtitle: "显示在仪表盘标题栏")
                    Spacer(minLength: Theme.Space.sm)
                    TextField("兔子网关", text: settingsBinding(\.gatewayName))
                        .font(Theme.display(.subheadline))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 160)
                }

                // 渠道测试提示词
                formRow(title: "渠道测试提示词") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("你好", text: settingsBinding(\.testPrompt))
                            .font(Theme.display(.subheadline))
                            .autocorrectionDisabled()
                            .padding(Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                        Text("点「测试渠道」时发送的内容。本 App 不预置任何提示词，留空时发送「你好」。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }

                // 新令牌初始额度
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    HStack(spacing: Theme.Space.sm) {
                        labelBlock(title: "新令牌初始额度", subtitle: "one-api：新用户注册额度")
                        Spacer(minLength: Theme.Space.sm)
                        TextField("0", text: $initialQuotaText)
                            .font(Theme.display(.subheadline, weight: .semibold))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 128)
                            .padding(.horizontal, Theme.Space.sm)
                            .padding(.vertical, 6)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                    }
                    Text("折合美元 \(Theme.formatQuota(store.data.settings.initialTokenQuota, inUSD: true)) · 新建令牌时自动发放")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.completionRatio), in: 0.5 ... 3, step: 0.01) {
                        Text("补全倍率 \(ratioText)×")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    HStack(spacing: Theme.Space.xs) {
                        Text("快捷：")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                        ratioPreset("1.33×", value: 1.33, note: "3.5 模型")
                        ratioPreset("2.00×", value: 2.0, note: "4 模型")
                    }
                }

                Toggle(isOn: settingsBinding(\.notifyOnFailure)) {
                    labelBlock(title: "渠道失败本地通知", subtitle: "渠道被自动禁用时发出本地通知")
                }
                .tint(Theme.brandBlue)

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    labelBlock(title: "公告", subtitle: "多行，展示在仪表盘顶部")
                    TextField("输入通告…", text: settingsBinding(\.announcement), axis: .vertical)
                        .font(Theme.display(.subheadline))
                        .lineLimit(2 ... 5)
                        .padding(Theme.Space.sm)
                        .glassRow(cornerRadius: Theme.Radius.control)
                }

                Text("计费公式：分组倍率 × 模型倍率 ×（提示 tokens + 补全 tokens × 补全倍率）")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { initialQuotaText = quotaInputString(store.data.settings.initialTokenQuota) }
        .onChange(of: store.data.settings.initialTokenQuota) { _, newValue in
            if parsedQuotaInput(initialQuotaText) != newValue {
                initialQuotaText = quotaInputString(newValue)
            }
        }
        .onChange(of: initialQuotaText) { _, newText in
            if let value = parsedQuotaInput(newText) {
                setSettings { $0.initialTokenQuota = max(0, value) }
            }
        }
    }

    // MARK: - 稳定性 · 自动重试与恢复

    /// 所有失败处理相关设置的集中卡片：换 Key → 渠道冷却 → 流式切换 → 重试 / 自动禁用
    /// → 报警 Webhook。报警在「本地通知」之外，可再推送到自填的 Webhook 地址。
    private var stabilityCard: some View {
        GlassCard(tint: Theme.brandMint) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "稳定性 · 自动重试与恢复", systemImage: "arrow.triangle.2.circlepath", color: Theme.brandMint) {
                    Text("\(store.data.channels.count) 渠道 · \(totalKeyCount) Key")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 失败自动轮换 Key
                Toggle(isOn: settingsBinding(\.rotateKeysOnFailure)) {
                    labelBlock(title: "失败自动轮换 Key", subtitle: "401/403 时自动换同渠道其他 Key，仍失败再换渠道")
                }
                .tint(Theme.brandBlue)

                // 渠道冷却
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.cooldownMinutes), in: 1 ... 30) {
                        Text("渠道冷却 \(store.data.settings.cooldownMinutes) 分钟")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    Text("429/5xx/超时后该渠道暂停参与选择 \(store.data.settings.cooldownMinutes) 分钟，期间自动跳过；可在渠道页一键解除。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 流式失败切换
                Toggle(isOn: settingsBinding(\.streamFailover)) {
                    labelBlock(title: "流式失败切换", subtitle: "打字机输出尚未开始前出错，自动换渠道重试；已开始输出则保留已收到内容")
                }
                .tint(Theme.brandBlue)

                // 失败重试次数
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.retryTimes), in: 0 ... 5) {
                        Text("失败重试次数 \(store.data.settings.retryTimes) 次")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    Text("单次请求失败后的额外重试次数，0 表示不重试。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 每次请求的总尝试上限（0 = 无限重试：免费渠道频繁中断时最稳的模式）
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.maxRetriesPerRequest), in: 0 ... 50) {
                        Text(maxRetriesLabel)
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    Text("每次请求最多尝试多少次。0 = 无限重试：任一渠道恢复可用就立刻继续，只有你手动停止才会停下。免费渠道高峰期极易 429/断流，建议保持 0。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 自动禁用阈值
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.autoDisableThreshold), in: 1 ... 10) {
                        Text("自动禁用阈值 \(store.data.settings.autoDisableThreshold) 次")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    Text("连续失败达到阈值后，渠道自动禁用（连续失败达到阈值后自动禁用）。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 报警 Webhook：本地通知之外再推送到自填地址
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    labelBlock(
                        title: "报警 Webhook",
                        subtitle: "渠道冷却 / 自动禁用时，除本地通知外推送到此地址（以 JSON 格式发送）"
                    )
                    HStack(spacing: Theme.Space.sm) {
                        TextField("https://example.com/webhook", text: settingsBinding(\.webhookURL))
                            .font(Theme.display(.subheadline))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.URL)
                            .frame(maxWidth: .infinity)
                            .padding(Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                        Button {
                            FailureNotifier.notifyIfNeeded(
                                store: store,
                                title: "测试报警",
                                body: "来自兔子网关的测试消息"
                            )
                            SoundCenter.shared.tap()
                        } label: {
                            Text("发送测试")
                                .font(Theme.display(.caption, weight: .semibold))
                                .padding(.horizontal, Theme.Space.md)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(GlassButtonStyle(compact: true))
                        .fixedSize()
                    }
                    Text("留空则只发本地通知。发送测试需先在「网关参数」开启「渠道失败本地通知」。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 策略总结
                HStack(alignment: .top, spacing: Theme.Space.sm) {
                    Image(systemName: "shield.checkerboard")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.brandMint)
                    Text(stabilitySummary(store.data.settings))
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassRow(cornerRadius: Theme.Radius.control)
            }
        }
    }

    /// 「每次请求总尝试上限」标题：0 显示「无限重试」，其余显示次数。
    private var maxRetriesLabel: String {
        let v = store.data.settings.maxRetriesPerRequest
        return v <= 0 ? "总尝试上限：无限重试" : "总尝试上限 \(v) 次"
    }

    /// 全部渠道的 Key 总数，用于卡片右上角概览。
    private var totalKeyCount: Int {
        store.data.channels.reduce(0) { $0 + $1.keys.count }
    }

    /// 底部策略总结：随当前设置联动，例如
    /// 「401/403 换 Key → 429/5xx/超时换渠道 + 冷却 5 分钟 → 连续失败 3 次自动禁用」。
    private func stabilitySummary(_ settings: Settings) -> String {
        var steps: [String] = []
        steps.append(settings.rotateKeysOnFailure ? "401/403 换 Key" : "401/403 直接失败")
        steps.append("429/5xx/超时换渠道 + 冷却 \(settings.cooldownMinutes) 分钟")
        if settings.streamFailover {
            steps.append("流式失败可换渠道重试")
        }
        if settings.maxRetriesPerRequest > 0 {
            steps.append("每次请求最多 \(settings.maxRetriesPerRequest) 次尝试")
        } else {
            steps.append("每次请求无限重试")
        }
        steps.append("连续失败 \(settings.autoDisableThreshold) 次自动禁用")
        return steps.joined(separator: " → ")
    }

    // MARK: - 计费方式（倍率 / 表达式 / 缓存折扣）

    /// new-api 的表达式计费与缓存计费：默认倍率模式；表达式模式用
    /// {prompt}/{completion} 占位 token 数、按美元计价；缓存命中部分按折扣减免。
    private var billingCard: some View {
        GlassCard(tint: Theme.brandMint) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "计费方式", systemImage: "dollarsign.circle.fill", color: Theme.brandMint) {
                    Text("new-api")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Picker("计费模式", selection: settingsBinding(\.billingMode)) {
                    ForEach(BillingMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(Theme.brandMint)
                .onChange(of: store.data.settings.billingMode) { _, _ in
                    SoundCenter.shared.select()
                }

                if store.data.settings.billingMode == .expression {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        labelBlock(title: "价格表达式", subtitle: "用 {prompt} / {completion} 占位 token 数，按美元计价")
                        TextField(
                            "prompt / 1000 * 0.002 + completion / 1000 * 0.006",
                            text: settingsBinding(\.priceExpression)
                        )
                        .font(Theme.mono(.subheadline))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(Theme.Space.sm)
                        .glassRow(cornerRadius: Theme.Radius.chip)
                        Text("示例：prompt / 1000 * 0.002 + completion / 1000 * 0.006。只支持数字与 + - * / ( ) ，非法时自动回落倍率模式。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("按「网关参数」中的倍率公式计价：分组倍率 × 模型倍率 ×（提示 tokens + 补全 tokens × 补全倍率）。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.cacheDiscount), in: 0 ... 0.9, step: 0.05) {
                        Text("缓存命中折扣 \(percentText(store.data.settings.cacheDiscount))")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandMint)
                    Text("OpenAI 等返回的 cached_tokens 部分按该折扣减免计费；0% 表示不打折。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 渠道亲和与降权

    /// new-api 的 channel affinity 与自动降权：同一令牌成功后尽量保持同渠道；
    /// 近 20 次成功率过低的渠道，权重自动降到 1/10。
    private var affinityCard: some View {
        GlassCard(tint: Theme.brandBlue) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "渠道亲和与降权", systemImage: "link.circle.fill", color: Theme.brandBlue) {
                    Text("new-api")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: settingsBinding(\.channelAffinity)) {
                    labelBlock(title: "渠道亲和", subtitle: "开启后同一令牌成功后优先继续使用同一渠道，减少切换")
                }
                .tint(Theme.brandBlue)

                Toggle(isOn: settingsBinding(\.autoDegradeEnabled)) {
                    labelBlock(title: "成功率自动降权", subtitle: "按近 20 次调用的成功率自动调整渠道权重")
                }
                .tint(Theme.brandBlue)

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: settingsBinding(\.autoDegradeThreshold), in: 0.1 ... 0.9, step: 0.1) {
                        Text("降权阈值 \(percentText(store.data.settings.autoDegradeThreshold))")
                            .font(Theme.display(.subheadline))
                    }
                    .tint(Theme.brandBlue)
                    Text("近 20 次成功率低于该值的渠道，权重自动降到 1/10；关闭上方开关后不降权。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 敏感词过滤（本地过滤，不依赖任何云服务）

    private var sensitiveCard: some View {
        let words = store.data.settings.sensitiveWords
        return GlassCard(tint: Theme.brandPink) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "敏感词过滤", systemImage: "exclamationmark.shield.fill", color: Theme.brandPink) {
                    Text("\(words.count) 个词")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: settingsBinding(\.sensitiveEnabled)) {
                    labelBlock(title: "启用敏感词过滤", subtitle: "开启后，请求与输出都会经过本机敏感词检查")
                }
                .tint(Theme.brandPink)

                Picker("处置方式", selection: settingsBinding(\.sensitiveAction)) {
                    ForEach(SensitiveAction.allCases, id: \.self) { action in
                        Text(action.rawValue).tag(action)
                    }
                }
                .pickerStyle(.segmented)
                .tint(Theme.brandPink)

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    labelBlock(title: "敏感词列表", subtitle: "命中即按上方处置方式处理，点右侧垃圾桶可删除")

                    if words.isEmpty {
                        Text("暂无敏感词，添加后对所有渠道立即生效。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Space.md)
                            .glassRow(cornerRadius: Theme.Radius.control)
                    } else {
                        ForEach(words, id: \.self) { word in
                            HStack(spacing: Theme.Space.sm) {
                                Image(systemName: "exclamationmark.bubble.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.brandPink)
                                Text(word)
                                    .font(Theme.display(.subheadline))
                                    .lineLimit(1)
                                Spacer(minLength: Theme.Space.xs)
                                Button {
                                    removeSensitiveWord(word)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.danger)
                                }
                            }
                            .padding(Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                        }
                    }

                    HStack(spacing: Theme.Space.sm) {
                        TextField("添加敏感词", text: $newSensitiveWord)
                            .font(Theme.display(.subheadline))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                            .onSubmit { addSensitiveWord() }
                            .frame(maxWidth: .infinity)
                            .padding(Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                        Button {
                            addSensitiveWord()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, Theme.Space.md)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(GlassButtonStyle(compact: true))
                        .fixedSize()
                        .disabled(newSensitiveWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Text("全部在本机内存中过滤，不依赖任何云服务。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func removeSensitiveWord(_ word: String) {
        setSettings { settings in
            settings.sensitiveWords.removeAll { $0 == word }
        }
        SoundCenter.shared.tap()
    }

    private func addSensitiveWord() {
        let word = newSensitiveWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !store.data.settings.sensitiveWords.contains(word) else { return }
        setSettings { $0.sensitiveWords.append(word) }
        newSensitiveWord = ""
        SoundCenter.shared.success()
    }

    // MARK: - 背景媒体（悬浮球的背景）

    /// 背景极光 / 图片 / 视频 + 压暗 + 模糊
    private var backgroundCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "背景媒体", systemImage: "photo.on.rectangle.angled", color: Theme.brandPurple) {
                    if store.data.settings.backgroundKind != .aurora || store.backgroundAssetURL() != nil {
                        Button("恢复默认") { resetBackground() }
                            .font(Theme.display(.caption2))
                            .foregroundStyle(Theme.danger)
                    }
                }

                Picker("背景", selection: settingsBinding(\.backgroundKind)) {
                    ForEach(BackgroundKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: store.data.settings.backgroundKind) { _, newKind in
                    SoundCenter.shared.select()
                    // 从媒体切回极光时清掉沙盒里的媒体文件
                    if newKind == .aurora {
                        store.clearBackgroundAsset()
                        setSettings { $0.backgroundAssetName = nil }
                        pickedImage = nil
                        pickedVideo = nil
                    }
                }

                if store.data.settings.backgroundKind == .image {
                    PhotosPicker(selection: $pickedImage, matching: .images) {
                        Label(store.backgroundAssetURL() == nil ? "选择图片" : "更换图片", systemImage: "photo.badge.plus")
                            .font(Theme.display(.subheadline))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(GlassButtonStyle(compact: true))
                } else if store.data.settings.backgroundKind == .video {
                    PhotosPicker(selection: $pickedVideo, matching: .videos) {
                        Label(store.backgroundAssetURL() == nil ? "选择视频" : "更换视频", systemImage: "video.badge.plus")
                            .font(Theme.display(.subheadline))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(GlassButtonStyle(compact: true))
                }

                if store.data.settings.backgroundKind != .aurora {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        HStack(spacing: Theme.Space.sm) {
                            Text("压暗")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                            Slider(value: settingsBinding(\.backgroundDim), in: 0 ... 0.7)
                                .tint(Theme.brandBlue)
                            Text("\(Int(store.data.settings.backgroundDim * 100))%")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        HStack(spacing: Theme.Space.sm) {
                            Text("模糊")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                            Slider(value: settingsBinding(\.backgroundBlur), in: 0 ... 40, step: 1)
                                .tint(Theme.brandBlue)
                            Text("\(Int(store.data.settings.backgroundBlur))")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        if store.data.settings.backgroundKind == .video {
                            Text("视频静音循环播放，更耗电；模糊越大性能开销越高。")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onChange(of: pickedImage) { _, item in importBackgroundImage(item) }
        .onChange(of: pickedVideo) { _, item in importBackgroundVideo(item) }
    }

    private func importBackgroundImage(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else {
                SoundCenter.shared.failure()
                return
            }
            do {
                let name = try store.saveBackgroundAsset(data: data)
                setSettings {
                    $0.backgroundKind = .image
                    $0.backgroundAssetName = name
                }
                SoundCenter.shared.success()
            } catch {
                SoundCenter.shared.failure()
            }
        }
    }

    private func importBackgroundVideo(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            guard let video = try? await item.loadTransferable(type: VideoTransferable.self) else {
                SoundCenter.shared.failure()
                return
            }
            setSettings {
                $0.backgroundKind = .video
                $0.backgroundAssetName = video.storedName
            }
            SoundCenter.shared.success()
        }
    }

    private func resetBackground() {
        store.clearBackgroundAsset()
        setSettings {
            $0.backgroundKind = .aurora
            $0.backgroundAssetName = nil
        }
        pickedImage = nil
        pickedVideo = nil
        SoundCenter.shared.send()
    }

    /// 从「文件」App 导入配置 JSON（系统文件选择器，无需任何 entitlement）
    private func importConfig(from url: URL) {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try store.importData(data)
            SoundCenter.shared.success()
            alertItem = AlertItem(title: "导入成功", message: "渠道、令牌、倍率与设置已恢复。")
        } catch {
            SoundCenter.shared.failure()
            alertItem = AlertItem(title: "导入失败", message: error.localizedDescription)
        }
    }

    // MARK: - 分组与倍率

    private var groupsCard: some View {
        GlassCard(tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "分组与倍率", systemImage: "square.grid.2x2.fill", color: Theme.brandCyan) {
                    Text("\(store.data.groups.count) 组")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Text("one-api 的分组倍率（group_ratio）：同分组渠道的消耗按倍率缩放，令牌可绑定分组。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)

                ForEach(store.data.groups, id: \.id) { group in
                    groupRow(group)
                }

                Button {
                    groupEditor = GroupEditorContext(group: nil)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "plus")
                        Text("新增分组")
                            .font(Theme.display(.subheadline, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
            }
        }
    }

    private func groupRow(_ group: ChannelGroup) -> some View {
        let channelCount = store.data.channels.filter { $0.group == group.name }.count
        let rateText = String(format: "%.2f", group.rate)
        return HStack(spacing: Theme.Space.md) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(Theme.brandCyan.opacity(0.20))
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.brandCyan)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Theme.Space.xs) {
                    Text(group.name)
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .lineLimit(1)
                    if group.name == "default" {
                        TagChip(text: "默认", color: Theme.brandMint)
                    }
                }
                Text("\(rateText)× · \(channelCount) 个渠道")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.Space.xs)

            StatusPill(text: "\(rateText)×", color: group.rate >= 1 ? Theme.brandCyan : Theme.warning)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Space.md)
        .glassRow()
        .contentShape(Rectangle())
        .onTapGesture { groupEditor = GroupEditorContext(group: group) }
        .contextMenu {
            Button {
                groupEditor = GroupEditorContext(group: group)
            } label: {
                Label("编辑", systemImage: "pencil")
            }
            Button(role: .destructive) {
                if group.name == "default" {
                    alertItem = AlertItem(
                        title: "无法删除 default 分组",
                        message: "default 是 one-api 保留的默认分组，新渠道默认归属它。可先把其他渠道移到别的分组，再删除那些分组。"
                    )
                } else {
                    deleteTarget = group
                    showingDeleteConfirm = true
                }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // MARK: - 提示词库

    /// 提示词库入口：自存提示词的增删改查 / 置顶 / 标签 / 搜索 / 导入导出。
    private var promptLibraryCard: some View {
        GlassCard(tint: Theme.brandMint) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "提示词库", systemImage: "text.bubble.fill", color: Theme.brandMint) {
                    Text("\(store.data.prompts.count) 条")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                Text("自存提示词的增删改查：新建 / 编辑 / 删除 / 置顶 / 标签筛选 / 搜索，可导出 JSON 或纯文本，也能从文件、剪贴板、粘贴文本导入。库默认是空的——兔子网关不预置任何提示词。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                NavigationLink {
                    PromptLibraryView(store: store)
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(Theme.brandMint)
                        Text("打开提示词库")
                            .font(Theme.display(.subheadline, weight: .semibold))
                        Spacer(minLength: Theme.Space.xs)
                    }
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 数据管理

    private var exportFile: SettingsExportFile {
        SettingsExportFile(data: store.exportData())
    }

    private static func sizeText(_ count: Int) -> String {
        if count < 1024 { return "\(count) 字节" }
        return String(format: "%.1f KB", Double(count) / 1024.0)
    }

    private var dataCard: some View {
        let sizeText = Self.sizeText(exportFile.data.count)
        return GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "数据管理", systemImage: "externaldrive.fill", color: Theme.info) {
                    Text("本机 JSON")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: Theme.Space.sm),
                    GridItem(.flexible(), spacing: Theme.Space.sm)
                ], spacing: Theme.Space.sm) {
                    StatTile(title: "渠道", value: "\(store.data.channels.count)", systemImage: "server.rack", tint: Theme.brandBlue)
                    StatTile(title: "令牌", value: "\(store.data.tokens.count)", systemImage: "key.fill", tint: Theme.brandPurple)
                    StatTile(title: "分组", value: "\(store.data.groups.count)", systemImage: "square.grid.2x2.fill", tint: Theme.brandCyan)
                    StatTile(title: "日志", value: "\(store.logStore.entries.count)", systemImage: "list.bullet.rectangle.portrait.fill", tint: Theme.warning)
                }

                ShareLink(item: exportFile, preview: SharePreview("导出配置 JSON")) {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(Theme.brandBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("导出配置 JSON")
                                .font(Theme.display(.subheadline, weight: .semibold))
                            Text("\(sizeText) · AirDrop / 存储到文件")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.Space.xs)
                    }
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
                }
                .buttonStyle(.plain)

                Button {
                    showingImporter = true
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: "square.and.arrow.down")
                            .foregroundStyle(Theme.brandMint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("导入配置 JSON")
                                .font(Theme.display(.subheadline, weight: .semibold))
                            Text("从「文件」App 选择此前导出的备份，导入后立即生效")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.Space.xs)
                    }
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
                }
                .buttonStyle(.plain)

                Button {
                    showingResetConfirm = true
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: "trash")
                            .foregroundStyle(Theme.danger)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("重置全部数据")
                                .font(Theme.display(.subheadline, weight: .semibold))
                                .foregroundStyle(Theme.danger)
                            Text("清空渠道、令牌、倍率、分组、兑换码、流水与日志")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.Space.xs)
                    }
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
                }
            }
        }
    }

// MARK: - 健康巡检

    /// 健康巡检入口：渠道 / 令牌 / 冷却 / 重试策略 / 备份 / 日志一次体检。
    private var healthCard: some View {
        GlassCard(tint: Theme.success) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "健康巡检", systemImage: "stethoscope", color: Theme.success) {
                    Text("本机体检")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                Text("一次跑完渠道状态、令牌额度、冷却、重试策略、备份与日志堆积，每条结论都带修复建议。全部本机计算，不发送任何数据。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
                NavigationLink {
                    HealthCheckView()
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(Theme.success)
                        Text("打开健康巡检")
                            .font(Theme.display(.subheadline, weight: .semibold))
                        Spacer(minLength: Theme.Space.xs)
                    }
                    .padding(Theme.Space.md)
                    .glassRow(cornerRadius: Theme.Radius.control)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 自动备份管理

    /// 自动备份管理卡：每日备份开关、保留份数、云端列表、一键恢复。
    /// 与上面的「备份与恢复」共用同一组 UserDefaults 凭据（webdav.server 等），
    /// 只是把「每天一次」的执行逻辑（AutoBackupService）搬到了这里。
    private var backupAutoCard: some View {
        BackupAutoCard()
    }

    // MARK: - 备份与恢复（WebDAV）

/// 对标 Cherry Studio 的 WebDAV 备份：地址 / 账号 / 密码 / 目录只写本机 UserDefaults
/// （@AppStorage，密码仅存本机），备份文件用 store.exportData() 的 JSON 上传到用户
/// 自建 WebDAV（Nextcloud / 坚果云 / Alist / 群晖均可），恢复时下载回 importData()。
/// 凭据不写进 gateway-config.json，因此不会被「导出配置 JSON」一起分享出去。
    private var webdavBackupCard: some View {
        GlassCard(tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "备份与恢复", systemImage: "externaldrive.badge.icloud", color: Theme.brandCyan) {
                    Text("WebDAV")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Text("把配置备份到自己的 WebDAV 服务器，换手机或卸载前先备份一次。凭据只保存在本机。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    // URL 键盘只影响地址这一行：修饰符会向下传播到里面的 TextField
                    webdavField(title: "WebDAV 地址", placeholder: "https://dav.example.com", text: $webdavServer)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                    webdavField(title: "用户名", placeholder: "WebDAV 账号", text: $webdavUser)
                    webdavField(title: "密码", placeholder: "仅存本机，不会写进备份文件", text: $webdavPassword, isSecure: true)
                    webdavField(title: "备份目录（默认 /RabbitGateway）", placeholder: "/RabbitGateway", text: $webdavPath)
                }

                HStack(spacing: Theme.Space.sm) {
                    Button {
                        Task { await testWebDAV() }
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if isTestingWebDAV { ProgressView().scaleEffect(0.7) }
                            Image(systemName: "bolt.horizontal.circle")
                            Text("测试连接")
                                .font(Theme.display(.caption, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(GlassButtonStyle(compact: true))
                    .disabled(isTestingWebDAV || webdavServer.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button {
                        Task { await backupNow() }
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            if isBackingUp { ProgressView().scaleEffect(0.7) }
                            Image(systemName: "icloud.and.arrow.up")
                            Text("立即备份")
                                .font(Theme.display(.caption, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .disabled(isBackingUp || webdavServer.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                // 备份列表
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    HStack(spacing: Theme.Space.sm) {
                        labelBlock(title: "备份列表", subtitle: "最近 10 条，按时间倒序")
                        Spacer(minLength: Theme.Space.xs)
                        Button {
                            Task { await loadBackups() }
                        } label: {
                            HStack(spacing: Theme.Space.xs) {
                                if isLoadingBackups { ProgressView().scaleEffect(0.6) }
                                Text(backupsLoaded ? "刷新" : "获取列表")
                                    .font(Theme.display(.caption2, weight: .medium))
                            }
                        }
                        .disabled(isLoadingBackups || webdavServer.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if backupItems.isEmpty {
                        Text(webdavServer.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "填好 WebDAV 地址后可查看云端备份。"
                             : "还没有备份，或目录为空。点「立即备份」上传第一条。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Space.md)
                            .glassRow(cornerRadius: Theme.Radius.control)
                    } else {
                        ForEach(Array(backupItems.prefix(10))) { item in
                            backupRow(item)
                        }
                    }
                }

                // 每日自动备份的开关、保留份数、云端列表与一键恢复都在「数据管理」的
                // BackupAutoCard 里（AutoBackupService），与本卡共用同一组 UserDefaults 凭据。
                Text("每日自动备份、保留份数与云端备份列表见「数据管理 · 自动备份」。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 备份 / 恢复卡片里的玻璃输入行（地址 / 账号 / 密码 / 目录共用）。
    private func webdavField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        isSecure: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .font(Theme.mono(.caption))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .padding(Theme.Space.sm)
            .glassRow(cornerRadius: Theme.Radius.chip)
        }
    }

    /// 备份列表的一行：文件名 + 大小 / 时间，右侧「恢复此备份」与「删除」。
    private func backupRow(_ item: WebDAVBackupItem) -> some View {
        let busy = activeBackupID == item.id
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandCyan)
                Text(item.name)
                    .font(Theme.mono(.caption2))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Theme.Space.xs)
                if busy { ProgressView().scaleEffect(0.6) }
            }
            Text("\(Self.sizeText(item.size)) · \(WebDAVDateText(item.modified))")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)

            HStack(spacing: Theme.Space.sm) {
                Button {
                    Task { await restoreBackup(item) }
                } label: {
                    HStack(spacing: 4) {
                        if busy && isRestoring { ProgressView().scaleEffect(0.6) }
                        Text("恢复此备份")
                            .font(Theme.display(.caption2, weight: .medium))
                    }
                    .padding(.horizontal, Theme.Space.sm)
                    .padding(.vertical, 6)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(busy || isBackingUp)

                Button(role: .destructive) {
                    Task { await deleteBackup(item) }
                } label: {
                    Text("删除")
                        .font(Theme.display(.caption2, weight: .medium))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 6)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(busy || isBackingUp)

                Spacer(minLength: 0)
            }
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    // MARK: - WebDAV 动作

    /// 备份文件时间 → 中文习惯的「年-月-日 时:分」（日期没解析到时显示「时间未知」）。
    private func WebDAVDateText(_ date: Date) -> String {
        if date == .distantPast { return "时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX") // 固定格式，避免 12 小时制等差异
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// 由当前输入框构造客户端；四个值都先 trim 一遍，避免空格导致 URL 非法。
    private func makeWebDAVClient() -> WebDAVClient {
        WebDAVClient(
            server: webdavServer.trimmingCharacters(in: .whitespacesAndNewlines),
            user: webdavUser.trimmingCharacters(in: .whitespacesAndNewlines),
            password: webdavPassword,
            path: webdavPath.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// 测试连接：PROPFIND 备份目录，不存在时由客户端自动 MKCOL 创建。
    private func testWebDAV() async {
        isTestingWebDAV = true
        defer { isTestingWebDAV = false }
        do {
            let message = try await makeWebDAVClient().testConnection()
            SoundCenter.shared.success()
            alertItem = AlertItem(title: "连接成功", message: message)
        } catch {
            SoundCenter.shared.failure()
            let path = webdavPath.hasPrefix("/") ? webdavPath : "/" + webdavPath
            alertItem = AlertItem(
                title: "连接失败",
                message: error.localizedDescription + "\n地址：\(webdavServer)\(path)"
            )
        }
    }

    /// 立即备份：取当前全量配置 JSON → 按时间生成文件名 → PUT 上传 → 刷新列表。
    private func backupNow() async {
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            let data = store.exportData()
            let name = WebDAVClient.backupFileName()
            try await makeWebDAVClient().upload(data: data, name: name)
            SoundCenter.shared.success()
            alertItem = AlertItem(title: "备份成功", message: "已上传 \(name)（\(Self.sizeText(data.count))）")
            backupsLoaded = false
            await loadBackups()
        } catch {
            SoundCenter.shared.failure()
            alertItem = AlertItem(title: "备份失败", message: error.localizedDescription)
        }
    }

    /// 拉取远端备份列表（PROPFIND），客户端已按时间倒序返回。
    private func loadBackups() async {
        isLoadingBackups = true
        defer { isLoadingBackups = false }
        do {
            backupItems = try await makeWebDAVClient().list()
            backupsLoaded = true
            SoundCenter.shared.tap()
        } catch {
            backupsLoaded = false
            SoundCenter.shared.failure()
            alertItem = AlertItem(title: "获取备份列表失败", message: error.localizedDescription)
        }
    }

    /// 恢复：下载备份文件 JSON → store.importData() 直接替换当前配置。
    private func restoreBackup(_ item: WebDAVBackupItem) async {
        activeBackupID = item.id
        isRestoring = true
        defer { activeBackupID = nil; isRestoring = false }
        do {
            let data = try await makeWebDAVClient().download(name: item.name)
            try store.importData(data)
            SoundCenter.shared.success()
            alertItem = AlertItem(
                title: "恢复成功",
                message: "已从 \(item.name) 恢复渠道、令牌、倍率与设置。"
            )
        } catch {
            SoundCenter.shared.failure()
            alertItem = AlertItem(title: "恢复失败", message: error.localizedDescription)
        }
    }

    /// 删除远端备份；删除后本地立即同步列表。
    private func deleteBackup(_ item: WebDAVBackupItem) async {
        activeBackupID = item.id
        defer { activeBackupID = nil }
        do {
            try await makeWebDAVClient().delete(name: item.id)
            backupItems.removeAll { $0.id == item.id }
            SoundCenter.shared.success()
        } catch {
            SoundCenter.shared.failure()
            alertItem = AlertItem(title: "删除失败", message: error.localizedDescription)
        }
    }

// MARK: - 关于

    private var aboutCard: some View {
        GlassCard(tint: Theme.brandPink) {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SectionHeader(title: "关于", systemImage: "info.circle.fill", color: Theme.brandPink)

                HStack(spacing: Theme.Space.md) {
                    MascotMark(size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("兔子网关 RabbitGateway")
                            .font(Theme.display(.title3, weight: .bold))
                        Text("版本 1.0 (1) · iOS 17+")
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                        HStack(spacing: Theme.Space.xs) {
                            StatusPill(text: "本地", color: Theme.success)
                            StatusPill(text: "MIT", color: Theme.info)
                        }
                    }
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "link")
                            .foregroundStyle(Theme.brandCyan)
                        Text("参考项目 one-api")
                            .font(Theme.display(.subheadline, weight: .medium))
                    }
                    Text("https://github.com/songquanpeng/one-api")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.brandCyan)
                    Text("one-api © songquanpeng，MIT License —— 允许自由使用、修改与再分发；本 App 是其功能的 iPhone 本地移植。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    CheckRow(
                        title: "所有数据仅保存在本机",
                        subtitle: "配置、日志与令牌都写在 App 沙盒内的 JSON / JSONL 文件中，不上传、不同步。",
                        systemImage: "lock.doc.fill"
                    )
                    CheckRow(
                        title: "无服务器 · 无登录",
                        subtitle: "one-api 的账号、鉴权与多机中继能力在本地方案中移除，打开即用。",
                        systemImage: "wifi.slash"
                    )
                    CheckRow(
                        title: "局域网可用",
                        subtitle: "Ollama 等本机 / 局域网渠道也可作为上游直接接入。",
                        systemImage: "server.rack"
                    )
                }
            }
        }
    }

    // MARK: - 片段

    private func labelBlock(title: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.display(.subheadline, weight: .medium))
            if let subtitle {
                Text(subtitle)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 表单行：小标题 + 输入控件（网关参数等分组用）
    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// 0.1 → 「10%」：步进值常带浮点尾数，取整时四舍五入。
    private func percentText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func ratioPreset(_ title: String, value: Double, note: String) -> some View {
        Button {
            setSettings { $0.completionRatio = value }
        } label: {
            Text("\(title) · \(note)")
                .font(Theme.display(.caption2, weight: .medium))
                .foregroundStyle(Theme.brandCyan)
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.brandCyan.opacity(0.14)))
        }
    }

    private func quotaInputString(_ value: Double) -> String {
        String(format: "%,.0f", value)
    }

    private func parsedQuotaInput(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Double(cleaned), value >= 0 else { return nil }
        return value
    }

    /// sheet 导航上下文：新增（group 为 nil）/ 编辑已有分组。
    private struct GroupEditorContext: Identifiable {
        var id = UUID()
        var group: ChannelGroup?
    }

    private struct AlertItem: Identifiable {
        var id = UUID()
        var title: String
        var message: String
    }
}

// MARK: - 导出文件（iOS 16+ CoreTransferable）

/// 导出给 AirDrop / 「存储到文件」的配置 JSON。
struct SettingsExportFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }
    }
}

// MARK: - 分组编辑器（one-api group + group_ratio）

/// 分组编辑器：新增分组 / 改名 / 调倍率 / 删除（default 分组受保护）。
struct GroupEditorSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let group: ChannelGroup? // nil = 新增
    @State private var name: String
    @State private var rate: Double
    @State private var inlineError: String?

    private var isNew: Bool { group == nil }
    private var isDefault: Bool { group?.name == "default" }

    init(group: ChannelGroup?) {
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _rate = State(initialValue: group?.rate ?? 1.0)
        _inlineError = State(initialValue: nil)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OceanBackground().ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.lg) {
                        GlassCard {
                            VStack(alignment: .leading, spacing: Theme.Space.md) {
                                SectionHeader(
                                    title: isNew ? "新建分组" : "分组资料",
                                    systemImage: isNew ? "plus.circle.fill" : "square.grid.2x2.fill",
                                    color: Theme.brandCyan
                                )

                                formRow(title: "分组名称") {
                                    TextField("例如：vip", text: $name)
                                        .font(Theme.display(.subheadline))
                                        .autocorrectionDisabled()
                                        .disabled(isDefault)
                                }
                                if isDefault {
                                    Text("default 为 one-api 保留的默认分组，名称不可修改。")
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(Theme.warning)
                                }

                                formRow(title: "分组倍率") {
                                    Stepper(value: $rate, in: 0.1 ... 10, step: 0.05) {
                                        Text("\(String(format: "%.2f", rate))×")
                                            .font(Theme.display(.subheadline, weight: .semibold))
                                    }
                                    .tint(Theme.brandBlue)
                                    HStack(spacing: Theme.Space.xs) {
                                        ratePreset("1.0×", value: 1.0)
                                        ratePreset("1.5×", value: 1.5)
                                        ratePreset("2.0×", value: 2.0)
                                    }
                                }
                                Text("该分组下所有渠道的消耗按倍率缩放，令牌也可绑定分组。")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let inlineError {
                            Text(inlineError)
                                .font(Theme.display(.caption))
                                .foregroundStyle(Theme.danger)
                        }

                        Button {
                            commit()
                        } label: {
                            Text(isNew ? "创建分组" : "保存修改")
                                .font(Theme.display(.headline))
                        }
                        .buttonStyle(PrimaryButtonStyle())

                        if !isNew {
                            Button(role: .destructive) {
                                deleteGroup()
                            } label: {
                                Text("删除分组")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                    .padding(Theme.Space.lg)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(isNew ? "新增分组" : "编辑分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit() }
                        .font(Theme.display(.subheadline, weight: .semibold))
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

    private func ratePreset(_ title: String, value: Double) -> some View {
        Button {
            rate = value
        } label: {
            Text(title)
                .font(Theme.display(.caption2, weight: .medium))
                .foregroundStyle(Theme.brandCyan)
                .padding(.horizontal, Theme.Space.sm)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.brandCyan.opacity(0.14)))
        }
    }

    // MARK: - 动作

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inlineError = "分组名称不能为空。"
            return
        }
        if store.data.groups.contains(where: { $0.id != group?.id && $0.name == trimmed }) {
            inlineError = "已存在名为「\(trimmed)」的分组。"
            return
        }
        inlineError = nil

        if let group {
            let oldName = group.name
            var updated = group
            updated.name = trimmed
            updated.rate = rate
            store.upsertGroup(updated)
            store.save()
            // 改名时把渠道一起搬到新分组（one-api 的渠道 group 引用按名称匹配）
            if oldName != trimmed {
                for channel in store.data.channels where channel.group == oldName {
                    var moved = channel
                    moved.group = trimmed
                    store.upsertChannel(moved)
                }
            }
        } else {
            store.upsertGroup(ChannelGroup(name: trimmed, rate: rate))
            store.save()
        }
        dismiss()
    }

    private func deleteGroup() {
        guard let group else { return }
        if group.name == "default" {
            inlineError = "default 为 one-api 保留分组，不可删除；删除其他分组时，其渠道会回到 default。"
            return
        }
        store.deleteGroup(id: group.id)
        dismiss()
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environment(DataStore())
    }
}