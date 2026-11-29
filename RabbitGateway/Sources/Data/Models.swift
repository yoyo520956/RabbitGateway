import Foundation
import SwiftUI

// ============================================================================
// 兔子网关 · 数据模型
// 逐条对应 one-api（songquanpeng/one-api，MIT）的数据表结构：
//   channel / channel_key / ability / token / user_redemption /
//   log / model_rate / model_mapping / group_ratio / quota_ledger
// 本 App 为 iPhone 本地版：去掉「用户登录 / 多机部署 / 对外中继服务」，
// 以「本地单账户 + 令牌表 + 试式调试」覆盖其余全部功能。
// ============================================================================

// MARK: - 上游协议族（one-api 用 adaptor 区分，这里归为三种）

enum ChannelProtocol: String, Codable, CaseIterable, Identifiable {
    case openai = "OpenAI 兼容"
    case anthropic = "Anthropic Messages"
    case gemini = "Google Gemini"

    var id: String { rawValue }

    var detail: String {
        switch self {
        case .openai: return "POST /chat/completions，Bearer 鉴权（OpenAI / DeepSeek / 智谱 / Ollama / Groq …）"
        case .anthropic: return "POST /v1/messages，x-api-key 鉴权，system 独立字段"
        case .gemini: return "POST /v1beta/models/{model}:generateContent，key 走查询参数"
        }
    }
}

// MARK: - 厂商预设（one-api 支持 30+ 渠道，这里内置常用免费/主流厂商的默认地址）

enum ChannelVendor: String, Codable, CaseIterable, Identifiable {
    case custom = "自定义"
    case openai = "OpenAI"
    case azure = "Azure OpenAI"
    case deepseek = "DeepSeek"
    case moonshot = "Moonshot Kimi"
    case zhipu = "智谱 ChatGLM"
    case qwen = "阿里通义千问"
    case doubao = "字节豆包"
    case hunyuan = "腾讯混元"
    case spark = "讯飞星火"
    case baidu = "百度"
    case lingyi = "零一万物"
    case stepfun = "阶跃星辰"
    case siliconflow = "硅基流动"
    case groq = "Groq"
    case together = "Together AI"
    case novita = "Novita AI"
    case cohere = "Cohere"
    case xai = "xAI Grok"
    case mistral = "Mistral"
    case ollama = "Ollama 本机"
    case anthropic = "Anthropic Claude"
    case gemini = "Google Gemini"

    var id: String { rawValue }

    var proto: ChannelProtocol {
        switch self {
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        default: return .openai
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .custom: return "https://"
        case .openai: return "https://api.openai.com/v1"
        case .azure: return "https://YOUR-RESOURCE.openai.azure.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .moonshot: return "https://api.moonshot.cn/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .hunyuan: return "https://api.hunyuan.cloud.tencent.com/v1"
        case .spark: return "https://spark-api-open.xf-yun.com/v1"
        case .baidu: return "https://qianfan.baidubce.com/v2"
        case .lingyi: return "https://api.lingyiwanwu.com/v1"
        case .stepfun: return "https://api.stepfun.com/v1"
        case .siliconflow: return "https://api.siliconflow.cn/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .together: return "https://api.together.xyz/v1"
        case .novita: return "https://api.novita.ai/v3/openai"
        case .cohere: return "https://api.cohere.ai/compatibility/v1"
        case .xai: return "https://api.x.ai/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com"
        }
    }

    var symbol: String {
        switch self {
        case .ollama: return "desktopcomputer"
        case .gemini: return "sparkle"
        case .anthropic: return "brain"
        case .openai, .azure: return "circle.hexagongrid"
        case .deepseek, .moonshot, .zhipu, .qwen, .doubao, .hunyuan, .spark, .baidu, .lingyi, .stepfun: return "moon.stars"
        default: return "cpu"
        }
    }

    var brandColor: Color {
        switch self {
        case .deepseek: return Color(hex: 0x4D6BFE)
        case .moonshot: return Color(hex: 0x1F1F2C)
        case .zhipu: return Color(hex: 0x3E62F5)
        case .qwen: return Color(hex: 0x615CED)
        case .doubao: return Color(hex: 0x325AB4)
        case .hunyuan: return Color(hex: 0x0052D9)
        case .spark: return Color(hex: 0x0B5FE0)
        case .baidu: return Color(hex: 0x2932E1)
        case .lingyi: return Color(hex: 0x1E65F0)
        case .stepfun: return Color(hex: 0x0069FF)
        case .siliconflow: return Color(hex: 0x6C5CE7)
        case .groq: return Color(hex: 0xF55036)
        case .together: return Color(hex: 0x0F828F)
        case .novita: return Color(hex: 0x7B61FF)
        case .cohere: return Color(hex: 0x39594D)
        case .xai: return Color(hex: 0x555555)
        case .mistral: return Color(hex: 0xFA520F)
        case .ollama: return Color(hex: 0x333333)
        case .anthropic: return Color(hex: 0xD97757)
        case .gemini: return Color(hex: 0x1A73E8)
        case .openai, .azure: return Color(hex: 0x10A37F)
        case .custom: return Theme.brandBlue
        }
    }
}

// MARK: - 渠道（channel + channel_key + ability）

struct Channel: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var vendor: ChannelVendor = .custom
    var baseURL: String = ""
    var keys: [ChannelKey] = []
    var models: [String] = []
    var group: String = "default"
    var priority: Int = 0        // 越小越优先（one-api: priority）
    var weight: Int = 0          // 同优先级负载均衡权重
    var enabled: Bool = true
    var modelRate: Double = 1.0  // 渠道模型倍率（ability.used_ratio 的简化）
    var autoDisableOnFailure: Bool = true
    var consecutiveFailures: Int = 0
    var lastTestedAt: Date?
    var lastTestOK: Bool?
    var lastLatencyMs: Int?
    var tags: [String] = []
    var note: String = ""
    var cooldownUntil: Date?        // 冷却截止时间（容量/网络失败后暂时跳过该渠道）
    var lastFailureReason: String?  // 最近一次失败原因（人读，展示在渠道行上）
    var recentOutcomes: [Bool] = [] // 最近调用成败（成功率降权用，上限 20）
    var balanceText: String?        // 上游余额查询结果（人读）
    var balanceUpdatedAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

/// 一次上游尝试的痕迹（调试/日志展示用；kind == nil 表示成功）
struct AttemptTrace: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var channelName: String = ""
    var vendor: String = ""
    var keySuffix: String = "—"     // 使用的 Key 后 4 位；无 Key（如 Ollama）为 —
    var latencyMs: Int = 0
    var status: Int?                // HTTP 状态码；网络层失败为 nil
    var kind: FailureKind?          // nil = 这次成功
    var message: String = ""
}

struct ChannelKey: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var value: String
    var enabled: Bool = true
    var usedCount: Int = 0
    var failureCount: Int = 0    // 连续失败次数（密钥级轮换的依据）
}

// MARK: - 令牌（token）

struct Token: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var key: String = ""
    var group: String = "default"
    var unlimitedQuota: Bool = false
    var remainQuota: Double = 0
    var usedQuota: Double = 0
    var expiredAt: Date?
    var allowedModels: [String] = []   // 空 = 允许全部
    var bannedModels: [String] = []
    var enabled: Bool = true
    var createdAt: Date = Date()
    var allowedIPs: [String] = []   // 允许访问的 IP / CIDR（留空 = 不限制；本地版弱化使用）
    var rateLimitPerMin: Int = 0    // 每分钟请求数上限 RPM（0 = 不限）
    var tokenLimitPerMin: Int = 0   // 每分钟 token 上限 TPM（0 = 不限）
    var quotaResetDay: Int = 0      // 每月额度重置日 1-28（0 = 不重置）
    var lastResetMonth: String?     // 上次重置的月份标识，如 "2025-11"

    var isExpired: Bool {
        if let expiredAt { expiredAt < Date() } else { false }
    }
    var isUsable: Bool { enabled && !isExpired && (unlimitedQuota || remainQuota > 0) }
}

// MARK: - 模型倍率 / 模型映射（model_rate / model_mapping）

struct ModelRate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var model: String = ""
    var rate: Double = 1.0
    var note: String = ""
}

struct ModelMapping: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var from: String = ""
    var to: String = ""
}

// MARK: - 分组（group + group_ratio）

struct ChannelGroup: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "default"
    var rate: Double = 1.0
}

// MARK: - 兑换码（user_redemption）

struct RedemptionCode: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var code: String = ""
    var quota: Double = 0
    var status: RedemptionStatus = .unused
    var usedAt: Date?
    var createdAt: Date = Date()
}

enum RedemptionStatus: String, Codable, CaseIterable, Identifiable {
    case unused = "未使用", used = "已使用", expired = "已过期"
    var id: String { rawValue }
}

// MARK: - 额度流水（额度明细）

struct QuotaLedgerEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var kind: LedgerKind = .consume
    var amount: Double = 0     // 正 = 入账，负 = 消耗
    var channelName: String?
    var model: String?
    var tokenName: String?
    var note: String?
}

enum LedgerKind: String, Codable, CaseIterable, Identifiable {
    case initial = "初始额度"
    case consume = "调用消耗"
    case redeem = "兑换充值"
    case recharge = "手动充值"
    case refund = "失败返还"
    var id: String { rawValue }
    var isIncome: Bool { self == .initial || self == .redeem || self == .recharge || self == .refund }
}

// MARK: - 本地账户（去掉登录后的单一账户）

struct Account: Codable, Equatable {
    var quota: Double = 500_000
    var usedQuota: Double = 0
    var remainQuota: Double { max(0, quota - usedQuota) }
}

// MARK: - 设置（one-api option 表的本地化子集）

enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct Settings: Codable, Equatable {
    var theme: AppTheme = .system
    var quotaInUSD: Bool = true            // one-api: 以美元为单位显示额度
    var initialTokenQuota: Double = 500_000 // one-api: 新用户初始额度
    var retryTimes: Int = 1                // one-api: 失败自动重试
    var maxRetriesPerRequest: Int = 0      // 单个请求的总尝试上限；0 = 无限重试（免费渠道老是中断，默认不限次数）
    var autoDisableThreshold: Int = 3      // one-api: ENABLE_METRIC 连续失败后禁用
    var completionRatio: Double = 1.33     // one-api: 补全倍率（3.5=1.33，4=2）
    var notifyOnFailure: Bool = true       // one-api: 报警推送（本地通知替代）
    var gatewayName: String = "兔子网关"
    var announcement: String = "所有渠道、令牌与额度数据只保存在这台 iPhone 上。"
    /// 渠道测试时发送的内容（对应 one-api 的 TEST_PROMPT）。
    /// 不预置任何提示词/私货：默认中性「你好」，可自行修改，留空时按「你好」发送。
    var testPrompt: String = "你好"

    // MARK: 稳定性（免费渠道极易中断，比 one-api 更细的轮换策略）
    var rotateKeysOnFailure: Bool = true   // 失败时自动切换到同渠道其他 Key
    var cooldownMinutes: Int = 5           // 容量/网络类失败后渠道冷却分钟数（期间不再选中）
    var streamFailover: Bool = true        // 流式尚未输出 token 前失败 → 自动切换渠道重试

    // MARK: 背景媒体（悬浮球悬浮球的舞台）
    var accent: Theme.Accent = .brand            // 系统控件强调色
    var backgroundKind: BackgroundKind = .aurora
    var backgroundAssetName: String?       // 沙盒 backgrounds 目录内的文件名
    var backgroundDim: Double = 0.35       // 压暗强度（保证内容可读）
    var backgroundBlur: Double = 12        // 背景模糊半径

    // MARK: 计费（new-api：表达式计费 / 缓存计费）
    var billingMode: BillingMode = .ratio            // 倍率模式 / 表达式模式
    var priceExpression: String = "prompt / 1000 * 0.002 + completion / 1000 * 0.006"
    var cacheDiscount: Double = 0.1                  // cache 命中 token 的减免比例

    // MARK: 渠道亲和与成功率降权（new-api：channel affinity / 自动降权）
    var channelAffinity: Bool = false                // 「令牌→渠道」成功后尽量保持
    var autoDegradeEnabled: Bool = true
    var autoDegradeThreshold: Double = 0.5           // 近 20 次成功率低于此值 → 有效权重 ×0.1

    // MARK: 敏感词（本地过滤，不依赖任何云服务）
    var sensitiveEnabled: Bool = false
    var sensitiveWords: [String] = []
    var sensitiveAction: SensitiveAction = .block    // block = 拦截请求；mask = 输出打码

    // MARK: 报警 Webhook（本地通知之外的推送，自填任意 Webhook 地址）
    var webhookURL: String = ""

    // MARK: 日志保留（one-api 的日志清理）
    var logRetentionDays: Int = 30   // 超过该天数的日志在启动时自动清理（0 = 永不自动清理）
}

/// 计费模式：默认按倍率；表达式模式按「{prompt}/{completion} 美元表达式」计价
enum BillingMode: String, Codable, CaseIterable, Identifiable {
    case ratio = "倍率模式"
    case expression = "表达式模式"
    var id: String { rawValue }
}

/// 敏感词处置：拦截请求 / 输出打码
enum SensitiveAction: String, Codable, CaseIterable, Identifiable {
    case block = "拦截请求"
    case mask = "输出打码"
    var id: String { rawValue }
}

/// 背景媒体类型：默认极光 / 用户图片 / 用户视频
enum BackgroundKind: String, Codable, CaseIterable, Identifiable {
    case aurora = "默认极光"
    case image = "图片"
    case video = "视频"
    var id: String { rawValue }
}

// MARK: - 失败分类与调用痕迹（错误恢复的契约）

/// 失败类型：决定「换 Key」还是「换渠道」以及是否进入冷却
enum FailureKind: String, Codable, CaseIterable, Identifiable {
    case keyAuth = "密钥/鉴权"    // 401/403：这个 Key 废了，同渠道其他 Key 也可能受影响 → 换 Key + 换渠道
    case capacity = "容量/限流"    // 429/5xx：渠道自身问题 → 换渠道 + 冷却
    case network = "网络/超时"     // 超时、断网 → 换渠道 + 冷却
    case unknown = "其他"          // 400 等无法归类 → 换渠道，不冷却
    var id: String { rawValue }

    /// 是否应当让渠道进入冷却
    var isRetriable: Bool { self == .capacity || self == .network }
}

// MARK: - 全部配置

struct AppData: Codable, Equatable {
    var schemaVersion: Int = 1
    var channels: [Channel] = []
    var tokens: [Token] = []
    var modelRates: [ModelRate] = []
    var modelMappings: [ModelMapping] = []
    var groups: [ChannelGroup] = [ChannelGroup(name: "default", rate: 1.0)]
    var redemptions: [RedemptionCode] = []
    var ledger: [QuotaLedgerEntry] = []
    var settings: Settings = Settings()
    var account: Account = Account()
    var disabledModels: [String] = []   // 模型广场里被停用的模型（全局）
    var affinity: [String: String] = [:] // 渠道亲和："token:<令牌ID>" → "<渠道ID>"
    var channelModelRates: [ChannelModelRate] = [] // 渠道 × 模型 独立倍率（one-api ability 表）
    var prompts: [PromptPreset] = []            // 提示词库（本地预设，不含内置）
    var createdAt: Date = Date()
}

/// 渠道 × 模型 独立倍率（对应 one-api 的 ability 表）
struct ChannelModelRate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var channelID: UUID = UUID()
    var model: String = ""
    var rate: Double = 1.0
}

// MARK: - 仪表盘统计

// 注意：calls7d 是元组数组，元组不支持自动合成 Equatable，
// 所以这里不能声明 Equatable（否则编译报 “does not conform to protocol 'Equatable'”）。
struct DashboardStats {
    var channelsTotal = 0
    var channelsEnabled = 0
    var channelsDisabledByFailure = 0
    var tokensTotal = 0
    var tokensUsable = 0
    var modelsCount = 0
    var todayCalls = 0
    var todayQuota = 0.0
    var todayTokens = 0
    var successRate7d = 1.0
    var calls7d: [(date: Date, calls: Int, quota: Double)] = []
}

// MARK: - 提示词库（本地预设；不含任何内置提示词，全部由用户自建）

struct PromptPreset: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var content: String = ""
    var tags: [String] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

// MARK: - 模型参数库（公开资料整理；用于自动匹配与展示）

/// 模型能力标签：自动识别「这个模型是干什么的」
enum ModelCapability: String, Codable, CaseIterable, Identifiable {
    case chat = "对话"
    case vision = "视觉"
    case audio = "音频"
    case tools = "工具调用"
    case thinking = "推理"
    case image = "绘图"
    case video = "视频"
    case embedding = "向量"
    case rerank = "重排"
    case longContext = "长上下文"
    var id: String { rawValue }
}

/// 一个模型的公开参数（无公开数据处留 0 / 空）
struct ModelSpec: Identifiable, Codable, Equatable {
    var model: String          // 规范名（匹配键，如 "gpt-4o-mini"）
    var vendor: String         // 厂商展示名
    var contextK: Int          // 上下文窗口（千 token，0 = 未公布）
    var maxOutputK: Int        // 最大输出（千 token，0 = 未公布）
    var inputPrice: Double     // 输入价（美元 / 1M tokens，0 = 免费或未公布）
    var outputPrice: Double    // 输出价（美元 / 1M tokens）
    var capabilities: [ModelCapability]
    var aliases: [String] = [] // 常见别名（如 "gpt4o"）
    var note: String? = nil    // 备注（知识截止 / 是否开源等）

    var id: String { model }
}

// MARK: - 日志（对应 one-api logs 表）

struct LogEntry: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var date: Date = Date()
    var channelName: String = ""
    var channelID: String?
    var vendor: String?
    var tokenName: String = ""
    var model: String = ""
    var group: String = "default"
    var stream: Bool = false
    var promptTokens: Int = 0
    var completionTokens: Int = 0
    var totalTokens: Int = 0
    var quota: Double = 0
    var latencyMs: Int = 0
    var status: Int = 200
    var error: String?
    var attempts: [AttemptTrace] = []   // 本次请求的全部尝试痕迹（含成功那次）
    var cachedTokens: Int = 0           // prompt cache 命中 token 数（用于缓存折扣计费）
}