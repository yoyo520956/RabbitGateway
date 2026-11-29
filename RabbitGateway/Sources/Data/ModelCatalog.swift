import Foundation

// ============================================================================
// RabbitGateway · 兔子网关 —— 内置模型参数库（完全离线，写死在代码里）
// ============================================================================
//
// 【数据来源】
//   各厂商官方公开资料整理（API 文档 / 定价页 / 模型卡片）：OpenAI、Anthropic、
//   Google、DeepSeek、智谱、阿里通义、字节豆包、腾讯混元、Moonshot、MiniMax、
//   阶跃星辰、零一万物、百川、讯飞星火、百度、xAI、Meta（开源权重）、Mistral、
//   Cohere、硅基流动 SiliconCloud、Groq / Together / Novita 托管、Amazon Nova、
//   以及 Ollama 本机常用开源模型。
//   - 价格单位统一为「美元 / 1M tokens」；免费或未公布填 0。
//   - 国内厂商的人民币牌价按 1 USD ≈ 7.2 CNY 折算成近似美元值，note 里注明
//     「折算价」；汇率与价格随时可能调整，实际以各平台当日价格为准。
//   - 上下文窗口（contextK）/ 最大输出（maxOutputK）单位是「千 token」，0 = 未公布。
//
// 【核验状态（2026-11）】
//   已抓取官方定价页逐条核对：DeepSeek（api-docs.deepseek.com）、智谱
//   （docs.bigmodel.cn/cn/guide/start/pricing）、Moonshot/Kimi（platform.kimi.com，
//   模型列表官方在售 kimi-k3.1-pro / kimi-k3，价格为 JS 表格未能取到 → 填 0 注明
//   「以官网为准」）、阿里百炼（help.aliyun.com，在售新代 qwen4-max / qwen3.7-plus /
//   qwen3.8-flash，价格为 JS 表格未能取到 → 填 0 注明「以官网为准」）。
//   OpenAI / Anthropic / Google / xAI / Mistral / Cohere / Amazon / Groq / Together /
//   Novita 等官网 2026-11 抓取失败（JS 渲染或网络受限），本节条目沿用其 2025 年公开
//   牌价，并在 note 注明「以官网为准」；上游下架或改名时以上游官方为准。
//   国内厂商人民币牌价统一按 1 USD ≈ 7.2 CNY 折算，note 注明「折算价」。
//   - capabilities（对话 / 视觉 / 音频 / 工具 / 推理 / 绘图 / 视频 / 向量 / 重排 /
//     长上下文）即「自动识别这个模型是干什么的」：按公开资料逐条填写。
//
// 【匹配规则（归一化）】
//   小写 → 去掉首尾空白与引号 → 去掉 "@…" 快照标记 → 去掉路径前缀
//   （openai/、anthropic/、models/、Qwen/、deepseek-ai/、meta-llama/、Pro/…）
//   → 去掉 "-latest"、"-instruct" 与日期尾巴（-2024-11-20 / -20241022 / -1106）
//   → 只保留字母与数字（连字符、点、下划线、冒号标签一律抹掉）。
//   命中顺序：规范名完全一致 → 别名一致 → 前缀 / 包含（同厂商优先、名称更具体优先）。
//   vendorHint 非空时优先返回该厂商条目（厂商名互相包含或命中内置同义词表）。
//
// 【autoRate】
//   one-api 语义下 rate 1 ≈ $2 / 1M tokens，故建议倍率
//   rate = max(0.01, (inputPrice + outputPrice * completionRatio) / 4)；
//   inputPrice = 0（免费）时返回 0.01（one-api 用最小倍率把免费模型也纳入计费体系）。
//
// 总量 250+ 条，宁多勿漏；无法确认的字段留 0 并在 note 注明「以官方为准」。
// ============================================================================

enum ModelCatalog {

    // MARK: - 厂商展示名（spec.vendor 用它，specs(vendor:) 与 lookup 同厂商优先都据此判断）

    private static let vOpenAI = "OpenAI"
    private static let vAnthropic = "Anthropic"
    private static let vGoogle = "Google"
    private static let vDeepSeek = "DeepSeek"
    private static let vZhipu = "智谱"
    private static let vQwen = "阿里"
    private static let vDoubao = "字节"
    private static let vHunyuan = "腾讯"
    private static let vMoonshot = "Moonshot"
    private static let vMiniMax = "MiniMax"
    private static let vStepFun = "阶跃星辰"
    private static let vLingyi = "零一万物"
    private static let vBaichuan = "百川"
    private static let vSpark = "讯飞星火"
    private static let vBaidu = "百度"
    private static let vXAI = "xAI"
    private static let vMeta = "Meta"
    private static let vMistral = "Mistral"
    private static let vCohere = "Cohere"
    private static let vSiliconFlow = "硅基流动"
    private static let vGroq = "Groq"
    private static let vTogether = "Together AI"
    private static let vNovita = "Novita AI"
    private static let vAmazon = "Amazon Nova"
    private static let vOllama = "Ollama 本机"

    /// 造一条 ModelSpec 的简写（纯数据，别处不需要）
    private static func spec(
        _ model: String, _ vendor: String, _ contextK: Int, _ maxOutputK: Int,
        _ inputPrice: Double, _ outputPrice: Double, _ caps: [ModelCapability],
        _ aliases: [String] = [], _ note: String? = nil
    ) -> ModelSpec {
        ModelSpec(model: model, vendor: vendor, contextK: contextK, maxOutputK: maxOutputK,
                  inputPrice: inputPrice, outputPrice: outputPrice, capabilities: caps,
                  aliases: aliases, note: note)
    }

    // ========================================================================
    // MARK: - 归一化（匹配键）
    // ========================================================================

    /// 已知路径前缀段：除以法分段后出现在首段的厂商/机构名一律剥掉
    /// （"openai/gpt-4o" → "gpt-4o"，"Qwen/Qwen2.5-7B-Instruct" → "qwen2.5-7b-instruct"）
    private static let knownVendorSegments: Set<String> = [
        "openai", "azure", "anthropic", "google", "models", "meta", "metallama",
        "mistral", "mistralai", "nousresearch", "thudm", "baai", "internlm",
        "blackforestlabs", "instantx", "pro", "funaudiollm", "neteaseyoudao",
        "netease", "raphaelai", "tencent", "tencenthunyuan", "aliyun", "bytedance",
        "volcengine", "stepfun", "moonshot", "zhipu", "chatglm", "baichuaninc",
        "baidu", "xai", "01ai", "xfyun", "xf-yun" , "spark", "sparkdesk",
        "deepseek", "deepseekai", "qwen", "doubao", "sensenova", "amazon",
        "cohere", "together", "groq", "novita", "ollama", "local", "hunyuan",
        "minimax", "lingyiwanwu", "01", "sparkapi"
    ]

    private static let reLatestInstruct = #"-(latest|instruct)$"#
    private static let reFullDate = #"-(19|20)\d{2}-\d{2}-\d{2}$"#
    private static let reCompactDate = #"-(19|20)\d{6}$"#
    private static let reShortDate = #"-\d{4}$"#

    /// 去掉 "-latest" / "-instruct" / 日期尾巴，循环到不能再剥为止
    private static func stripKnownSuffixes(_ raw: String) -> String {
        var t = raw
        var guardRound = 0
        while guardRound < 6 {
            guardRound += 1
            let before = t
            if let r = t.range(of: reLatestInstruct, options: .regularExpression) {
                t = String(t[..<r.lowerBound])
            } else if let r = t.range(of: reFullDate, options: .regularExpression) {
                t = String(t[..<r.lowerBound])
            } else if let r = t.range(of: reCompactDate, options: .regularExpression) {
                t = String(t[..<r.lowerBound])
            } else if let r = t.range(of: reShortDate, options: .regularExpression), t.count > 8 {
                t = String(t[..<r.lowerBound])
            }
            if t == before { break }
        }
        return t
    }

    /// 归一化：返回只含字母数字的小写匹配键（同时用于规范名与别名两侧，保证可比）
    private static func normalizedKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: "\"", with: "")
        s = s.replacingOccurrences(of: "'", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        // @ 快照标记（Azure / Google 常见，如 gpt-4o@latest、textembedding-gecko@003）
        if let at = s.firstIndex(of: "@") { s = String(s[..<at]) }
        // 路径前缀
        var segs = s.components(separatedBy: "/").filter { !$0.isEmpty }
        while segs.count > 1, let first = segs.first,
              knownVendorSegments.contains(first.replacingOccurrences(of: "-", with: "")) {
            segs.removeFirst()
        }
        var t = segs.joined(separator: "/")
        t = stripKnownSuffixes(t)
        // 只保留字母与数字：- . _ : 空格 全部抹掉
        var out = String.UnicodeScalarView()
        out.reserveCapacity(t.unicodeScalars.count)
        for ch in t.unicodeScalars where (ch.isASCII && CharacterSet.alphanumerics.contains(ch)) || !ch.isASCII {
            out.append(ch)
        }
        return String(out)
    }

    /// 厂商同义词：vendorHint 命中这些词时算「同厂商」
    private static let vendorHints: [String: String] = [
        "openai": vOpenAI, "gpt": vOpenAI, "azure": vOpenAI, "oai": vOpenAI,
        "anthropic": vAnthropic, "claude": vAnthropic,
        "google": vGoogle, "gemini": vGoogle, "gemma": vGoogle, "vertex": vGoogle,
        "deepseek": vDeepSeek, "r1": vDeepSeek,
        "zhipu": vZhipu, "chatglm": vZhipu, "glm": vZhipu, "bigmodel": vZhipu,
        "qwen": vQwen, "aliyun": vQwen, "dashscope": vQwen, "tongyi": vQwen, "通义": vQwen,
        "doubao": vDoubao, "volcengine": vDoubao, "volc": vDoubao, "bytedance": vDoubao, "ark": vDoubao,
        "hunyuan": vHunyuan, "tencent": vHunyuan, "腾讯": vHunyuan,
        "moonshot": vMoonshot, "kimi": vMoonshot, "月之暗面": vMoonshot,
        "minimax": vMiniMax, "abab": vMiniMax,
        "stepfun": vStepFun, "step": vStepFun, "阶跃": vStepFun,
        "lingyiwanwu": vLingyi, "01ai": vLingyi, "lingyi": vLingyi, "yi": vLingyi, "零一": vLingyi,
        "baichuan": vBaichuan, "百川": vBaichuan,
        "spark": vSpark, "xfyun": vSpark, "xunfei": vSpark, "讯飞": vSpark, "星火": vSpark,
        "baidu": vBaidu, "ernie": vBaidu, "qianfan": vBaidu, "文心": vBaidu,
        "xai": vXAI, "grok": vXAI,
        "meta": vMeta, "llama": vMeta, "facebook": vMeta,
        "mistral": vMistral, "mixtral": vMistral, "codestral": vMistral,
        "cohere": vCohere, "command": vCohere,
        "siliconflow": vSiliconFlow, "siliconcloud": vSiliconFlow, "硅基": vSiliconFlow, "sf": vSiliconFlow,
        "groq": vGroq,
        "together": vTogether, "together.ai": vTogether,
        "novita": vNovita,
        "amazon": vAmazon, "nova": vAmazon, "bedrock": vAmazon,
        "ollama": vOllama, "local": vOllama, "本机": vOllama
    ]

    private static func vendorMatches(_ vendor: String, hint: String) -> Bool {
        guard !hint.isEmpty else { return false }
        let v = vendor.lowercased()
        if v == hint || v.contains(hint) { return true }
        if let mapped = vendorHints[hint], mapped.lowercased() == v { return true }
        let squash = hint.replacingOccurrences(of: "-", with: "")
        if let mapped = vendorHints[squash], mapped.lowercased() == v { return true }
        return false
    }

    /// 同厂商优先 → 保持数组原顺序
    private static func pick(_ indices: [Int], hint: String) -> ModelSpec? {
        guard !indices.isEmpty else { return nil }
        if !hint.isEmpty, let hit = indices.first(where: { vendorMatches(all[$0].vendor, hint: hint) }) {
            return all[hit]
        }
        return all[indices[0]]
    }

    // MARK: 归一化索引（惰性构建：规范名索引 / 别名索引 / 规范名匹配键缓存）

    private static let canonicalIndex: [String: [Int]] = {
        var map: [String: [Int]] = [:]
        for (i, s) in all.enumerated() {
            let k = normalizedKey(s.model)
            if k.isEmpty { continue }
            map[k, default: []].append(i)
        }
        return map
    }()

    private static let aliasIndex: [String: [Int]] = {
        var map: [String: [Int]] = [:]
        for (i, s) in all.enumerated() {
            for a in s.aliases {
                let k = normalizedKey(a)
                if k.isEmpty { continue }
                map[k, default: []].append(i)
            }
        }
        return map
    }()

    private static let keyCache: [String] = {
        all.map { normalizedKey($0.model) }
    }()

    // ========================================================================
    // MARK: - 公开 API
    // ========================================================================

    // MARK: - OpenAI（Azure Retail Prices 交叉核验 2026-11）
    private static let openAI: [ModelSpec] = [
        ModelSpec(model: "gpt-6.2-astra", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 8.00, outputPrice: 60.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-6.2-astra", "6.2-astra"], note: "Azure 快照 2026-11：标准输入 $8、标准输出 $60（Gl）；Flex 输入 $4/输出 $30；缓存写 $10；上下文未公布，以官网为准"),
        ModelSpec(model: "gpt-6.2-sol", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 2.00, outputPrice: 10.00, capabilities: [.chat, .tools, .thinking], aliases: ["6.2-sol", "gpt-6.2-sol"], note: "Azure 快照 2026-11：短上下文标准 $2/$10，长上下文输入 $4；Flex 输入 $1；以官网为准"),
        ModelSpec(model: "gpt-6-astra", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 10.00, outputPrice: 60.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["gpt-6-astra"], note: "Azure 快照 2026-09/11：短上下文输入 $10、长上下文 $20；输出 $60（DZ）/Flex $25；DevDay 2026 发布"),
        ModelSpec(model: "gpt-6-sol", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 2.00, outputPrice: 10.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-6-sol"], note: "Azure 快照 2026-09：$2/$10 标准；GPT-6.1 Sol 约为 Astra 价 1/5（官方口径）"),
        ModelSpec(model: "gpt-6.1-sol", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 1.00, outputPrice: 11.00, capabilities: [.chat, .tools, .thinking], aliases: ["6.1-sol"], note: "Azure 快照 2026-09/10：Flex 输入 $1、标准输出 $11（DZ）；官方称价格约为 Astra 的 1/5"),
        ModelSpec(model: "gpt-6.1-terra", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 2.20, outputPrice: 5.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["6.1-terra", "gpt-6.1-terra"], note: "Azure 快照 2026-10：长上下文输入 $2.2（US East）、标准输出 $5；视觉理解+行动"),
        ModelSpec(model: "gpt-6-luna", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 0.20, outputPrice: 0.75, capabilities: [.chat, .tools, .thinking], aliases: ["6-luna"], note: "Azure 快照 2026-09/10：标准输出 $0.75、缓存写 $0.125；输入价为推断，以官网为准"),
        ModelSpec(model: "gpt-6-cyber", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["GPT-6 Cyber", "Daybreak"], note: "2026-11 发布，仅受信任访问（Daybreak），价格未公开"),
        ModelSpec(model: "gpt-5.6-sol", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 4.00, outputPrice: 20.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.6", "5.6-sol"], note: "Azure 快照 2026-09：短上下文输入 $4、缓存写 $5、长上下文输出 $30；上下文沿用 400K 推断"),
        ModelSpec(model: "gpt-5.6-terra", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 2.00, outputPrice: 24.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["5.6-terra"], note: "Azure 快照 2026-08：短上下文输入 $2、输出 $24（PP）；以官网为准"),
        ModelSpec(model: "gpt-5.6-luna", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0.20, outputPrice: 1.20, capabilities: [.chat, .tools, .thinking], aliases: ["5.6-luna"], note: "Azure 快照 2026-08/09：短上下文输入 $0.2、输出 $1.2；以官网为准"),
        ModelSpec(model: "gpt-5.6-cyber", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Daybreak Red: GPT-5.6 Cyber"], note: "Daybreak Red 网络安全专用，企业受信访问，价格未公开"),
        ModelSpec(model: "gpt-5.5", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 5.00, outputPrice: 30.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.5", "chat-latest 08062026"], note: "Azure 快照 2026-08：chat-latest 输入 $5、输出 $30；标准价以官网为准"),
        ModelSpec(model: "gpt-5.4", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 2.50, outputPrice: 15.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.4"], note: "Azure 快照 2026-03：短上下文 $2.5/$15，长上下文 $5/$22.5，Batch 半价；Flex 输入 $1.25"),
        ModelSpec(model: "gpt-5.4-pro", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 30.00, outputPrice: 180.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.4-pro"], note: "Azure 快照 2026-03：长上下文输出可达 $270；Batch 输入 $15"),
        ModelSpec(model: "gpt-5.4-mini", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0.75, outputPrice: 4.50, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5.4-mini"], note: "Azure 快照：缓存输入 $0.075→输入 $0.75，输出 $4.95(DZ)≈$4.5；以官网为准"),
        ModelSpec(model: "gpt-5.4-nano", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0.20, outputPrice: 1.25, capabilities: [.chat, .tools], aliases: ["gpt-5.4-nano"], note: "Azure 快照：输出 $1.25；输入价由缓存价推断，以官网为准"),
        ModelSpec(model: "gpt-5.3-codex", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.75, outputPrice: 14.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5.3-codex"], note: "Azure 快照 2026-03（DZ $1.925/$15.4 折算）；代码专用；以官网为准"),
        ModelSpec(model: "gpt-5.2", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.75, outputPrice: 14.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.2", "GPT 5.2 chat"], note: "Azure 快照 2025-12/2026：缓存输入 $0.175、标准输出 $14；以官网为准"),
        ModelSpec(model: "gpt-5.2-pro", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 21.00, outputPrice: 168.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["gpt-5.2-pro"], note: "Azure 快照 2025-12：Batch 输入 $10.5、标准输出 $168；以官网为准"),
        ModelSpec(model: "gpt-5.1", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.25, outputPrice: 10.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5.1", "gpt-5.1-chat"], note: "Azure 快照 2025-11：聊天输入 $1.25、缓存 $0.125；Codex $1.25/$10"),
        ModelSpec(model: "gpt-5.1-codex", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.25, outputPrice: 10.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5.1-codex"], note: "Azure 快照 2025-11：$1.25/$10；mini 版 $0.25/$2；codex-max 输入 $1.375(DZ)"),
        ModelSpec(model: "gpt-5.1-codex-max", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 2.75, outputPrice: 10.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5.1-codex-max"], note: "Azure 快照 2025-12：max 输入 $1.375(DZ)，标准价以官网为准"),
        ModelSpec(model: "gpt-5-codex", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.25, outputPrice: 10.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5-codex"], note: "2025-09 代码专用（GPT-5-Codex）；公开牌价 $1.25/$10；以官网为准"),
        ModelSpec(model: "gpt-5.1-mini", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5.1-mini"], note: "2025-11 轻量档；价格未公布（codex-mini 档 $0.25/$2 见 gpt-5.1-codex）；以官网为准"),
        ModelSpec(model: "gpt-5-pro", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 15.00, outputPrice: 120.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["gpt-5-pro"], note: "Azure 快照 2025-10：Batch 输入 $7.5；输出价以官网为准"),
        ModelSpec(model: "gpt-5", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 1.25, outputPrice: 10.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["gpt-5", "gpt-5-2025-08-07"], note: "Azure 快照 2025-08：缓存输入 $0.125、Batch 输出 $5"),
        ModelSpec(model: "gpt-5-mini", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0.25, outputPrice: 2.00, capabilities: [.chat, .tools, .thinking], aliases: ["gpt-5-mini"], note: "Azure 快照 2025-08：$0.25/$2；Batch $0.125/$1"),
        ModelSpec(model: "gpt-5-nano", vendor: "OpenAI", contextK: 400, maxOutputK: 128, inputPrice: 0.05, outputPrice: 0.40, capabilities: [.chat, .tools], aliases: ["gpt-5-nano"], note: "Azure 快照 2025-08：$0.05/$0.40；Batch 输入 $0.0275"),
        ModelSpec(model: "gpt-4.1", vendor: "OpenAI", contextK: 1050, maxOutputK: 32, inputPrice: 2.00, outputPrice: 8.00, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["gpt-4.1-2025-04-14"], note: "2025-04；1M 上下文；Azure 区域价 $2.2 输入"),
        ModelSpec(model: "gpt-4.1-mini", vendor: "OpenAI", contextK: 1050, maxOutputK: 32, inputPrice: 0.40, outputPrice: 1.60, capabilities: [.chat, .vision, .tools, .longContext], aliases: [], note: "以官网为准"),
        ModelSpec(model: "gpt-4.1-nano", vendor: "OpenAI", contextK: 1050, maxOutputK: 32, inputPrice: 0.10, outputPrice: 0.40, capabilities: [.chat, .tools, .longContext], aliases: [], note: "Azure 快照：缓存输入 $0.025"),
        ModelSpec(model: "gpt-4o", vendor: "OpenAI", contextK: 128, maxOutputK: 16, inputPrice: 2.50, outputPrice: 10.00, capabilities: [.chat, .vision, .audio, .tools], aliases: ["gpt-4o-2024-11-20", "gpt-4o-2024-08-06"], note: "快照合并；Azure 缓存输入 $1.25"),
        ModelSpec(model: "gpt-4o-mini", vendor: "OpenAI", contextK: 128, maxOutputK: 16, inputPrice: 0.15, outputPrice: 0.60, capabilities: [.chat, .vision, .audio, .tools], aliases: ["gpt-4o-mini-2024-07-18"], note: "快照合并；以官网为准"),
        ModelSpec(model: "gpt-4o-realtime", vendor: "OpenAI", contextK: 128, maxOutputK: 4, inputPrice: 5.00, outputPrice: 20.00, capabilities: [.chat, .audio, .tools], aliases: ["gpt-4o-realtime-preview", "gpt-4o-realtime-preview-2024-12-17"], note: "文本价 $5/$20；音频价 $100/$200（Azure 快照）；以官网为准"),
        ModelSpec(model: "o1", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 15.00, outputPrice: 60.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["o1-2024-12-17"], note: "Azure 快照：输入 $15、输出 $66(DZ)；o1-pro $150/$600 以官网为准"),
        ModelSpec(model: "o1-pro", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 150.00, outputPrice: 600.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "以官网为准"),
        ModelSpec(model: "o3", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 10.00, outputPrice: 40.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["o3-2025-04-16"], note: "2025-04；快照价下调后；以官网为准"),
        ModelSpec(model: "o3-pro", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 20.00, outputPrice: 80.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "Azure 快照：Batch 输入 $10"),
        ModelSpec(model: "o3-mini", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 1.10, outputPrice: 4.40, capabilities: [.chat, .tools, .thinking], aliases: ["o3-mini-2025-01-31"], note: "Azure 快照：输入 $1.21(DZ)、Batch 输出 $2.42"),
        ModelSpec(model: "o4-mini", vendor: "OpenAI", contextK: 200, maxOutputK: 100, inputPrice: 1.10, outputPrice: 4.40, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["o4-mini-2025-04-16"], note: "Azure 快照：Batch 输出 $2.2"),
        ModelSpec(model: "gpt-4-turbo", vendor: "OpenAI", contextK: 128, maxOutputK: 4, inputPrice: 10.00, outputPrice: 30.00, capabilities: [.chat, .vision, .tools], aliases: ["gpt-4-turbo-2024-04-09"], note: "Azure 快照：输入 $10/1K→$10/M；以官网为准"),
        ModelSpec(model: "gpt-4", vendor: "OpenAI", contextK: 8, maxOutputK: 4, inputPrice: 30.00, outputPrice: 60.00, capabilities: [.chat, .tools], aliases: ["gpt-4-0613"], note: "Azure 快照：输入 $30/1K；以官网为准"),
        ModelSpec(model: "gpt-3.5-turbo", vendor: "OpenAI", contextK: 16, maxOutputK: 4, inputPrice: 0.50, outputPrice: 1.50, capabilities: [.chat, .tools], aliases: ["gpt-3.5-turbo-0125"], note: "以官网为准"),
        ModelSpec(model: "dall-e-3", vendor: "OpenAI", contextK: 4, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["dall-e-3"], note: "按张计费：标准 1024×1024 $0.04、1792×1024 $0.08、HD $0.08-0.12/张；以官网为准"),
        ModelSpec(model: "gpt-image-1", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 10.00, outputPrice: 40.00, capabilities: [.image, .vision], aliases: ["gpt-image-1"], note: "文本输入 $10/1M、图像输入 $5/1M、图像输出按质量/面积计费（约 $20-190/1M 等效）；以官网为准"),
        ModelSpec(model: "gpt-image-1.5", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 8.80, outputPrice: 35.20, capabilities: [.image, .vision], aliases: ["gpt img 1.5"], note: "Azure 快照 2026-11：图像输入 $8.8、图像输出 $35.2/1M；以官网为准"),
        ModelSpec(model: "whisper-1", vendor: "OpenAI", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["whisper"], note: "按分钟计费 $0.006/min；以官网为准"),
        ModelSpec(model: "gpt-realtime-2.1", vendor: "OpenAI", contextK: 128, maxOutputK: 4, inputPrice: 32.00, outputPrice: 64.00, capabilities: [.chat, .audio, .tools], aliases: ["gpt-realtime-2", "gpt rt 1.5"], note: "Azure 快照 2026-11：音频输入 $32/1M、音频输出 $64/1M；以官网为准"),
        ModelSpec(model: "gpt-realtime", vendor: "OpenAI", contextK: 128, maxOutputK: 4, inputPrice: 32.00, outputPrice: 64.00, capabilities: [.chat, .audio, .tools], aliases: ["gpt-realtime-2025-08-28"], note: "2025-08 GA 实时语音版；公开牌价音频输入 $32/1M、音频输出 $64/1M（文本价以官网为准）"),
        ModelSpec(model: "omni-moderation", vendor: "OpenAI", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["omni-moderation-latest", "text-moderation-latest"], note: "免费"),
        ModelSpec(model: "computer-use-preview", vendor: "OpenAI", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: [], note: "2025-03 预览；仅特定开发者，价格未公开，以官网为准"),
        ModelSpec(model: "gpt-oss-safeguard-120b", vendor: "OpenAI", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["gpt-oss-safeguard-20b"], note: "开放权重安全分类模型；Bedrock 在售；价格以官网为准")
    ]

    // MARK: - 中国厂商（官方定价页抓取，汇率 7.2）
    private static let china: [ModelSpec] = [
        ModelSpec(model: "doubao-seed-evolving", vendor: "字节豆包", contextK: 1024, maxOutputK: 0, inputPrice: 0.83, outputPrice: 4.17, capabilities: [.chat, .tools, .thinking, .longContext], aliases: [], note: "官方 6元/30元每 1M tokens，缓存命中 1.2元；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.1-pro", vendor: "字节豆包", contextK: 1024, maxOutputK: 0, inputPrice: 0.83, outputPrice: 4.17, capabilities: [.chat, .tools, .thinking, .longContext], aliases: [], note: "官方 6元/30元每 1M tokens（输入≤1024K）；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.1-lite", vendor: "字节豆包", contextK: 1024, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0.38, capabilities: [.chat, .tools, .audio], aliases: [], note: "官方 0.8元/2.7元每 1M tokens（非音频输入），音频输入 12元；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.1-turbo", vendor: "字节豆包", contextK: 256, maxOutputK: 0, inputPrice: 0.42, outputPrice: 2.08, capabilities: [.chat, .tools], aliases: [], note: "官方 3元/15元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.0-pro", vendor: "字节豆包", contextK: 256, maxOutputK: 0, inputPrice: 0.44, outputPrice: 2.22, capabilities: [.chat, .tools], aliases: [], note: "官方分段计费 3.2 元/16元(≤32K)、4.8/24(32-128K]、9.6/48(128-256K]；取首档，汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.0-lite", vendor: "字节豆包", contextK: 256, maxOutputK: 0, inputPrice: 0.08, outputPrice: 0.5, capabilities: [.chat, .tools, .audio], aliases: [], note: "官方分段 0.6元/3.6元(≤32K)、0.9/5.4、1.8/10.8；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-2.0-mini", vendor: "字节豆包", contextK: 256, maxOutputK: 0, inputPrice: 0.03, outputPrice: 0.28, capabilities: [.chat, .tools], aliases: [], note: "官方分段 0.2元/2元(≤32K)、0.4/4、0.8/8；汇率7.2换算"),
        ModelSpec(model: "doubao-seed-character", vendor: "字节豆包", contextK: 128, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0.28, capabilities: [.chat], aliases: [], note: "官方 0.8元/2元(≤32K)、1.2元/6元(32-128K]；角色扮演"),
        ModelSpec(model: "doubao-seed-translation", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 0.17, outputPrice: 0.5, capabilities: [.chat], aliases: [], note: "官方 1.2元/3.6元每 1M tokens；领域翻译模型"),
        ModelSpec(model: "doubao-seedream-4-0", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 0.028, outputPrice: 0, capabilities: [.image], aliases: ["doubao-seedream-3.0"], note: "官方 输出图0.2 元/张、输入免费；单位美元 / 张，汇率7.2换算"),
        ModelSpec(model: "doubao-seedream-5-0-pro", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 0.042, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方 单图 P≤2.61M 0.30 元/张、P>2.61M 0.60元；输入 0.02 元/张；汇率7.2换算"),
        ModelSpec(model: "doubao-seedream-5-0-flash", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方标注输入免费、输出限时免费"),
        ModelSpec(model: "seedance-2.5", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 9.72, outputPrice: 0, capabilities: [.video], aliases: ["doubao-seedance"], note: "官方 480p/720p 70 元/百万 tokens；单位美元/百万 tokens，汇率7.2换算"),
        ModelSpec(model: "doubao-seed3d-2.0", vendor: "字节豆包", contextK: 0, maxOutputK: 0, inputPrice: 0.33, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方 2.4元/次；单位美元/次，汇率7.2换算"),
        ModelSpec(model: "hunyuan-a13b", vendor: "腾讯混元", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0.28, capabilities: [.chat, .tools, .longContext], aliases: [], note: "官方 0.5元/2元每 1M tokens；新用户 100万 tokens免费额度1年；汇率7.2换算"),
        ModelSpec(model: "hunyuan-role-latest", vendor: "腾讯混元", contextK: 0, maxOutputK: 0, inputPrice: 0.33, outputPrice: 1.33, capabilities: [.chat], aliases: [], note: "官方 2.4元/9.6元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "hunyuan-translation", vendor: "腾讯混元", contextK: 0, maxOutputK: 0, inputPrice: 0.17, outputPrice: 0.5, capabilities: [.chat], aliases: [], note: "官方 1.2元/3.6元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "hunyuan-turbos-vision", vendor: "腾讯混元", contextK: 0, maxOutputK: 0, inputPrice: 0.42, outputPrice: 1.25, capabilities: [.vision], aliases: [], note: "官方 3元/9元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "ernie-5.5-flash", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.28, outputPrice: 1.11, capabilities: [.chat, .tools, .thinking], aliases: ["ERNIE-5.5-Flash-Preview"], note: "官方 高峰 2元/8元每 1M；闲时半价 1元/4元；汇率7.2换算"),
        ModelSpec(model: "ernie-5.1", vendor: "百度", contextK: 128, maxOutputK: 0, inputPrice: 0.56, outputPrice: 2.5, capabilities: [.chat, .tools], aliases: [], note: "官方 输入≤32K 4元/18元每 1M；32-128K 6元/22元；汇率7.2换算"),
        ModelSpec(model: "ernie-light-dt", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 1.11, outputPrice: 3.89, capabilities: [.chat], aliases: [], note: "官方 8元/28元每 1M，缓存命中 0.0008 元/千；汇率7.2换算"),
        ModelSpec(model: "embedding-v1", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0, capabilities: [.embedding], aliases: ["qianfan-embedding"], note: "官方 0.5 元/百万 tokens；汇率7.2换算"),
        ModelSpec(model: "bge-large-en", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0, capabilities: [.embedding], aliases: [], note: "官方 0.5 元/百万 tokens；汇率7.2换算"),
        ModelSpec(model: "bce-reranker-base", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0, capabilities: [.rerank], aliases: [], note: "官方 0.5 元/百万 tokens；汇率7.2换算"),
        ModelSpec(model: "qianfan-ocr", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.06, outputPrice: 0.25, capabilities: [.vision], aliases: [], note: "官方 0.45元/1.8元每 1M；汇率7.2换算"),
        ModelSpec(model: "paddleocr-vl", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.025, outputPrice: 0, capabilities: [.vision], aliases: [], note: "官方 0.18元/页（限时 5折）；单位美元/页，汇率7.2换算"),
        ModelSpec(model: "musesteamer-air-image", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.007, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方 0.05 元/张（1024x1024）；单位美元 / 张，汇率7.2换算"),
        ModelSpec(model: "musesteamer-air-i2v", vendor: "百度", contextK: 0, maxOutputK: 0, inputPrice: 0.14, outputPrice: 0, capabilities: [.video], aliases: [], note: "官方 5秒1元；单位美元/次(5秒)，汇率7.2换算"),
        ModelSpec(model: "minimax-m3", vendor: "MiniMax", contextK: 1024, maxOutputK: 0, inputPrice: 0.29, outputPrice: 1.17, capabilities: [.chat, .tools, .thinking], aliases: [], note: "官方 ≤512K 输入永久五折 2.1元/8.4元，>512K 4.2元/16.8元；汇率7.2换算"),
        ModelSpec(model: "minimax-m2.5", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 0.29, outputPrice: 1.17, capabilities: [.chat, .thinking], aliases: [], note: "百炼 2.1元/8.4元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "speech-2.8-hd", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 48.61, outputPrice: 0, capabilities: [.audio], aliases: ["speech-02-hd"], note: "官方 3.5元/万字符=350 元/百万字符；单位美元/百万字符，汇率7.2换算"),
        ModelSpec(model: "speech-2.8-turbo", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 27.78, outputPrice: 0, capabilities: [.audio], aliases: ["speech-02-turbo"], note: "官方 2元/万字符=200 元/百万字符；汇率7.2换算"),
        ModelSpec(model: "minimax-asr", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 0.35, outputPrice: 0, capabilities: [.audio], aliases: ["Speech-to-Text"], note: "官方 2.5元/小时；单位美元/小时，汇率7.2换算"),
        ModelSpec(model: "minimax-h3-image", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 2.08, outputPrice: 3.47, capabilities: [.image], aliases: ["MiniMax-H3-Image"], note: "官方 文本输入 15元、图片输入 10元、图片输出25元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "minimax-h3-video", vendor: "MiniMax", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0, capabilities: [.video], aliases: ["MiniMax-H3"], note: "官方 768P 0.5元/秒、2K 0.8元/秒；单位美元/秒，汇率7.2换算"),
        ModelSpec(model: "step-5-preview", vendor: "阶跃星辰", contextK: 1024, maxOutputK: 0, inputPrice: 0.97, outputPrice: 2.78, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: [], note: "官方 7元/20元每 1M tokens，缓存命中 0.70元；汇率7.2换算；1M上下文"),
        ModelSpec(model: "step-3.7-flash", vendor: "阶跃星辰", contextK: 256, maxOutputK: 0, inputPrice: 0.19, outputPrice: 1.13, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 1.35元/8.1元每 1M tokens，缓存命中 0.27元；汇率7.2换算"),
        ModelSpec(model: "step-3.5-flash", vendor: "阶跃星辰", contextK: 256, maxOutputK: 0, inputPrice: 0.1, outputPrice: 0.29, capabilities: [.chat, .tools, .thinking], aliases: [], note: "官方 0.7元/2.1元每 1M tokens，缓存命中 0.14元；汇率7.2换算"),
        ModelSpec(model: "step-1o-turbo-vision", vendor: "阶跃星辰", contextK: 32, maxOutputK: 0, inputPrice: 0.35, outputPrice: 1.11, capabilities: [.vision], aliases: ["Step-1o-Turbo-Vision"], note: "官方 2.5元/8元每 1M tokens，缓存命中 0.5元；汇率7.2换算"),
        ModelSpec(model: "stepaudio-3-realtime", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 5.42, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 39元/会话小时；单位美元/会话小时，汇率7.2换算"),
        ModelSpec(model: "stepaudio-3-tts", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 13.19, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 95 元/百万计费字符；单位美元/百万字符，汇率7.2换算"),
        ModelSpec(model: "step-tts-2", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 3.89, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 280 元/百万字符=28元/万字符；汇率7.2换算"),
        ModelSpec(model: "step-tts-mini", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 1.25, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 90 元/百万字符=9元/万字符；单次≤1000 字符"),
        ModelSpec(model: "step-asr", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 0.13, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 0.9元/小时；实时/离线；单文件≤100MB"),
        ModelSpec(model: "stepaudio-2.5-realtime", vendor: "阶跃星辰", contextK: 0, maxOutputK: 0, inputPrice: 1.81, outputPrice: 12.5, capabilities: [.audio], aliases: [], note: "官方 13元/90元每 1M tokens；汇率7.2换算；实时语音"),
        ModelSpec(model: "qwen3.8-max", vendor: "阿里云", contextK: 1024, maxOutputK: 128, inputPrice: 1.67, outputPrice: 5.0, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: [], note: "官方 12元/36元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "qwen3.8-omni-flash", vendor: "阿里云", contextK: 1024, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0.38, capabilities: [.chat, .vision, .audio, .tools], aliases: [], note: "官方 0.8元/2.7元每 1M tokens，缓存命中 0.1元；全模态"),
        ModelSpec(model: "qwen3.8-2.4t-a95b", vendor: "阿里云", contextK: 1024, maxOutputK: 0, inputPrice: 1.67, outputPrice: 5.0, capabilities: [.chat, .tools, .thinking], aliases: [], note: "官方开源版 12元/36元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "qwen3.7-flash", vendor: "阿里云", contextK: 1024, maxOutputK: 0, inputPrice: 0.03, outputPrice: 0.11, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 ≤32K 0.2元/0.8元每 1M，32-256K 0.6/2.4、256K-1M 1.2/4.8；汇率7.2换算"),
        ModelSpec(model: "qwen3.6-plus", vendor: "阿里云", contextK: 1024, maxOutputK: 64, inputPrice: 0.28, outputPrice: 1.67, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 ≤256K 2元/12元每 1M，256K-1M 8元/48元；汇率7.2换算"),
        ModelSpec(model: "qwen3.6-flash", vendor: "阿里云", contextK: 1024, maxOutputK: 64, inputPrice: 0.17, outputPrice: 1.0, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 ≤256K 1.2元/7.2元每 1M，256K-1M 4.8/28.8；汇率7.2换算"),
        ModelSpec(model: "qwen3.5-plus", vendor: "阿里云", contextK: 1024, maxOutputK: 64, inputPrice: 0.11, outputPrice: 0.67, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 ≤128K 0.8元/4.8元每 1M，128-256K 2/12、256K-1M 4/24；汇率7.2换算"),
        ModelSpec(model: "qwen3.5-flash", vendor: "阿里云", contextK: 1024, maxOutputK: 64, inputPrice: 0.03, outputPrice: 0.28, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "官方 ≤128K 0.2元/2元每 1M，128-256K 0.8/8、256K-1M 1.2/12；汇率7.2换算"),
        ModelSpec(model: "qwen3.5-397b-a17b", vendor: "阿里云", contextK: 256, maxOutputK: 32, inputPrice: 0.17, outputPrice: 1.0, capabilities: [.chat, .tools, .thinking], aliases: [], note: "官方 ≤128K 1.2元/7.2元每 1M，128-256K 3/18；汇率7.2换算"),
        ModelSpec(model: "qwen3.5-122b-a10b", vendor: "阿里云", contextK: 256, maxOutputK: 32, inputPrice: 0.11, outputPrice: 0.89, capabilities: [.chat, .tools, .thinking], aliases: [], note: "官方 ≤128K 0.8元/6.4元每 1M；汇率7.2换算"),
        ModelSpec(model: "qwen3.5-ocr", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.07, outputPrice: 0.28, capabilities: [.vision], aliases: [], note: "官方 0.5元/2元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "qwen-vl-ocr", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.04, outputPrice: 0.07, capabilities: [.vision], aliases: ["qwen-vl-ocr-2025-11-20"], note: "官方 0.3元/0.5元每 1M tokens；100万 tokens免费额度"),
        ModelSpec(model: "qwen3-coder-flash", vendor: "阿里云", contextK: 1024, maxOutputK: 64, inputPrice: 0.14, outputPrice: 0.56, capabilities: [.chat, .tools, .thinking], aliases: ["qwen3-coder-plus"], note: "官方 ≤32K 1元/4元每 1M，32-128K 1.5/6、128-256K 2.5/10、256K-1M 5/25；汇率7.2换算"),
        ModelSpec(model: "qwen-mt-plus", vendor: "阿里云", contextK: 16, maxOutputK: 0, inputPrice: 0.25, outputPrice: 0.75, capabilities: [.chat], aliases: [], note: "官方 1.8元/5.4元每 1M tokens；翻译"),
        ModelSpec(model: "qwen-mt-flash", vendor: "阿里云", contextK: 16, maxOutputK: 0, inputPrice: 0.1, outputPrice: 0.27, capabilities: [.chat], aliases: [], note: "官方 0.7元/1.95元每 1M tokens"),
        ModelSpec(model: "qwen-doc-turbo", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.08, outputPrice: 0.14, capabilities: [.chat], aliases: [], note: "官方 0.6元/1元每 1M tokens；文档抽取"),
        ModelSpec(model: "qwen-deep-research", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 7.5, outputPrice: 22.64, capabilities: [.chat, .tools], aliases: [], note: "官方 54元/163元每 1M tokens；深入研究"),
        ModelSpec(model: "qwen-image-3.0-pro", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.035, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方 1K 0.25 元/张、2K 0.5 元/张；单位美元 / 张，汇率7.2换算"),
        ModelSpec(model: "qwen-image-2.1-pro", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.035, outputPrice: 0, capabilities: [.image], aliases: ["wanx2.1-text-to-image"], note: "官方 0.25 元/张；10张免费额度"),
        ModelSpec(model: "qwen-image-2.1-turbo", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.014, outputPrice: 0, capabilities: [.image], aliases: [], note: "官方 0.1 元/张"),
        ModelSpec(model: "wan2.7-image-pro", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.069, outputPrice: 0, capabilities: [.image], aliases: ["wan2.7-image"], note: "官方 0.5 元/张（wan2.7-image 0.2 元/张）；50张免费额度"),
        ModelSpec(model: "wan2.6-t2i", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.028, outputPrice: 0, capabilities: [.image], aliases: ["wan2.5-t2i-preview"], note: "官方 0.2 元/张；万相文生图"),
        ModelSpec(model: "wanx2.1-imageedit", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.019, outputPrice: 0, capabilities: [.image], aliases: ["seed-edit"], note: "官方 0.14 元/张；通用图像编辑"),
        ModelSpec(model: "qwen3-asr-flash", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0, capabilities: [.audio], aliases: ["paraformer-realtime"], note: "官方 0.00022元/秒=0.792元/小时；实时版0.00033元/秒；10小时免费额度"),
        ModelSpec(model: "paraformer-v2", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.04, outputPrice: 0, capabilities: [.audio], aliases: ["paraformer-realtime-v2"], note: "官方 0.00008元/秒=0.288元/小时；每月10小时免费"),
        ModelSpec(model: "fun-asr", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 0.00022元/秒；实时0.00033元/秒"),
        ModelSpec(model: "qwen-audio-3.1-asr-flash", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0.38, capabilities: [.audio], aliases: [], note: "官方 0.8元/2.7元每 1M tokens"),
        ModelSpec(model: "qwen3-tts-flash", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 11.11, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 0.8元/万字符=80 元/百万字符；单位美元/百万字符"),
        ModelSpec(model: "qwen3-tts-flash-realtime", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 13.89, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 1元/万字符=100 元/百万字符"),
        ModelSpec(model: "cosyvoice-v3.5-plus", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 20.83, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 1.5元/万字符=150 元/百万字符；v3.5-flash 0.8元/万字符"),
        ModelSpec(model: "sambert", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 13.89, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 1元/万字符=100 元/百万字符；每模型每月3万字符免费"),
        ModelSpec(model: "qwen-audio-3.1-realtime-flash", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.21, outputPrice: 0.62, capabilities: [.audio], aliases: [], note: "官方 文本输入 1.5元/音频输入 6元，输出文本4.5元/音频12元每 1M；取低档"),
        ModelSpec(model: "qwen-voice-enrollment", vendor: "阿里云", contextK: 0, maxOutputK: 0, inputPrice: 0.0014, outputPrice: 0, capabilities: [.audio], aliases: [], note: "官方 0.01元/音色；1000个免费"),
        ModelSpec(model: "deepseek-ai/DeepSeek-V4.1-Flash", vendor: "硅基流动", contextK: 1024, maxOutputK: 384, inputPrice: 0.28, outputPrice: 1.11, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "SiliconFlow 高峰 2元/8元每 1M，闲时 1 元/4元；汇率7.2换算"),
        ModelSpec(model: "deepseek-ai/DeepSeek-V4-Flash", vendor: "硅基流动", contextK: 1024, maxOutputK: 384, inputPrice: 0.42, outputPrice: 1.25, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 闲时1.5元/4.5元、高峰 3元/9元每 1M；汇率7.2换算"),
        ModelSpec(model: "deepseek-ai/DeepSeek-V4-Pro", vendor: "硅基流动", contextK: 1024, maxOutputK: 384, inputPrice: 1.67, outputPrice: 3.33, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 12元/24元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "Qwen/Qwen3.8-27B", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.42, outputPrice: 1.67, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 3元/12元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "Qwen/Qwen3.6-35B-A3B", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.25, outputPrice: 1.5, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 1.8元/10.8元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "Qwen/Qwen3.5-35B-A3B", vendor: "硅基流动", contextK: 128, maxOutputK: 0, inputPrice: 0.06, outputPrice: 0.44, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow ≤128K 0.4元/3.2元每 1M，≥128K 1.6/12.8；汇率7.2换算"),
        ModelSpec(model: "Qwen/Qwen3.5-27B", vendor: "硅基流动", contextK: 128, maxOutputK: 0, inputPrice: 0.08, outputPrice: 0.67, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow ≤128K 0.6元/4.8元每 1M；汇率7.2换算"),
        ModelSpec(model: "zai-org/GLM-5.3-Flash", vendor: "硅基流动", contextK: 1024, maxOutputK: 128, inputPrice: 0.11, outputPrice: 0.39, capabilities: [.chat, .vision, .tools, .thinking], aliases: [], note: "SiliconFlow 0.8元/2.8元每 1M，缓存 0.23 元；汇率7.2换算"),
        ModelSpec(model: "zai-org/GLM-5.3", vendor: "硅基流动", contextK: 1024, maxOutputK: 128, inputPrice: 1.11, outputPrice: 3.89, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 8元/28元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "THUDM/GLM-4-32B-0414", vendor: "硅基流动", contextK: 32, maxOutputK: 0, inputPrice: 0.26, outputPrice: 0.26, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 1.89元/1.89元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "THUDM/GLM-Z1-9B-0414", vendor: "硅基流动", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: [], note: "SiliconFlow 标注免费"),
        ModelSpec(model: "Pro/moonshotai/Kimi-K2.6", vendor: "硅基流动", contextK: 256, maxOutputK: 0, inputPrice: 0.9, outputPrice: 3.75, capabilities: [.chat, .tools, .thinking], aliases: [], note: "SiliconFlow 6.5元/27元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "inclusionAI/Ling-flash-2.0", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.14, outputPrice: 0.56, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 蚂蚁百灵 1元/4元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "tencent/Hy4-preview", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.83, outputPrice: 2.5, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 腾讯混元 6元/18元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "tencent/Hunyuan-MT-7B", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: [], note: "SiliconFlow 标注免费"),
        ModelSpec(model: "meituan-longcat/LongCat-2.0", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.69, outputPrice: 2.78, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 美团 5元/20元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "ByteDance-Seed/Seed-OSS-36B-Instruct", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.21, outputPrice: 0.56, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 1.5元/4元每 1M tokens；汇率7.2换算"),
        ModelSpec(model: "XingChenAGI/Xing4.1-Preview", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: [], note: "SiliconFlow 天翼 AI 标注免费"),
        ModelSpec(model: "FunAudioLLM/CosyVoice2-0.5B", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 6.94, outputPrice: 0, capabilities: [.audio], aliases: [], note: "SiliconFlow 0.05 元/千字符=50 元/百万字符；汇率7.2换算"),
        ModelSpec(model: "Qwen/Qwen3-ASR-1.7B", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.11, outputPrice: 0, capabilities: [.audio], aliases: [], note: "SiliconFlow 0.00022元/秒=0.792元/小时；汇率7.2换算"),
        ModelSpec(model: "Kwai-Kolors/Kolors", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: [], note: "SiliconFlow 标注免费生图"),
        ModelSpec(model: "Tongyi-MAI/Z-Image-Turbo", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.014, outputPrice: 0, capabilities: [.image], aliases: [], note: "SiliconFlow 0.1 元/张；Z-Image 0.3 元/张"),
        ModelSpec(model: "MiniMaxAI/MiniMax-H3", vendor: "硅基流动", contextK: 0, maxOutputK: 0, inputPrice: 0.069, outputPrice: 0, capabilities: [.video], aliases: [], note: "SiliconFlow 0.5元/秒；单位美元/秒，汇率7.2换算"),
        ModelSpec(model: "yi-medium-200k", vendor: "零一万物", contextK: 200, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: [], note: "以官网为准（未抓到定价）"),
        ModelSpec(model: "baichuan4-turbo", vendor: "百川智能", contextK: 128, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Baichuan4-Turbo"], note: "以官网为准（docs 仅列模型ID）"),
        ModelSpec(model: "baichuan4-air", vendor: "百川智能", contextK: 128, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Baichuan4-Air"], note: "以官网为准"),
        ModelSpec(model: "baichuan3-turbo-128k", vendor: "百川智能", contextK: 128, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: [], note: "以官网为准"),
        ModelSpec(model: "baichuan-m3plus", vendor: "百川智能", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: [], note: "官网「海纳百川计划」免费使用 M3Plus API（申请制）"),
        ModelSpec(model: "spark-max-32k", vendor: "讯飞星火", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["Spark-Max-32K"], note: "以官网为准")
        ModelSpec(model: "SenseNova", vendor: "商汤", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["sensenova", "SenseNova-5.5", "sensenova-v6"], note: "商汤日日新 SenseNova 系列（V5.5/V6 多档，新用户常有免费额度）；价以官网为准"),
    ]

    // MARK: - 开源权重 / 本地模型（OpenRouter、SiliconFlow、Replicate 等公开价）
    private static let openSource: [ModelSpec] = [
        ModelSpec(model: "qwen3-30b-a3b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-30B-A3B", "Qwen/Qwen3-30B-A3B-Instruct-2507", "qwen3:30b"], note: "Apache-2.0·MoE 30B/A3B·2507 版 256K 上下文"),
        ModelSpec(model: "qwen3-14b", vendor: "阿里通义千问", contextK: 32, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-14B", "qwen3:14b"], note: "Apache-2.0·Ollama 默认 40K"),
        ModelSpec(model: "qwen3-8b", vendor: "阿里通义千问", contextK: 32, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-8B", "qwen3:8b"], note: "Apache-2.0·Ollama 默认 40K"),
        ModelSpec(model: "qwen3-4b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-4B", "qwen3:4b"], note: "Apache-2.0·2507 版 256K"),
        ModelSpec(model: "qwen3-0.6b", vendor: "阿里通义千问", contextK: 32, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-0.6B", "qwen3:0.6b"], note: "Apache-2.0·端侧最小号；本地/自托管，无 API 费用"),
        ModelSpec(model: "qwen3-1.7b", vendor: "阿里通义千问", contextK: 32, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-1.7B", "qwen3:1.7b"], note: "Apache-2.0·端侧尺寸"),
        ModelSpec(model: "qwen3-coder-480b-a35b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["Qwen/Qwen3-Coder-480B-A35B-Instruct"], note: "Apache-2.0·MoE 480B/A35B·256K 原生（外推 1M）·agentic coding"),
        ModelSpec(model: "qwen3-coder-30b-a3b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen3-Coder-30B-A3B-Instruct"], note: "Apache-2.0·256K·代码模型"),
        ModelSpec(model: "qwen2.5-32b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen2.5-32B-Instruct", "qwen2.5:32b"], note: "Apache-2.0·128K/8K"),
        ModelSpec(model: "qwen2.5-14b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen2.5-14B-Instruct", "qwen2.5:14b"], note: "Apache-2.0·128K/8K"),
        ModelSpec(model: "qwen2.5-3b-instruct", vendor: "阿里通义千问", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen2.5-3B-Instruct", "qwen2.5:3b"], note: "Qwen License·32K/8K"),
        ModelSpec(model: "qwen2.5-coder-32b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen2.5-Coder-32B-Instruct", "qwen2.5-coder:32b"], note: "Apache-2.0·代码特化"),
        ModelSpec(model: "qwen2.5-coder-14b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen2.5-Coder-14B-Instruct"], note: "Apache-2.0·代码特化"),
        ModelSpec(model: "qwen2.5-vl-32b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["Qwen/Qwen2.5-VL-32B-Instruct"], note: "Apache-2.0/Qwen 许可（尺寸而异）·128K"),
        ModelSpec(model: "qwen2.5-vl-7b-instruct", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["Qwen/Qwen2.5-VL-7B-Instruct", "qwen2.5vl:7b"], note: "Apache-2.0（7B/3B）·128K"),
        ModelSpec(model: "qwen2.5-vl-3b-instruct", vendor: "阿里通义千问", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["Qwen/Qwen2.5-VL-3B-Instruct"], note: "Apache-2.0·32K（以模型卡为准）"),
        ModelSpec(model: "qwen2.5-omni-7b", vendor: "阿里通义千问", contextK: 32, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .audio, .video, .tools], aliases: ["Qwen/Qwen2.5-Omni-7B"], note: "Apache-2.0·全模态（文本/图像/音频/视频输入，流式文本+语音输出）"),
        ModelSpec(model: "qwen1.5-72b-chat", vendor: "阿里通义千问", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen1.5-72B-Chat"], note: "许可见模型卡（72B/110B 为大模型许可）·32K"),
        ModelSpec(model: "qwen1.5-32b-chat", vendor: "阿里通义千问", contextK: 8, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen1.5-32B-Chat"], note: "Apache-2.0·8K"),
        ModelSpec(model: "qwen1.5-14b-chat", vendor: "阿里通义千问", contextK: 8, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen1.5-14B-Chat"], note: "Apache-2.0·8K"),
        ModelSpec(model: "qwen1.5-7b-chat", vendor: "阿里通义千问", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen1.5-7B-Chat"], note: "Apache-2.0·32K"),
        ModelSpec(model: "qwen1.5-4b-chat", vendor: "阿里通义千问", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen1.5-4B-Chat"], note: "Apache-2.0·32K"),
        ModelSpec(model: "qwen3.8-27b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.42, outputPrice: 1.68, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.8-27B"], note: "SiliconFlow ¥3/¥12≈$0.42/$1.68·按 128K 分档（≥128K）"),
        ModelSpec(model: "qwen3.6-35b-a3b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.25, outputPrice: 1.51, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.6-35B-A3B"], note: "SiliconFlow ¥1.8/¥10.8≈$0.25/$1.51·MoE 35B/A3B"),
        ModelSpec(model: "qwen3.6-27b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.42, outputPrice: 2.52, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.6-27B"], note: "SiliconFlow ¥3/¥18≈$0.42/$2.52"),
        ModelSpec(model: "qwen3.5-35b-a3b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.06, outputPrice: 0.45, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.5-35B-A3B"], note: "SiliconFlow <128K ¥0.4/¥3.2≈$0.06/$0.45；≥128K ¥1.6/¥12.8≈$0.22/$1.79"),
        ModelSpec(model: "qwen3.5-27b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.08, outputPrice: 0.67, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.5-27B"], note: "SiliconFlow <128K ¥0.6/¥4.8≈$0.08/$0.67；≥128K ¥1.8/¥14.4≈$0.25/$2.01"),
        ModelSpec(model: "qwen3.5-9b", vendor: "阿里通义千问", contextK: 256, maxOutputK: 64, inputPrice: 0.07, outputPrice: 0.56, capabilities: [.chat, .tools, .longContext], aliases: ["Qwen/Qwen3.5-9B"], note: "SiliconFlow <128K ¥0.5/¥4≈$0.07/$0.56；≥128K ¥1.5/¥12≈$0.21/$1.68"),
        ModelSpec(model: "qwen3-vl-plus", vendor: "Alibaba Qwen（闭源 API）", contextK: 256, maxOutputK: 32, inputPrice: 0.144, outputPrice: 1.434, capabilities: [.chat, .vision, .longContext], aliases: ["qwen-vl-plus", "qwen3-vl-plus"], note: "阿里云百炼 API·Novita 价 $0.144/$1.434·262K"),
        ModelSpec(model: "deepseek-r1-distill-qwen-1.5b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-Distill-Qwen-1.5B", "deepseek-r1:1.5b"], note: "MIT（基座 Qwen1.5-1.8B 源许可）·128K"),
        ModelSpec(model: "deepseek-r1-distill-qwen-7b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-Distill-Qwen-7B", "deepseek-r1:7b"], note: "MIT·128K·Ollama 4.7GB"),
        ModelSpec(model: "deepseek-r1-distill-qwen-14b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-Distill-Qwen-14B", "deepseek-r1:14b"], note: "MIT·128K·Ollama 9.0GB"),
        ModelSpec(model: "deepseek-r1-distill-qwen-32b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-Distill-Qwen-32B", "deepseek-r1:32b"], note: "MIT·128K·Ollama 20GB"),
        ModelSpec(model: "deepseek-r1-0528", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-0528"], note: "MIT·8B/671B 小幅升级版（Ollama deepseek-r1:8b/671b 已升级）"),
        ModelSpec(model: "deepseek-v3", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["deepseek-ai/DeepSeek-V3", "deepseek-v3-0324"], note: "DeepSeek Model License·671B/A37B·128K/8K"),
        ModelSpec(model: "deepseek-v3.2", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0.56, outputPrice: 0.84, capabilities: [.chat, .tools, .thinking], aliases: ["deepseek-ai/DeepSeek-V3.2", "Pro/deepseek-ai/DeepSeek-V3.2"], note: "SiliconFlow ¥4/¥6≈$0.56/$0.84（缓存 ¥0.4）·128K"),
        ModelSpec(model: "deepseek-v3.1-terminus", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0.56, outputPrice: 1.68, capabilities: [.chat, .tools, .thinking], aliases: ["deepseek-ai/DeepSeek-V3.1-Terminus"], note: "SiliconFlow ¥4/¥12≈$0.56/$1.68·128K"),
        ModelSpec(model: "deepseek-v4.1-flash", vendor: "DeepSeek（开源）", contextK: 1024, maxOutputK: 384, inputPrice: 0.15, outputPrice: 0.60, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["deepseek-ai/DeepSeek-V4.1-Flash", "deepseek/deepseek-v4.1-flash"], note: "1M 上下文·OpenRouter $0.15/$0.60；Novita/Baseten $0.30/$1.20；SiliconFlow ¥2/¥8≈$0.28/$1.12"),
        ModelSpec(model: "deepseek-v4.1-flash-1017", vendor: "DeepSeek（开源）", contextK: 1024, maxOutputK: 384, inputPrice: 0.15, outputPrice: 0.60, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["deepseek-ai/DeepSeek-V4.1-Flash-1017", "deepseek-flash"], note: "1017 快照·稀疏 MoE·1M 上下文·OpenRouter/Novita/Baseten 均有价"),
        ModelSpec(model: "deepseek-v4-pro-0813", vendor: "DeepSeek（开源）", contextK: 1024, maxOutputK: 128, inputPrice: 1.32, outputPrice: 3.96, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["deepseek-ai/DeepSeek-V4-Pro-0813"], note: "0813 快照·价同 V4 Pro"),
        ModelSpec(model: "deepseek-v4-flash-0731", vendor: "DeepSeek（开源）", contextK: 1024, maxOutputK: 128, inputPrice: 0.44, outputPrice: 1.32, capabilities: [.chat, .tools, .longContext], aliases: ["deepseek-ai/DeepSeek-V4-Flash-0731"], note: "Novita $0.44/$1.32；Baseten $0.13/$0.26；SiliconFlow ¥3/¥9≈$0.42/$1.26（闲时 ¥1.5/¥4.5）"),
        ModelSpec(model: "deepseek-coder-v2", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["deepseek-ai/DeepSeek-Coder-V2-Instruct"], note: "DeepSeek 许可（Lite 版 Apache-2.0）·338 种语言代码"),
        ModelSpec(model: "deepseek-prover-v2", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-Prover-V2-671B"], note: "Lean4 形式化定理证明·671B/7B·DeepSeek 许可"),
        ModelSpec(model: "deepseek-ocr", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.vision], aliases: ["deepseek-ai/DeepSeek-OCR"], note: "上下文光学压缩 OCR（deepencoding）·许可见模型卡"),
        ModelSpec(model: "deepseek-vl2", vendor: "DeepSeek（开源）", contextK: 32, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["deepseek-ai/DeepSeek-VL2", "DeepSeek-VL2-Tiny"], note: "MoE 视觉语言（Tiny/Small）·许可见模型卡·上下文以模型卡为准"),
        ModelSpec(model: "llama-4", vendor: "Meta（开源）", contextK: 1000, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["llama4", "meta-llama/llama-4"], note: "Llama 4 许可·Behemoth/Maverick/Scout 家族（Scout 官方称 10M 上下文）；本地/自托管，无 API 费用"),
        ModelSpec(model: "llama-3.2-vision-90b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["meta-llama/Llama-3.2-90B-Vision-Instruct"], note: "Llama 3.2 Community License·128K"),
        ModelSpec(model: "llama-3.2-vision-11b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["meta-llama/Llama-3.2-11B-Vision-Instruct", "llama3.2-vision:11b"], note: "Llama 3.2 Community License·128K"),
        ModelSpec(model: "llama-3.2-3b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["meta-llama/Llama-3.2-3B-Instruct", "llama3.2:3b"], note: "Llama 3.2 Community License·128K·端侧"),
        ModelSpec(model: "llama-3.2-1b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["meta-llama/Llama-3.2-1B-Instruct", "llama3.2:1b"], note: "Llama 3.2 Community License·128K·端侧"),
        ModelSpec(model: "glm-4.5-355b-a32b", vendor: "智谱", contextK: 128, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["zai-org/GLM-4.5", "THUDM/GLM-4.5"], note: "MIT·355B-A32B；128K 上下文；本地/自托管，无 API 费用"),
        ModelSpec(model: "glm-4.5-air-106b-a12b", vendor: "智谱", contextK: 128, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["zai-org/GLM-4.5-Air"], note: "MIT·106B-A12B 轻量开源；本地/自托管，无 API 费用"),
        ModelSpec(model: "glm-4-32b-0414", vendor: "智谱", contextK: 32, maxOutputK: 8, inputPrice: 0.27, outputPrice: 0.27, capabilities: [.chat, .tools], aliases: ["THUDM/GLM-4-32B-0414", "ZhipuAI/GLM-4-32B-0414"], note: "MIT·config 核验 32K·SiliconFlow ¥1.89/¥1.89≈$0.27（输入=输出同价）"),
        ModelSpec(model: "glm-4-9b-chat", vendor: "智谱", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["THUDM/glm-4-9b-chat", "glm4:9b"], note: "config 核验 seq_length=131072（128K）·GLM-4 许可允许商用·Ollama 默认 128K"),
        ModelSpec(model: "glm-z1-32b-0414", vendor: "智谱", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["THUDM/GLM-Z1-32B-0414"], note: "MIT·推理特化（数学/代码 RL）"),
        ModelSpec(model: "glm-z1-9b-0414", vendor: "智谱", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["THUDM/GLM-Z1-9B-0414"], note: "MIT·SiliconFlow 免费·上下文以模型卡为准"),
        ModelSpec(model: "glm-z1-rumination-32b-0414", vendor: "智谱", contextK: 32, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["THUDM/GLM-Z1-Rumination-32B-0414"], note: "MIT·深度沉思模型（对标 Deep Research）"),
        ModelSpec(model: "glm-4v-9b", vendor: "智谱", contextK: 8, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["THUDM/glm-4v-9b"], note: "GLM-4V 许可·1120×1120 分辨率输入"),
        ModelSpec(model: "yi-34b-chat", vendor: "01-ai Yi（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["01-ai/Yi-34B-Chat"], note: "Apache-2.0·4K"),
        ModelSpec(model: "yi-9b-chat", vendor: "01-ai Yi（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["01-ai/Yi-9B-Chat"], note: "Apache-2.0·4K"),
        ModelSpec(model: "yi-6b-chat", vendor: "01-ai Yi（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["01-ai/Yi-6B-Chat"], note: "Apache-2.0·4K"),
        ModelSpec(model: "yi-1.5-34b-chat", vendor: "01-ai Yi（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["01-ai/Yi-1.5-34B-Chat"], note: "Apache-2.0·32K"),
        ModelSpec(model: "yi-1.5-9b-chat", vendor: "01-ai Yi（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["01-ai/Yi-1.5-9B-Chat"], note: "Apache-2.0·32K"),
        ModelSpec(model: "yi-1.5-6b-chat", vendor: "01-ai Yi（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["01-ai/Yi-1.5-6B-Chat"], note: "Apache-2.0·32K"),
        ModelSpec(model: "yi-coder-9b-chat", vendor: "01-ai Yi（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["01-ai/Yi-Coder-9B-Chat"], note: "Apache-2.0·128K·代码/补全"),
        ModelSpec(model: "gemma-3-1b-it", vendor: "Google（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["google/gemma-3-1b-it", "gemma3:1b"], note: "Gemma Terms·32K·端侧（Ollama 806MB）"),
        ModelSpec(model: "embeddinggemma-300m", vendor: "Google（开源）", contextK: 2, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding], aliases: ["google/embeddinggemma-300m"], note: "Gemma Terms·300M·多语 Embedding（Matryoshka 维度 128-768）·2K token"),
        ModelSpec(model: "phi-4-mini", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["microsoft/Phi-4-mini-instruct", "phi4-mini"], note: "MIT·3.8B·YaRN 128K（以模型卡为准）"),
        ModelSpec(model: "phi-4-multimodal", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .audio], aliases: ["microsoft/Phi-4-multimodal-instruct"], note: "MIT·5.6B·文本+图像+音频输入"),
        ModelSpec(model: "phi-4-reasoning", vendor: "Microsoft（开源）", contextK: 32, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["microsoft/Phi-4-reasoning", "microsoft/Phi-4-reasoning-plus"], note: "MIT·14B 推理特化（SFT+RL）"),
        ModelSpec(model: "phi-3.5-mini-instruct", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["microsoft/Phi-3.5-mini-instruct"], note: "MIT·3.8B·128K（YaRN）"),
        ModelSpec(model: "phi-3.5-vision-instruct", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["microsoft/Phi-3.5-vision-instruct"], note: "MIT·4.2B·128K"),
        ModelSpec(model: "phi-3-mini-4k-instruct", vendor: "Microsoft（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["microsoft/Phi-3-mini-4k-instruct"], note: "MIT·3.8B·4K 原生"),
        ModelSpec(model: "phi-3-mini-128k-instruct", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["microsoft/Phi-3-mini-128k-instruct"], note: "MIT·128K（YaRN）"),
        ModelSpec(model: "phi-3-vision-128k-instruct", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["microsoft/Phi-3-vision-128k-instruct"], note: "MIT·4.2B·128K"),
        ModelSpec(model: "phi-2", vendor: "Microsoft（开源）", contextK: 2, maxOutputK: 2, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["microsoft/phi-2"], note: "MIT·2.7B·2K"),
        ModelSpec(model: "mistral-7b-instruct-v0.3", vendor: "Mistral AI（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mistral-7B-Instruct-v0.3", "mistral:7b"], note: "Apache-2.0·32K"),
        ModelSpec(model: "mixtral-8x7b-instruct-v0.1", vendor: "Mistral AI（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mixtral-8x7B-Instruct-v0.1", "mixtral:8x7b"], note: "Apache-2.0·稀疏 MoE 8×7B（47B/13B 激活）"),
        ModelSpec(model: "mixtral-8x22b-instruct-v0.1", vendor: "Mistral AI（开源）", contextK: 64, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mixtral-8x22B-Instruct-v0.1"], note: "Apache-2.0·稀疏 MoE 8×22B（141B/39B 激活）·64K"),
        ModelSpec(model: "mistral-small-24b-instruct-2501", vendor: "Mistral AI（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mistral-Small-24B-Instruct-2501", "mistral-small:24b"], note: "Apache-2.0·24B·32K"),
        ModelSpec(model: "mistral-nemo-12b", vendor: "Mistral AI/NVIDIA（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mistral-Nemo-Instruct-2407"], note: "Apache-2.0·12B·128K（Tekken 分词器）"),
        ModelSpec(model: "magistral-small-2506", vendor: "Mistral AI（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking, .tools], aliases: ["mistralai/Magistral-Small-2506"], note: "Apache-2.0·24B 推理模型（多语言）"),
        ModelSpec(model: "magistral-medium", vendor: "Mistral AI（闭源 API）", contextK: 128, maxOutputK: 32, inputPrice: 2, outputPrice: 5, capabilities: [.chat, .thinking], aliases: ["magistral-medium-latest"], note: "仅 API·Mistral La Plateforme 公开价 $2/$5（未复核）"),
        ModelSpec(model: "pixtral-large-2502", vendor: "Mistral AI（闭源 API）", contextK: 128, maxOutputK: 100, inputPrice: 2, outputPrice: 6, capabilities: [.chat, .vision], aliases: ["mistralai/pixtral-large-2502"], note: "OpenRouter 核验 $2/$6·124B VLM（API 专供）"),
        ModelSpec(model: "codestral-mamba-7b", vendor: "Mistral AI（开源）", contextK: 256, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["mistralai/Codestral-Mamba-7B-v0.1"], note: "Apache-2.0·Mamba2 架构·256K·线性推理成本"),
        ModelSpec(model: "c4ai-command-r-v01", vendor: "Cohere（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["CohereForAI/c4ai-command-r-v01"], note: "CC-BY-NC 4.0（禁止商用）·35B"),
        ModelSpec(model: "c4ai-command-r-plus", vendor: "Cohere（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["CohereForAI/c4ai-command-r-plus"], note: "CC-BY-NC 4.0（禁止商用）·104B"),
        ModelSpec(model: "c4ai-command-r7b-12-2024", vendor: "Cohere（开源）", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["CohereForAI/c4ai-command-r7b-12-2024"], note: "CC-BY-NC 4.0（禁止商用）·7B"),
        ModelSpec(model: "internlm2.5-7b-chat", vendor: "上海AILab（开源）", contextK: 256, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["internlm/internlm2_5-7b-chat"], note: "InternLM2.5 许可（允许商用）·256K（可扩 1M）"),
        ModelSpec(model: "internlm2.5-20b-chat", vendor: "上海AILab（开源）", contextK: 256, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["internlm/internlm2_5-20b-chat"], note: "InternLM2.5 许可（允许商用）·20B"),
        ModelSpec(model: "internlm3-8b-instruct", vendor: "上海AILab（开源）", contextK: 256, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["internlm/internlm3-8b-instruct", "internlm3"], note: "InternLM3 许可（允许商用）·256K 上下文；本地/自托管，无 API 费用"),
        ModelSpec(model: "minicpm-v-2_6", vendor: "面壁 OpenBMB（开源）", contextK: 8, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["openbmb/MiniCPM-V-2_6"], note: "Apache-2.0（学术承诺）·8B VLM·端侧"),
        ModelSpec(model: "baichuan-13b-chat", vendor: "百川智能（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["baichuan-inc/Baichuan-13B-Chat"], note: "Baichuan 许可（免费商用需登记）·4K"),
        ModelSpec(model: "baichuan2-13b-chat", vendor: "百川智能（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["baichuan-inc/Baichuan2-13B-Chat"], note: "Baichuan 2 许可·4K"),
        ModelSpec(model: "chatglm3-6b", vendor: "智谱", contextK: 8, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["THUDM/chatglm3-6b"], note: "ChatGLM3 许可（允许商用）·8K（另有 32K 版）"),
        ModelSpec(model: "falcon-7b", vendor: "TII（开源）", contextK: 2, maxOutputK: 2, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["tiiuae/falcon-7b"], note: "Apache-2.0·7B·2K"),
        ModelSpec(model: "falcon-40b", vendor: "TII（开源）", contextK: 2, maxOutputK: 2, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["tiiuae/falcon-40b"], note: "Apache-2.0·40B·2K"),
        ModelSpec(model: "starcoder2-15b", vendor: "BigCode（开源）", contextK: 16, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["bigcode/starcoder2-15b"], note: "Apache-2.0（BigCode）·600+ 语言代码·16K"),
        ModelSpec(model: "granite-3.0-8b-instruct", vendor: "IBM（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["ibm-granite/granite-3.0-8b-instruct"], note: "Apache-2.0·128K"),
        ModelSpec(model: "granite-3.0-2b-instruct", vendor: "IBM（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["ibm-granite/granite-3.0-2b-instruct"], note: "Apache-2.0·128K·端侧"),
        ModelSpec(model: "olmo-2-13b-instruct", vendor: "AI2（开源）", contextK: 4, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["allenai/olmo-2-13b-instruct"], note: "Apache-2.0·4K·完全开源（数据+代码+权重）"),
        ModelSpec(model: "smollm2-1.7b-instruct", vendor: "HuggingFace（开源）", contextK: 8, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["HuggingFaceTB/SmolLM2-1.7B-Instruct", "smollm2:1.7b"], note: "Apache-2.0·8K·端侧"),
        ModelSpec(model: "smollm3-3b", vendor: "HuggingFace（开源）", contextK: 8, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["HuggingFaceTB/SmolLM3-3B"], note: "Apache-2.0·8K 原生（NoPE 可扩更长）"),
        ModelSpec(model: "kimi-k2.6", vendor: "Moonshot AI（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.8, outputPrice: 3.4, capabilities: [.chat, .tools, .thinking], aliases: ["moonshotai/Kimi-K2.6", "Pro/moonshotai/Kimi-K2.6"], note: "Novita $0.8/$3.4；SiliconFlow Pro 版 ¥6.5/¥27≈$0.91/$3.78·262K"),
        ModelSpec(model: "kimi-k2.5", vendor: "Moonshot AI（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.6, outputPrice: 3, capabilities: [.chat, .tools, .thinking], aliases: ["moonshotai/Kimi-K2.5"], note: "Novita $0.6/$3·262K"),
        ModelSpec(model: "kimi-k2-instruct-0905", vendor: "Moonshot AI（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.6, outputPrice: 2.5, capabilities: [.chat, .tools], aliases: ["moonshotai/Kimi-K2-Instruct-0905"], note: "Novita $0.6/$2.5·262K·1T 级 MoE"),
        ModelSpec(model: "kimi-k2-instruct", vendor: "Moonshot AI（开源）", contextK: 128, maxOutputK: 230, inputPrice: 0.57, outputPrice: 2.3, capabilities: [.chat, .tools], aliases: ["moonshotai/Kimi-K2-Instruct"], note: "Novita $0.57/$2.3·131K"),
        ModelSpec(model: "kimi-k2.7-code", vendor: "Moonshot AI（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.91, outputPrice: 3.78, capabilities: [.chat, .tools], aliases: ["moonshotai/Kimi-K2.7-Code"], note: "SiliconFlow ¥6.5/¥27≈$0.91/$3.78·代码版"),
        ModelSpec(model: "ling-flash-2.0", vendor: "蚂蚁 inclusionAI（开源）", contextK: 1024, maxOutputK: 128, inputPrice: 0.14, outputPrice: 0.56, capabilities: [.chat, .tools, .longContext], aliases: ["inclusionAI/Ling-flash-2.0"], note: "SiliconFlow ¥1/¥4≈$0.14/$0.56"),
        ModelSpec(model: "ling-3.2-flash", vendor: "蚂蚁 inclusionAI（开源）", contextK: 1024, maxOutputK: 256, inputPrice: 0.3, outputPrice: 0.9, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["inclusionAI/Ling-3.2-Flash", "inclusionai/ling-3.2-flash"], note: "OpenRouter $0.3/$0.9·1M·256K 输出"),
        ModelSpec(model: "tencent-hy4", vendor: "腾讯（开源）", contextK: 1024, maxOutputK: 64, inputPrice: 0.42, outputPrice: 1.25, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["tencent/Hy4-preview", "tencent/hy4"], note: "OpenRouter $0.417/$1.2505；SiliconFlow ¥6/¥18≈$0.84/$2.52·混元 4 代"),
        ModelSpec(model: "tencent-hy4-flash", vendor: "腾讯（开源）", contextK: 1024, maxOutputK: 64, inputPrice: 0.035, outputPrice: 0.14, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["tencent/Hy4-Flash"], note: "OpenRouter $0.035/$0.1405·1M"),
        ModelSpec(model: "hunyuan-mt-7b", vendor: "腾讯（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["tencent/Hunyuan-MT-7B"], note: "SiliconFlow 免费·翻译特化 7B"),
        ModelSpec(model: "minimax-m3.1-flash", vendor: "MiniMax（开源）", contextK: 1024, maxOutputK: 512, inputPrice: 0.15, outputPrice: 0.6, capabilities: [.chat, .vision, .video, .tools, .thinking, .longContext], aliases: ["MiniMaxAI/MiniMax-M3.1-Flash", "minimax/minimax-m3.1-flash"], note: "OpenRouter $0.15/$0.6·1M·512K 输出·多模态"),
        ModelSpec(model: "xiaomi-mimo-v2.6-flash-mopd", vendor: "小米（开源）", contextK: 1024, maxOutputK: 32, inputPrice: 0.5, outputPrice: 1, capabilities: [.chat, .vision, .audio, .video, .tools, .longContext], aliases: ["XiaomiMiMo/MiMo-V2.6-Flash-MOPD"], note: "OpenRouter $0.5/$1·309B/A15B MoE·1M·文本+图像+音频+视频输入"),
        ModelSpec(model: "nvidia-nemotron-3.5-super-vl", vendor: "NVIDIA（开源）", contextK: 128, maxOutputK: 64, inputPrice: 0.2, outputPrice: 0.5, capabilities: [.chat, .vision, .tools], aliases: ["nvidia/Nemotron-3.5-Super-VL"], note: "Baseten $0.2/$0.5·NVIDIA 开源模型许可"),
        ModelSpec(model: "liquid-lfm-3-1.7b", vendor: "Liquid AI（开源）", contextK: 256, maxOutputK: 8, inputPrice: 0.08, outputPrice: 0.2, capabilities: [.chat], aliases: ["LiquidAI/LFM-3-1.7B", "liquid/lfm-3-1.7b"], note: "OpenRouter $0.08/$0.2·256K·混合架构（LFM3）"),
        ModelSpec(model: "recursive-flint-v1.0", vendor: "Recursive（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: ["RecursiveSI/flint"], note: "OpenRouter 免费·40B/A2.5B MoE·coding agents"),
        ModelSpec(model: "nex-agi-nex-n2.6", vendor: "NEX-AGI（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.12, outputPrice: 0.4, capabilities: [.chat, .vision, .tools], aliases: ["nex-agi/NEX-N2.6"], note: "OpenRouter $0.12/$0.4·262K"),
        ModelSpec(model: "kt-midm-k-3.0-pro", vendor: "KT（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.2, outputPrice: 0.8, capabilities: [.chat, .tools], aliases: ["kt/midm-k-3.0-pro"], note: "OpenRouter $0.2/$0.8·261K·韩国 KT 开源"),
        ModelSpec(model: "ricursiveai-ripple-65b-preview", vendor: "RicursiveAI（开源）", contextK: 1024, maxOutputK: 128, inputPrice: 0.1, outputPrice: 0.3, capabilities: [.chat, .tools, .longContext], aliases: ["ricursiveai/ripple-65b-preview"], note: "OpenRouter $0.1/$0.3·1M·preview"),
        ModelSpec(model: "radixark-daisyrose-27b", vendor: "RadixArk（开源）", contextK: 256, maxOutputK: 230, inputPrice: 0.15, outputPrice: 1.875, capabilities: [.chat, .vision, .thinking, .tools], aliases: ["RadixArk/DaisyRose-27B"], note: "OpenRouter $0.15/$1.875·基于 Qwen3.8-27B RL 后训练"),
        ModelSpec(model: "thinkingmachines-inkling-2-mini", vendor: "Thinking Machines（开源）", contextK: 1024, maxOutputK: 64, inputPrice: 0.06, outputPrice: 0.24, capabilities: [.chat, .vision, .thinking, .tools], aliases: ["thinkingmachines/Inkling-2-Mini"], note: "OpenRouter $0.06/$0.24·26.4B/A3.4B MoE·1M"),
        ModelSpec(model: "thinkingmachines-inkling-2-small", vendor: "Thinking Machines（开源）", contextK: 1024, maxOutputK: 920, inputPrice: 0.15, outputPrice: 0.5, capabilities: [.chat, .vision, .thinking, .tools], aliases: ["thinkingmachines/Inkling-2-Small"], note: "OpenRouter $0.15/$0.5·1M"),
        ModelSpec(model: "inclusionai-lingsante-3.1-air-vl", vendor: "inclusionAI（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0.06, outputPrice: 0.18, capabilities: [.chat, .vision], aliases: ["inclusionAI/LingSante-3.1-air-VL"], note: "OpenRouter $0.06/$0.18·124B/A5.5B 医疗 VLM·131K"),
        ModelSpec(model: "ernie-4.5-300b-a47b", vendor: "百度（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["baidu/ERNIE-4.5-300B-A47B"], note: "Apache-2.0·300B/A47B MoE·128K（ERNIE 4.5 开源系列）"),
        ModelSpec(model: "ernie-4.5-21b-a3b", vendor: "百度（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["baidu/ERNIE-4.5-21B-A3B"], note: "Apache-2.0·21B/A3B MoE·128K"),
        ModelSpec(model: "deepseek-r1:1.5b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-Distill-Qwen-1.5B"], note: "MIT·Ollama 1.1GB·128K"),
        ModelSpec(model: "deepseek-r1:8b", vendor: "DeepSeek（开源）", contextK: 128, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking], aliases: ["deepseek-ai/DeepSeek-R1-0528-Qwen3-8B"], note: "MIT·R1-0528 蒸馏自 Qwen3-8B·Ollama 5.2GB"),
        ModelSpec(model: "deepseek-r1:671b", vendor: "DeepSeek（开源）", contextK: 160, maxOutputK: 32, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .thinking, .tools, .longContext], aliases: ["deepseek-ai/DeepSeek-R1", "deepseek-r1"], note: "MIT·Ollama 404GB·160K·需多卡"),
        ModelSpec(model: "llama3.1:405b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["meta-llama/Llama-3.1-405B-Instruct"], note: "Llama 3.1 许可·Ollama 243GB·128K"),
        ModelSpec(model: "llama3.2-vision:11b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["meta-llama/Llama-3.2-11B-Vision-Instruct"], note: "Llama 3.2 许可·Ollama 7.8GB·128K"),
        ModelSpec(model: "llama3.3:70b", vendor: "Meta（开源）", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .longContext], aliases: ["meta-llama/Llama-3.3-70B-Instruct"], note: "Llama 3.3 许可·Ollama 43GB·128K"),
        ModelSpec(model: "llama4:scout", vendor: "Meta（开源）", contextK: 10240, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["meta-llama/Llama-4-Scout-17B-16E-Instruct"], note: "Llama 4 许可·Ollama 默认 1M（卡片 10M）·MoE"),
        ModelSpec(model: "qwen2.5-coder:32b", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["Qwen/Qwen2.5-Coder-32B-Instruct"], note: "Apache-2.0·代码本地化"),
        ModelSpec(model: "qwen2.5vl:7b", vendor: "阿里通义千问", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools], aliases: ["Qwen/Qwen2.5-VL-7B-Instruct"], note: "Apache-2.0·本地视觉"),
        ModelSpec(model: "phi4:14b", vendor: "Microsoft（开源）", contextK: 16, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["microsoft/phi-4"], note: "MIT·Ollama 9.1GB·16K"),
        ModelSpec(model: "phi4-mini", vendor: "Microsoft（开源）", contextK: 128, maxOutputK: 16, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["microsoft/Phi-4-mini-instruct"], note: "MIT·Ollama 2.5GB·128K（YaRN）"),
        ModelSpec(model: "mixtral:8x7b", vendor: "Mistral AI（开源）", contextK: 32, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["mistralai/Mixtral-8x7B-Instruct-v0.1"], note: "Apache-2.0·Ollama 26GB·MoE"),
        ModelSpec(model: "codellama:34b", vendor: "Meta（开源）", contextK: 16, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["meta-llama/CodeLlama-34b-Instruct-hf"], note: "Llama 2 许可·16K·代码"),
        ModelSpec(model: "mxbai-embed-large", vendor: "MixedBread（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding], aliases: ["mixedbread-ai/mxbai-embed-large-v1"], note: "Apache-2.0·335M·512 token"),
        ModelSpec(model: "glm4:9b", vendor: "智谱", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools], aliases: ["THUDM/glm-4-9b-chat"], note: "GLM-4 许可·Ollama 5.5GB·128K"),
        ModelSpec(model: "smollm2:1.7b", vendor: "HuggingFace（开源）", contextK: 8, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["HuggingFaceTB/SmolLM2-1.7B-Instruct"], note: "Apache-2.0·Ollama 1.0GB·端侧"),
        ModelSpec(model: "text-embedding-3-large", vendor: "OpenAI（闭源 API）", contextK: 8, maxOutputK: 0, inputPrice: 0.13, outputPrice: 0, capabilities: [.embedding], aliases: ["text-embedding-3-large"], note: "OpenAI 公开价 $0.13/1M（未复核）·2560 维（Matryoshka）"),
        ModelSpec(model: "text-embedding-3-small", vendor: "OpenAI（闭源 API）", contextK: 8, maxOutputK: 0, inputPrice: 0.02, outputPrice: 0, capabilities: [.embedding], aliases: ["text-embedding-3-small"], note: "OpenAI 公开价 $0.02/1M（未复核）"),
        ModelSpec(model: "text-embedding-ada-002", vendor: "OpenAI（闭源 API）", contextK: 8, maxOutputK: 0, inputPrice: 0.1, outputPrice: 0, capabilities: [.embedding], aliases: ["text-embedding-ada-002"], note: "OpenAI 公开价 $0.1/1M（未复核）·上一代"),
        ModelSpec(model: "rerank-english-v3.0", vendor: "Cohere（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 2, outputPrice: 0, capabilities: [.rerank], aliases: ["rerank-english-v3.0"], note: "Cohere 公开价 $2/千次检索（非 token 计费，未复核）"),
        ModelSpec(model: "cohere-rerank-v3.5", vendor: "Cohere（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 2, outputPrice: 0, capabilities: [.rerank], aliases: ["rerank-v3.5"], note: "Cohere 公开价 $2/千次检索（未复核）·多语+语义强"),
        ModelSpec(model: "voyage-3", vendor: "Voyage AI（闭源 API）", contextK: 32, maxOutputK: 0, inputPrice: 0.06, outputPrice: 0, capabilities: [.embedding], aliases: ["voyage-3"], note: "Voyage 公开价 $0.06/1M（未复核）·32K·检索质量向"),
        ModelSpec(model: "voyage-3-lite", vendor: "Voyage AI（闭源 API）", contextK: 4, maxOutputK: 0, inputPrice: 0.02, outputPrice: 0, capabilities: [.embedding], aliases: ["voyage-3-lite"], note: "Voyage 公开价 $0.02/1M（未复核）·4K"),
        ModelSpec(model: "jina-embeddings-v3", vendor: "Jina AI（闭源 API）", contextK: 8, maxOutputK: 0, inputPrice: 0.02, outputPrice: 0, capabilities: [.embedding], aliases: ["jina-embeddings-v3"], note: "Jina 公开价约 $0.02/1M（未复核）·8K·任务 LoRA 适配"),
        ModelSpec(model: "BAAI/bge-reranker-v2-m3", vendor: "BAAI 智源（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.rerank], aliases: ["BAAI/bge-reranker-v2-m3"], note: "MIT·568M·多语重排·本地 Cross-Encoder"),
        ModelSpec(model: "Qwen/Qwen3-Embedding-8B", vendor: "阿里通义千问", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding], aliases: ["Qwen/Qwen3-Embedding-8B"], note: "Apache-2.0·32K·Qwen3 Embedding 系列（0.6B/4B/8B）"),
        ModelSpec(model: "gte-Qwen2", vendor: "阿里 Alibaba-NLP（开源）", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding], aliases: ["Alibaba-NLP/gte-qwen2-1.5B-instruct", "gte-qwen2-1.5b-instruct"], note: "Apache-2.0·32K·1.5B 多语双语"),
        ModelSpec(model: "whisper-large-v3", vendor: "OpenAI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["openai/whisper-large-v3"], note: "MIT·1550M·多语 ASR·Groq/Replicate 等托管（按秒/音频计费）"),
        ModelSpec(model: "whisper-large-v3-turbo", vendor: "OpenAI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["openai/whisper-large-v3-turbo"], note: "MIT·809M·4 解码层·比 large-v3 快约 8 倍"),
        ModelSpec(model: "paraformer-zh", vendor: "达摩院 FunASR（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["FunASR/paraformer-zh", "paraformer-large"], note: "开源（FunASR，许可见模型卡）·中文 ASR·非自回归高吞吐"),
        ModelSpec(model: "CosyVoice2", vendor: "阿里 FunAudioLLM（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["FunAudioLLM/CosyVoice2-0.5B"], note: "Apache-2.0·流式 TTS·零样本音色克隆·多语言"),
        ModelSpec(model: "gpt-4o-transcribe", vendor: "OpenAI（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["gpt-4o-transcribe", "gpt-4o-mini-transcribe"], note: "OpenAI API·按音频 token 计费（公开价 $6/1M 音频 token，未复核）"),
        ModelSpec(model: "gpt-4o-mini-tts", vendor: "OpenAI（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["gpt-4o-mini-tts"], note: "OpenAI API·可按指令控制风格/音色·按 token 计费（价见 OpenAI 价目）"),
        ModelSpec(model: "tts-1", vendor: "OpenAI（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 15, outputPrice: 0, capabilities: [.audio], aliases: ["tts-1"], note: "OpenAI 公开价 $15/1M 字符（非 token，未复核）·6 种音色"),
        ModelSpec(model: "tts-1-hd", vendor: "OpenAI（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 30, outputPrice: 0, capabilities: [.audio], aliases: ["tts-1-hd"], note: "OpenAI 公开价 $30/1M 字符（未复核）·高清音质"),
        ModelSpec(model: "kokoro", vendor: "hexgrad（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["hexgrad/Kokoro-82M"], note: "Apache-2.0·82M 本地 TTS·多语言·音色包制"),
        ModelSpec(model: "FLUX.1-schnell", vendor: "Black Forest Labs（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["black-forest-labs/FLUX.1-schnell", "flux-schnell"], note: "Apache-2.0·12B·1-4 步蒸馏·Replicate 核验 $3/千张≈$0.003/张"),
        ModelSpec(model: "FLUX.1-dev", vendor: "Black Forest Labs（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["black-forest-labs/FLUX.1-dev", "flux-dev"], note: "非商用许可（FLUX.1-dev Non-Commercial）·12B 整流流·Replicate 核验 $0.025/张"),
        ModelSpec(model: "FLUX.1-pro", vendor: "Black Forest Labs（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["black-forest-labs/flux-pro", "FLUX.1.1-pro"], note: "闭源·Replicate 核验 $0.04/张（FLUX 1.1 pro 同价）"),
        ModelSpec(model: "FLUX.1-Kontext-dev", vendor: "Black Forest Labs（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["black-forest-labs/FLUX.1-Kontext-dev", "flux-kontext"], note: "非商用许可·图像编辑（上下文参考图驱动）·本地可跑"),
        ModelSpec(model: "SD3.5-large", vendor: "Stability AI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["stabilityai/stable-diffusion-3.5-large"], note: "Stability Community License（年收入 <$1M 免费）·8B MMDiT"),
        ModelSpec(model: "SD3.5-medium", vendor: "Stability AI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["stabilityai/stable-diffusion-3.5-medium"], note: "Stability Community License·2.5B"),
        ModelSpec(model: "SD3.5-large-turbo", vendor: "Stability AI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["stabilityai/stable-diffusion-3.5-large-turbo"], note: "Stability Community License·4 步蒸馏·许可按版本见模型卡"),
        ModelSpec(model: "SDXL-1.0", vendor: "Stability AI（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["stabilityai/sdxl", "stable-diffusion-xl-base-1.0"], note: "CreativeML OpenRAIL++-A·生态最广的文生图底座"),
        ModelSpec(model: "playground-v2.5", vendor: "Playground（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["playgroundai/playground-v2.5-1024px-aesthetic"], note: "Playground v2.5 License（非商用）·1024px 美学向"),
        ModelSpec(model: "Seedream", vendor: "字节跳动（闭源 API）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["doubao-seedream-3.0", "doubao-seedream-4.0"], note: "火山引擎 API·按张计费（2K/4K 分档）·Seedream 3.0/4.0"),
        ModelSpec(model: "Qwen/Qwen-Image", vendor: "阿里通义千问", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["Qwen/Qwen-Image", "Qwen-Image-Edit"], note: "Apache-2.0·20B MM-DiT·中英文字渲染·另有 Edit 编辑版"),
        ModelSpec(model: "wan2.1-t2v", vendor: "阿里（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["Wan-AI/Wan2.1-T2V-14B", "Wan-AI/Wan2.1-T2V-1.3B"], note: "Apache-2.0·14B/1.3B 文生视频·480p/720p"),
        ModelSpec(model: "wan2.1-i2v", vendor: "阿里（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["Wan-AI/Wan2.1-I2V-14B-480P", "wavespeedai/wan-2.1-i2v-480p"], note: "Apache-2.0·图生视频·Replicate 核验 $0.09/s(480p)、$0.25/s(720p)"),
        ModelSpec(model: "ltx-video", vendor: "Lightricks（开源）", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["Lightricks/LTX-Video", "LTX-Video-13B"], note: "LTXV 开源权重许可（见模型卡）·13B DiT·实时级生成"),
        ModelSpec(model: "cogvideox", vendor: "智谱", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["THUDM/CogVideoX-2b", "THUDM/CogVideoX-5b"], note: "2B Apache-2.0 / 5B CogVideoX 许可·文/图生视频")
    ]

    // MARK: - 美欧厂商（Anthropic 官网核验 + Azure 快照）
    private static let usEu: [ModelSpec] = [
        ModelSpec(model: "claude-fable-5-2", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 8.00, outputPrice: 40.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["claude-fable-5.2", "Fable 5.2"], note: "官网核验 2026-11；Fable 5.1 为 $10/$50；缓存读 $0.20/M；需 30 天数据保留；Fast 模式 $16/$80"),
        ModelSpec(model: "claude-mythos-5-2", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 8.00, outputPrice: 40.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-mythos-5.2", "Mythos 5.2"], note: "官网核验 2026-11；仅向审核组织开放（Cyber/Life Sciences 验证计划）；与 Fable 5.2 同底座"),
        ModelSpec(model: "claude-opus-5-5", vendor: "Anthropic", contextK: 1000, maxOutputK: 128, inputPrice: 4.00, outputPrice: 20.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["claude-opus-5.5", "Opus 5.5"], note: "官网核验 2026-11；1M 上下文；缓存读 $0.20；Fast $8/$40；美国区 1.1x"),
        ModelSpec(model: "claude-sonnet-5-5", vendor: "Anthropic", contextK: 1000, maxOutputK: 128, inputPrice: 2.00, outputPrice: 10.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["claude-sonnet-5.5", "Sonnet 5.5"], note: "官网核验 2026-11；1M 上下文；2026-10 起缓存读降至 $0.10/M"),
        ModelSpec(model: "claude-haiku-5-5", vendor: "Anthropic", contextK: 1000, maxOutputK: 128, inputPrice: 0.10, outputPrice: 0.50, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["claude-haiku-5.5", "Haiku 5.5"], note: "官网核验 2026-11；提示 ≤100K token $0.10/$0.50，>100K $0.50/$2.50；带 effort 控制"),
        ModelSpec(model: "claude-opus-5", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 5.00, outputPrice: 25.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-opus-5", "Opus 5"], note: "官网核验 2026-07；Fast $10/$50"),
        ModelSpec(model: "claude-sonnet-5", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 2.00, outputPrice: 10.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-sonnet-5", "Sonnet 5"], note: "官网核验 2026-06；初期 $2/$10 已永久化（原定 $3/$15 取消）"),
        ModelSpec(model: "claude-opus-4-8", vendor: "Anthropic", contextK: 200, maxOutputK: 64, inputPrice: 5.00, outputPrice: 25.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-opus-4.8"], note: "官网核验 2026-05；与 4.7 同价；Fast $10/$50"),
        ModelSpec(model: "claude-opus-4-7", vendor: "Anthropic", contextK: 200, maxOutputK: 64, inputPrice: 5.00, outputPrice: 25.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-opus-4.7"], note: "2026-04；价格同 4.8，以官网为准"),
        ModelSpec(model: "claude-opus-4-6", vendor: "Anthropic", contextK: 200, maxOutputK: 64, inputPrice: 5.00, outputPrice: 25.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-opus-4.6"], note: "2026-02；价格推断同 4.5，以官网为准"),
        ModelSpec(model: "claude-sonnet-4-6", vendor: "Anthropic", contextK: 200, maxOutputK: 64, inputPrice: 3.00, outputPrice: 15.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-sonnet-4.6"], note: "2026-02；价格推断同 Sonnet 4.5，以官网为准"),
        ModelSpec(model: "claude-fable-5-1", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 10.00, outputPrice: 50.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-fable-5.1"], note: "官网核验 2026-09；缓存读 $0.20"),
        ModelSpec(model: "claude-opus-4-5", vendor: "Anthropic", contextK: 200, maxOutputK: 64, inputPrice: 5.00, outputPrice: 25.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["claude-opus-4-5-20251101", "claude-opus-4.5"], note: "官网核验；1M beta 上下文；Effort 参数"),
        ModelSpec(model: "claude-3-7-sonnet", vendor: "Anthropic", contextK: 200, maxOutputK: 128, inputPrice: 3.00, outputPrice: 15.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["claude-3-7-sonnet-20250219"], note: "首发混合推理；以官网为准"),
        ModelSpec(model: "claude-3-5-sonnet", vendor: "Anthropic", contextK: 200, maxOutputK: 8, inputPrice: 3.00, outputPrice: 15.00, capabilities: [.chat, .vision, .tools], aliases: ["claude-3-5-sonnet-20241022", "claude-3-5-sonnet-20240620"], note: "快照合并；以官网为准"),
        ModelSpec(model: "claude-3-5-haiku", vendor: "Anthropic", contextK: 200, maxOutputK: 8, inputPrice: 0.80, outputPrice: 4.00, capabilities: [.chat, .vision, .tools], aliases: ["claude-3-5-haiku-20241022"], note: "以官网为准"),
        ModelSpec(model: "gemini-4", vendor: "Google DeepMind", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .audio, .tools, .thinking, .longContext], aliases: ["Gemini 4", "Gemini 4 Carbon"], note: "2026 年在售（Anthropic 基准表引用）；价格/上下文未公布，以官网为准"),
        ModelSpec(model: "gemini-3-pro", vendor: "Google DeepMind", contextK: 1000, maxOutputK: 64, inputPrice: 2.00, outputPrice: 12.00, capabilities: [.chat, .vision, .audio, .tools, .thinking, .longContext], aliases: [], note: "若在售；价格以官网为准"),
        ModelSpec(model: "gemma-3-27b", vendor: "Google DeepMind", contextK: 128, maxOutputK: 8, inputPrice: 0.10, outputPrice: 0.30, capabilities: [.chat, .vision, .longContext], aliases: ["gemma-3-27b-it"], note: "开放权重；托管价约 $0.10-0.50，以官网为准"),
        ModelSpec(model: "gemma-3-12b", vendor: "Google DeepMind", contextK: 128, maxOutputK: 8, inputPrice: 0.05, outputPrice: 0.15, capabilities: [.chat, .vision], aliases: ["gemma-3-12b-it"], note: "开放权重；托管价以官网为准"),
        ModelSpec(model: "gemma-3-4b", vendor: "Google DeepMind", contextK: 128, maxOutputK: 8, inputPrice: 0.02, outputPrice: 0.05, capabilities: [.chat, .vision], aliases: ["gemma-3-4b-it"], note: "开放权重；托管价以官网为准"),
        ModelSpec(model: "gemma-3-1b", vendor: "Google DeepMind", contextK: 32, maxOutputK: 2, inputPrice: 0.01, outputPrice: 0.02, capabilities: [.chat], aliases: [], note: "开放权重；以官网为准"),
        ModelSpec(model: "gemma-4-31b", vendor: "Google DeepMind", contextK: 256, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision], aliases: ["gemma-4-26b-a4b", "gemma-4-e2b"], note: "2026 在售（Bedrock）；开放权重；托管价以官网为准"),
        ModelSpec(model: "imagen-3", vendor: "Google DeepMind", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["imagen-3.0-generate-002"], note: "按张计费 $0.03-0.06/张；以官网为准"),
        ModelSpec(model: "veo-2", vendor: "Google DeepMind", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["veo-3"], note: "按秒计费约 $0.35-0.50/秒；以官网为准"),
        ModelSpec(model: "grok-4.7", vendor: "xAI", contextK: 256, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["grok-4.7", "Grok 4.7"], note: "2026 在售（Bedrock）；Azure 价未取到，以官网为准"),
        ModelSpec(model: "grok-4.6", vendor: "xAI", contextK: 256, maxOutputK: 64, inputPrice: 2.50, outputPrice: 6.00, capabilities: [.chat, .vision, .tools, .thinking, .longContext], aliases: ["grok-4.6"], note: "Azure 快照 2026-09：全局输入 $2.5/1M（$0.0025/1K）、输出 $6/1M；以官网为准"),
        ModelSpec(model: "grok-4.3", vendor: "xAI", contextK: 256, maxOutputK: 64, inputPrice: 2.20, outputPrice: 5.50, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["grok-4.3"], note: "Azure 快照 2026-05：Data Zone 输出 $5.5/1M；输入价以官网为准"),
        ModelSpec(model: "grok-4.2", vendor: "xAI", contextK: 256, maxOutputK: 64, inputPrice: 1.25, outputPrice: 5.00, capabilities: [.chat, .vision, .tools, .thinking], aliases: ["grok-4.2"], note: "Azure 快照 2026-05：全局输入 $1.25/1M、DZ $1.375/1M；以官网为准"),
        ModelSpec(model: "grok-2-vision-1212", vendor: "xAI", contextK: 32, maxOutputK: 32, inputPrice: 2.00, outputPrice: 10.00, capabilities: [.chat, .vision], aliases: ["grok-2-vision", "grok-2-vision-latest"], note: "2025 官方价；以官网为准"),
        ModelSpec(model: "grok-code-fast-1", vendor: "xAI", contextK: 256, maxOutputK: 64, inputPrice: 0.20, outputPrice: 1.50, capabilities: [.chat, .tools, .thinking], aliases: [], note: "代码专用；2025 官方价，以官网为准"),
        ModelSpec(model: "llama-3.3-70b", vendor: "Meta", contextK: 128, maxOutputK: 8, inputPrice: 0.72, outputPrice: 0.72, capabilities: [.chat, .tools, .longContext], aliases: ["Llama-3.3-70B-Instruct", "llama-3.3-70b-versatile"], note: "开放权重；Azure 快照输出 $0.78(DZ)；Bedrock ~$0.72/$0.72，以平台为准"),
        ModelSpec(model: "llama-3.1-405b", vendor: "Meta", contextK: 128, maxOutputK: 8, inputPrice: 3.50, outputPrice: 3.50, capabilities: [.chat, .tools, .longContext], aliases: ["Llama-3.1-405B-Instruct"], note: "开放权重；Bedrock 托管约 $3.50/1M，以平台为准"),
        ModelSpec(model: "llama-3.1-70b", vendor: "Meta", contextK: 128, maxOutputK: 8, inputPrice: 0.99, outputPrice: 0.99, capabilities: [.chat, .tools, .longContext], aliases: ["Llama-3.1-70B-Instruct", "llama-3.1-70b-versatile"], note: "开放权重；托管价以平台为准"),
        ModelSpec(model: "llama-3.1-8b", vendor: "Meta", contextK: 128, maxOutputK: 8, inputPrice: 0.30, outputPrice: 0.60, capabilities: [.chat, .tools, .longContext], aliases: ["Llama-3.1-8B-Instruct", "llama-3.1-8b-instant"], note: "开放权重；托管价以平台为准"),
        ModelSpec(model: "mistral-large-4", vendor: "Mistral AI", contextK: 256, maxOutputK: 16, inputPrice: 0.70, outputPrice: 2.10, capabilities: [.chat, .tools, .vision], aliases: ["Mistral Large 4", "mistral-large-3"], note: "Azure 快照 2026：全局输出 $2.1/1M、缓存 $0.07；输入价由缓存折算推断；以官网为准"),
        ModelSpec(model: "mistral-medium-3", vendor: "Mistral AI", contextK: 128, maxOutputK: 8, inputPrice: 0.40, outputPrice: 2.00, capabilities: [.chat, .tools, .longContext], aliases: ["mistral-medium-latest"], note: "2025 官方价；以官网为准"),
        ModelSpec(model: "mistral-small", vendor: "Mistral AI", contextK: 128, maxOutputK: 8, inputPrice: 0.10, outputPrice: 0.30, capabilities: [.chat, .tools, .vision], aliases: ["mistral-small-latest", "mistral-small-2503"], note: "2025 官方价（2503 版 $0.20/$0.60）；以官网为准"),
        ModelSpec(model: "magistral-small", vendor: "Mistral AI", contextK: 128, maxOutputK: 40, inputPrice: 0.50, outputPrice: 1.50, capabilities: [.chat, .tools, .thinking], aliases: ["magistral-small-latest", "Magistral Small 2509"], note: "2025 官方价；bedrock 在售 2509；以官网为准"),
        ModelSpec(model: "codestral", vendor: "Mistral AI", contextK: 256, maxOutputK: 64, inputPrice: 0.30, outputPrice: 0.90, capabilities: [.chat, .tools], aliases: ["codestral-latest"], note: "Azure 快照 2026-06：输出 $0.9/1M；以官网为准"),
        ModelSpec(model: "devstral", vendor: "Mistral AI", contextK: 128, maxOutputK: 32, inputPrice: 0.35, outputPrice: 1.30, capabilities: [.chat, .tools], aliases: ["devstral-small-latest", "Devstral 2 123B"], note: "代码代理模型；2025 官方价，2026 有 Devstral 2；以官网为准"),
        ModelSpec(model: "pixtral-large", vendor: "Mistral AI", contextK: 128, maxOutputK: 8, inputPrice: 1.00, outputPrice: 3.00, capabilities: [.chat, .vision, .tools], aliases: ["pixtral-large-latest"], note: "2025 官方价；Bedrock 在售；以官网为准"),
        ModelSpec(model: "mistral-ocr", vendor: "Mistral AI", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.vision], aliases: ["mistral-ocr-latest"], note: "按页计费约 $1/1000 页；以官网为准"),
        ModelSpec(model: "voxtral-mini-3b", vendor: "Mistral AI", contextK: 32, maxOutputK: 8, inputPrice: 0.10, outputPrice: 0.30, capabilities: [.audio, .chat], aliases: ["Voxtral Mini 3B 2507"], note: "音频理解；开放权重；托管价以官网为准"),
        ModelSpec(model: "voxtral-small-24b", vendor: "Mistral AI", contextK: 32, maxOutputK: 8, inputPrice: 0.50, outputPrice: 1.50, capabilities: [.audio, .chat], aliases: ["Voxtral Small 24B 2507"], note: "开放权重；托管价以官网为准"),
        ModelSpec(model: "ministral-3b", vendor: "Mistral AI", contextK: 128, maxOutputK: 8, inputPrice: 0.04, outputPrice: 0.04, capabilities: [.chat, .tools], aliases: ["Ministral 3B", "ministral-3b-latest"], note: "开放权重；托管价以平台为准"),
        ModelSpec(model: "ministral-8b", vendor: "Mistral AI", contextK: 128, maxOutputK: 8, inputPrice: 0.10, outputPrice: 0.10, capabilities: [.chat, .tools, .vision], aliases: ["Ministral 3 8B"], note: "开放权重；托管价以平台为准"),
        ModelSpec(model: "mistral-7b-instruct", vendor: "Mistral AI", contextK: 32, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["Mistral 7B Instruct v0.3"], note: "开放权重（Apache 2.0）"),
        ModelSpec(model: "mixtral-8x7b-instruct", vendor: "Mistral AI", contextK: 32, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["Mixtral 8x7B Instruct v0.1"], note: "开放权重"),
        ModelSpec(model: "command-a-plus", vendor: "Cohere", contextK: 256, maxOutputK: 8, inputPrice: 0.88, outputPrice: 4.00, capabilities: [.chat, .tools, .longContext], aliases: ["Command A Plus"], note: "Azure 快照 2026：DZ 输入 $0.88、全局输出 $4/1M；以官网为准"),
        ModelSpec(model: "command-r-plus-08-2024", vendor: "Cohere", contextK: 128, maxOutputK: 4, inputPrice: 2.50, outputPrice: 10.00, capabilities: [.chat, .tools, .longContext], aliases: ["command-r-plus", "command-r-plus-04-2024"], note: "2024 官方价；快照合并；以官网为准"),
        ModelSpec(model: "command-r-08-2024", vendor: "Cohere", contextK: 128, maxOutputK: 4, inputPrice: 0.15, outputPrice: 0.60, capabilities: [.chat, .tools, .longContext], aliases: ["command-r", "command-r-03-2024"], note: "2024 官方价；快照合并；以官网为准"),
        ModelSpec(model: "embed-v4", vendor: "Cohere", contextK: 128, maxOutputK: 0, inputPrice: 0.12, outputPrice: 0, capabilities: [.embedding, .vision], aliases: ["embed-v4.0"], note: "多模态 256K；以官网为准"),
        ModelSpec(model: "embed-english-v3", vendor: "Cohere", contextK: 512, maxOutputK: 0, inputPrice: 0.10, outputPrice: 0, capabilities: [.embedding], aliases: ["embed-english-light-v3"], note: "1024 维；以官网为准"),
        ModelSpec(model: "embed-multilingual-v3", vendor: "Cohere", contextK: 512, maxOutputK: 0, inputPrice: 0.20, outputPrice: 0, capabilities: [.embedding], aliases: [], note: "100+ 语言；以官网为准"),
        ModelSpec(model: "c4ai-aya-expanse-32b", vendor: "Cohere", contextK: 128, maxOutputK: 4, inputPrice: 0, outputPrice: 0, capabilities: [.chat], aliases: ["c4ai-aya-expanse-8b"], note: "开放权重；23 种语言"),
        ModelSpec(model: "llama-4-scout-groq", vendor: "Groq", contextK: 10000, maxOutputK: 8, inputPrice: 0.11, outputPrice: 0.34, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["meta-llama/llama-4-scout-17b-16e-instruct"], note: "Groq 托管价；以 groq.com/pricing 为准"),
        ModelSpec(model: "llama-4-maverick-groq", vendor: "Groq", contextK: 1000, maxOutputK: 8, inputPrice: 0.20, outputPrice: 0.60, capabilities: [.chat, .vision, .tools, .longContext], aliases: ["meta-llama/llama-4-maverick-17b-128e-instruct"], note: "Groq 托管价；以官网为准"),
        ModelSpec(model: "llama-3.3-70b-groq", vendor: "Groq", contextK: 128, maxOutputK: 8, inputPrice: 0.59, outputPrice: 0.79, capabilities: [.chat, .tools, .longContext], aliases: ["llama-3.3-70b-versatile"], note: "Groq 托管价；以官网为准"),
        ModelSpec(model: "qwen-3-32b", vendor: "Groq", contextK: 128, maxOutputK: 8, inputPrice: 0.29, outputPrice: 0.39, capabilities: [.chat, .tools, .thinking], aliases: ["qwen/qwen3-32b"], note: "Groq 托管价（2025）；以官网为准"),
        ModelSpec(model: "kimi-k2-groq", vendor: "Groq", contextK: 256, maxOutputK: 16, inputPrice: 1.00, outputPrice: 3.00, capabilities: [.chat, .tools], aliases: ["moonshotai/kimi-k2-instruct"], note: "Groq 托管价（2025）；以官网为准"),
        ModelSpec(model: "gpt-oss-120b-groq", vendor: "Groq", contextK: 128, maxOutputK: 32, inputPrice: 0.15, outputPrice: 0.75, capabilities: [.chat, .tools, .thinking], aliases: ["openai/gpt-oss-120b"], note: "Groq 托管价（2025）；开放权重；以官网为准"),
        ModelSpec(model: "whisper-large-v3-groq", vendor: "Groq", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio], aliases: ["whisper-large-v3"], note: "按音频小时计费（约 $0.111/小时 2025）；以官网为准"),
        ModelSpec(model: "nova-premier", vendor: "Amazon (AWS)", contextK: 1000, maxOutputK: 10, inputPrice: 2.50, outputPrice: 12.50, capabilities: [.chat, .vision, .video, .tools, .longContext], aliases: ["amazon.nova-premier-v1:0"], note: "AWS 文档核验 1M 上下文/10K 输出；价格为 2025 Bedrock 价，以官网为准"),
        ModelSpec(model: "nova-pro", vendor: "Amazon (AWS)", contextK: 300, maxOutputK: 10, inputPrice: 0.80, outputPrice: 3.20, capabilities: [.chat, .vision, .video, .tools, .longContext], aliases: ["amazon.nova-pro-v1:0"], note: "AWS 文档核验 300K/10K；价格为 2025 Bedrock 价，以官网为准"),
        ModelSpec(model: "nova-lite", vendor: "Amazon (AWS)", contextK: 300, maxOutputK: 10, inputPrice: 0.06, outputPrice: 0.24, capabilities: [.chat, .vision, .video, .tools, .longContext], aliases: ["amazon.nova-lite-v1:0"], note: "AWS 文档核验 300K/10K；价格为 2025 Bedrock 价，以官网为准"),
        ModelSpec(model: "nova-micro", vendor: "Amazon (AWS)", contextK: 128, maxOutputK: 10, inputPrice: 0.035, outputPrice: 0.14, capabilities: [.chat, .tools], aliases: ["amazon.nova-micro-v1:0"], note: "AWS 文档核验 128K/10K 纯文本；价格为 2025 Bedrock 价，以官网为准"),
        ModelSpec(model: "nova-2-lite", vendor: "Amazon (AWS)", contextK: 1000, maxOutputK: 64, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .vision, .video, .tools, .thinking, .longContext], aliases: ["amazon.nova-2-lite"], note: "Nova 2 代（2026 文档核验：1M 上下文、65,536 最大输出、extended thinking）；价格未公布，以官网为准"),
        ModelSpec(model: "nova-2-sonic", vendor: "Amazon (AWS)", contextK: 300, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio, .chat], aliases: ["amazon.nova-2-sonic-v1:0", "Nova 2.5 Sonic"], note: "语音对话；价格未公布，以官网为准"),
        ModelSpec(model: "nova-sonic", vendor: "Amazon (AWS)", contextK: 300, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.audio, .chat], aliases: ["amazon.nova-sonic-v1:0"], note: "双向流式语音；按分钟/音频计费，以官网为准"),
        ModelSpec(model: "nova-canvas", vendor: "Amazon (AWS)", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.image], aliases: ["amazon.nova-canvas-v1:0"], note: "按张计费 $0.04-0.06/张；以官网为准"),
        ModelSpec(model: "nova-reel", vendor: "Amazon (AWS)", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.video], aliases: ["amazon.nova-reel-v1:1"], note: "按秒计费 $0.08/秒；以官网为准"),
        ModelSpec(model: "nova-multimodal-embeddings", vendor: "Amazon (AWS)", contextK: 32, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding], aliases: ["amazon.nova-multimodal-embeddings"], note: "Nova 2 新嵌入模型（文本/图/视频/音频）；价格未公布，以官网为准"),
        ModelSpec(model: "titan-embeddings-text", vendor: "Amazon (AWS)", contextK: 8, maxOutputK: 0, inputPrice: 0.02, outputPrice: 0, capabilities: [.embedding], aliases: ["amazon.titan-embed-text-v2:0", "Titan Embeddings G1 - Text"], note: "1536/1024/512 维；以官网为准"),
        ModelSpec(model: "titan-text-embeddings-v2", vendor: "Amazon (AWS)", contextK: 8, maxOutputK: 0, inputPrice: 0.02, outputPrice: 0, capabilities: [.embedding], aliases: ["amazon.titan-embed-text-v2:0"], note: "Bedrock 在售；以官网为准"),
        ModelSpec(model: "titan-multimodal-embeddings-g1", vendor: "Amazon (AWS)", contextK: 0, maxOutputK: 0, inputPrice: 0, outputPrice: 0, capabilities: [.embedding, .vision, .video], aliases: ["amazon.titan-embed-image-v1"], note: "多模态嵌入；以官网为准"),
        ModelSpec(model: "sonar", vendor: "Perplexity", contextK: 128, maxOutputK: 8, inputPrice: 1.00, outputPrice: 1.00, capabilities: [.chat, .tools], aliases: ["sonar"], note: "联网搜索模型；以官网为准"),
        ModelSpec(model: "sonar-pro", vendor: "Perplexity", contextK: 200, maxOutputK: 8, inputPrice: 3.00, outputPrice: 15.00, capabilities: [.chat, .tools, .longContext], aliases: [], note: "2× 搜索；以官网为准"),
        ModelSpec(model: "sonar-reasoning", vendor: "Perplexity", contextK: 128, maxOutputK: 8, inputPrice: 1.00, outputPrice: 5.00, capabilities: [.chat, .tools, .thinking], aliases: [], note: "推理型；以官网为准"),
        ModelSpec(model: "sonar-reasoning-pro", vendor: "Perplexity", contextK: 128, maxOutputK: 8, inputPrice: 2.00, outputPrice: 8.00, capabilities: [.chat, .tools, .thinking], aliases: [], note: "以官网为准"),
        ModelSpec(model: "sonar-deep-research", vendor: "Perplexity", contextK: 128, maxOutputK: 8, inputPrice: 0, outputPrice: 0, capabilities: [.chat, .tools, .thinking], aliases: [], note: "按次计费；价格未取到，以官网为准"),
        ModelSpec(model: "jamba-mini", vendor: "AI21 Labs", contextK: 256, maxOutputK: 4, inputPrice: 0.20, outputPrice: 0.40, capabilities: [.chat, .tools, .longContext], aliases: ["jamba-1.5-mini"], note: "官网核验 2026-11：$0.2/$0.4；Bedrock 在售"),
        ModelSpec(model: "jamba-large", vendor: "AI21 Labs", contextK: 256, maxOutputK: 4, inputPrice: 2.00, outputPrice: 8.00, capabilities: [.chat, .tools, .longContext], aliases: ["jamba-1.5-large"], note: "官网核验 2026-11：$2/$8；Bedrock 在售"),
        ModelSpec(model: "dbrx", vendor: "Databricks", contextK: 32, maxOutputK: 4, inputPrice: 1.20, outputPrice: 2.40, capabilities: [.chat], aliases: ["databricks/dbrx-instruct"], note: "开放权重；DBRX 推理托管价以官网为准"),
        ModelSpec(model: "llama-3-70b-databricks", vendor: "Databricks", contextK: 8, maxOutputK: 4, inputPrice: 1.00, outputPrice: 2.00, capabilities: [.chat], aliases: [], note: "托管价以官网为准")
    ]

    private static let anthropic: [ModelSpec] = [
        spec("claude-opus-4-1", vAnthropic, 200, 32, 15, 75, [.chat, .vision, .tools, .thinking, .longContext],
             ["claude-opus-4-1-20250805"], "2025-08 最强 Opus"),
        spec("claude-opus-4", vAnthropic, 200, 32, 15, 75, [.chat, .vision, .tools, .thinking, .longContext],
             ["claude-opus-4-20250514"], "混合思考模型"),
        spec("claude-sonnet-4-5", vAnthropic, 200, 64, 3, 15, [.chat, .vision, .tools, .thinking, .longContext],
             ["claude-sonnet-4-5-20250929"], "1M 上下文 beta；长任务首选"),
        spec("claude-sonnet-4", vAnthropic, 200, 64, 3, 15, [.chat, .vision, .tools, .thinking, .longContext],
             ["claude-sonnet-4-20250514"], "1M beta；工具调用增强"),
        spec("claude-haiku-4-5", vAnthropic, 200, 64, 1, 5, [.chat, .vision, .tools, .longContext],
             ["claude-haiku-4-5-20251001"], "最快 4.5；1M beta"),
        spec("claude-haiku-3-5", vAnthropic, 200, 8, 0.8, 4, [.chat, .vision, .tools, .longContext],
             ["claude-3-5-haiku-20241022", "claude-3-5-haiku-latest"], "旧轻量档"),
        spec("claude-sonnet-3-7", vAnthropic, 200, 64, 3, 15, [.chat, .vision, .tools, .thinking, .longContext],
             ["claude-3-7-sonnet-20250219"], "首个混合思考模型；128K 输出 beta"),
        spec("claude-sonnet-3-5", vAnthropic, 200, 8, 3, 15, [.chat, .vision, .tools, .longContext],
             ["claude-3-5-sonnet-20241022", "claude-3-5-sonnet-latest"], "3.5 系列主力"),
        spec("claude-3-haiku", vAnthropic, 200, 4, 0.25, 1.25, [.chat, .vision, .tools, .longContext],
             ["claude-3-haiku-20240307"], "旧轻量"),
        spec("claude-3-opus", vAnthropic, 200, 4, 15, 75, [.chat, .vision, .tools, .longContext],
             ["claude-3-opus-20240229"], "旧旗舰；价格以官方为准"),
        spec("claude-3-sonnet", vAnthropic, 200, 4, 3, 15, [.chat, .vision, .tools, .longContext],
             ["claude-3-sonnet-20240229"], "旧款"),
        spec("claude-2.1", vAnthropic, 200, 4, 0, 0, [.chat],
             ["claude-2"], "旧款；价格以官方为准")
    ]

    // ========================================================================
    // MARK: - Google（Gemini / Gemma）
    // ========================================================================

    private static let google: [ModelSpec] = [
        spec("gemini-3-flash", vGoogle, 0, 0, 0, 0, [.chat, .vision, .audio, .tools, .thinking, .longContext],
             [], "Gemini 3 Flash（2026 在售）；AI Studio 免费档可用；上下文与价格以官网为准"),
        spec("gemini-2.5-pro", vGoogle, 1024, 64, 1.25, 10, [.chat, .vision, .audio, .tools, .thinking, .longContext],
             ["gemini-2.5-pro-exp-03-25"], "≤200K：输入 $1.25/输出 $10；>200K 为 $2.5/$15，1M beta"),
        spec("gemini-2.5-flash", vGoogle, 1024, 64, 0.3, 2.5, [.chat, .vision, .audio, .tools, .thinking, .longContext],
             [], "思考可关闭；1M 上下文性价比款"),
        spec("gemini-2.5-flash-lite", vGoogle, 1024, 64, 0.1, 0.4, [.chat, .vision, .tools, .longContext],
             ["gemini-2.5-flash-lite-preview"], "最低价 2.5"),
        spec("gemini-2.5-flash-image", vGoogle, 32, 0, 0, 0, [.image, .vision],
             ["gemini-2.5-flash-image-preview", "nano-banana"], "Nano Banana 图像生成/编辑；约 $0.039/张"),
        spec("gemini-2.0-flash", vGoogle, 1024, 8, 0.1, 0.4, [.chat, .vision, .audio, .tools, .longContext],
             ["gemini-2.0-flash-001"], "GA 2.0；1M 上下文"),
        spec("gemini-2.0-flash-lite", vGoogle, 1024, 8, 0.075, 0.3, [.chat, .vision, .tools, .longContext],
             ["gemini-2.0-flash-lite-001"], "最低价 2.0"),
        spec("gemini-2.0-pro-exp-02-05", vGoogle, 2048, 8, 0, 0, [.chat, .vision, .tools, .longContext],
             ["gemini-2.0-pro"], "实验版；2M 上下文；价格以官方为准"),
        spec("gemini-1.5-pro", vGoogle, 2048, 8, 1.25, 5, [.chat, .vision, .audio, .tools, .longContext],
             ["gemini-1.5-pro-002"], "2M 上下文；>128K 为 $2.5/$10"),
        spec("gemini-1.5-flash", vGoogle, 1024, 8, 0.075, 0.3, [.chat, .vision, .audio, .tools, .longContext],
             ["gemini-1.5-flash-002"], ""),
        spec("gemini-1.5-flash-8b", vGoogle, 1024, 8, 0.0375, 0.15, [.chat, .vision, .longContext],
             [], "轻量 8B"),
        spec("gemma-3-27b-it", vGoogle, 128, 8, 0, 0, [.chat, .vision, .tools],
             ["gemma3-27b", "gemma-3-27b"], "开源权重；API 免费额度"),
        spec("gemma-3-12b-it", vGoogle, 128, 8, 0, 0, [.chat, .vision, .tools],
             ["gemma3-12b"], "开源权重"),
        spec("gemma-3-4b-it", vGoogle, 128, 8, 0, 0, [.chat, .vision],
             ["gemma3-4b"], "开源权重"),
        spec("gemma-3n-e4b-it", vGoogle, 32, 8, 0, 0, [.chat, .vision, .audio],
             ["gemma-3n"], "端侧多模态开源"),
        spec("gemma-2-27b-it", vGoogle, 8, 8, 0, 0, [.chat],
             ["gemma2-27b"], "开源权重"),
        spec("gemma-2-9b-it", vGoogle, 8, 8, 0, 0, [.chat],
             ["gemma2-9b"], "开源权重"),
        spec("text-embedding-004", vGoogle, 2, 0, 0, 0, [.embedding],
             ["textembedding-gecko@003", "text-embedding-005"], "768 维；AI Studio 免费额度"),
        spec("gemini-embedding-exp-03-07", vGoogle, 8, 0, 0, 0, [.embedding, .longContext],
             ["gemini-embedding"], "3072 维实验版"),
        spec("imagen-3.0-generate-002", vGoogle, 0, 0, 0, 0, [.image],
             ["imagen-3", "imagen"], "按张 $0.03；Vertex 需开 imagen-3.0"),
        spec("veo-2.0-generate-001", vGoogle, 0, 0, 0, 0, [.video],
             ["veo-2"], "视频生成；按秒 $0.35"),
        spec("veo-3.0-generate-preview", vGoogle, 0, 0, 0, 0, [.video],
             ["veo-3"], "视频生成；按秒 $0.40–0.75，以官方为准")
    ]

    // ========================================================================
    // MARK: - DeepSeek（官方 2026-11 定价页逐条核对）
    // ========================================================================

    private static let deepSeek: [ModelSpec] = [
        spec("deepseek-flash", vDeepSeek, 1024, 384, 0.3, 1.2, [.chat, .vision, .tools, .thinking, .longContext],
             ["deepseek-v4-flash", "deepseek-v4-flash-vision-exp"],
             "官方 2026-11：DeepSeek-V4.1-Flash-1017；1M 上下文 / 384K 最大输出；"
             + "表价为峰值（低谷半价），缓存命中 $0.006；旧名 deepseek-v4-flash 仍受理"),
        spec("deepseek-v4-pro", vDeepSeek, 1024, 384, 1.32, 3.96, [.chat, .tools, .thinking, .longContext],
             ["deepseek-v4-pro-0813"],
             "官方 2026-11：DeepSeek-V4-Pro-0813；1M 上下文 / 384K 最大输出；不支持视觉；"
             + "表价为峰值（低谷半价），缓存命中 $0.044"),
        spec("deepseek-chat", vDeepSeek, 128, 8, 0.56, 1.68, [.chat, .tools],
             ["deepseek-v3", "deepseek-v3-0324"],
             "旧名（V3.x）；2026-11 已被 deepseek-flash / deepseek-v4-pro 取代，"
             + "此处保留 2025 年牌价供对账；以官网为准"),
        spec("deepseek-reasoner", vDeepSeek, 128, 64, 0.55, 2.19, [.chat, .thinking, .tools],
             ["deepseek-r1", "deepseek-r1-0528"],
             "旧名（R1）；2026-11 已被取代；R1 思维链计入输出 token；历史牌价供对账"),
        spec("deepseek-v3.2-exp", vDeepSeek, 128, 64, 0, 0, [.chat, .tools, .thinking],
             ["deepseek-v3.2-exp"], "2025 实验快照（DSA 稀疏注意力，兼容 V3.2 系列）；价以官网为准"),
        spec("deepseek-v2.5", vDeepSeek, 128, 4, 0.14, 0.28, [.chat],
             ["deepseek-v2.5-1210"], "旧版合并模型；价以官网为准"),
        spec("deepseek-coder", vDeepSeek, 128, 8, 0, 0, [.chat, .tools],
             ["deepseek-coder-v2"], "旧版代码模型；已并入新版 deepseek-flash")
    ]

    // ========================================================================
    // MARK: - 智谱（ChatGLM / GLM）—— 官方 2026-11 定价页逐条核对（元/1M 按 7.2 折算）
    // ========================================================================

    private static let zhipu: [ModelSpec] = [
        // —— 最新 / 旗舰 ——
        spec("glm-5.4", vZhipu, 1024, 128, 0, 0, [.chat, .vision, .tools, .thinking, .longContext],
             ["glm54"], "2026-11 新旗舰（Loop Transformer 架构）；暂仅供 Coding Plan，API 价以官网为准"),
        spec("glm-5.3", vZhipu, 1024, 128, 1.11, 3.89, [.chat, .tools, .thinking, .longContext],
             ["glm53"], "官方 2026-11：¥8/¥28；缓存命中 ¥2"),
        spec("glm-5.3-flash", vZhipu, 1024, 128, 0.111, 0.389, [.chat, .vision, .video, .tools, .longContext],
             ["glm53flash"], "官方 2026-11：¥0.8/¥2.8；原生多模态（图片/视频/文件/文本）"),
        spec("glm-5.3-flashx", vZhipu, 1024, 128, 0.278, 0.972, [.chat, .vision, .video, .tools, .longContext],
             ["glm53flashx"], "官方 2026-11：¥2/¥7；约 200 tokens/s 高速版"),
        spec("glm-5.3-flashx-legal", vZhipu, 1024, 128, 0.278, 0.972, [.chat, .vision, .tools, .longContext],
             ["glm53flashxlegal"], "法律场景优化；¥2/¥7"),
        spec("glm-5.2", vZhipu, 1024, 128, 1.11, 3.89, [.chat, .tools, .thinking, .longContext],
             ["glm52"], "官方 2026-11：¥8/¥28"),
        spec("glm-5.1", vZhipu, 1024, 128, 0.833, 3.33, [.chat, .tools, .thinking, .longContext],
             ["glm51"], "官方 2026-11：¥6/¥24（输入 <32K），≥32K 为 ¥8/¥28"),
        spec("glm-5-turbo", vZhipu, 1024, 128, 0.694, 3.06, [.chat, .tools, .thinking, .longContext],
             ["glm5turbo"], "官方 2026-11：¥5/¥22（输入 <32K），≥32K 为 ¥7/¥26"),
        spec("glm-5", vZhipu, 1024, 128, 0.556, 2.5, [.chat, .tools, .thinking, .longContext],
             ["glm5"], "官方 2026-11：¥4/¥18（输入 <32K），≥32K 为 ¥6/¥22"),
        spec("glm-5v-turbo", vZhipu, 1024, 128, 0.694, 3.06, [.vision, .chat, .tools, .thinking, .longContext],
             ["glm5vturbo"], "多模态 Coding 基座；¥5/¥22（输入 <32K），≥32K 为 ¥7/¥26"),
        // —— 文本（上一代，官网在售） ——
        spec("glm-4.7", vZhipu, 200, 128, 0.417, 1.94, [.chat, .tools, .thinking, .longContext],
             ["glm47"], "官方 2026-11 分档：¥2/¥8（短输出）…¥4/¥16（输入 ≥32K）"),
        spec("glm-4.7-flashx", vZhipu, 200, 128, 0.069, 0.417, [.chat, .tools, .longContext],
             ["glm47flashx"], "官方 2026-11：¥0.5/¥3"),
        spec("glm-4.7-flash", vZhipu, 200, 128, 0, 0, [.chat, .tools, .longContext],
             ["glm47flash"], "免费"),
        spec("glm-4.6", vZhipu, 200, 128, 0, 0, [.chat, .tools, .thinking, .longContext],
             ["glm46"], "200K 上下文；官网价格表未列，价以官网为准"),
        spec("glm-4.5", vZhipu, 128, 96, 0, 0, [.chat, .tools, .thinking],
             ["glm45", "glm-4.5-latest"], "128K 上下文 / 96K 输出；官网价格表未列，价以官网为准"),
        spec("glm-4.5-air", vZhipu, 128, 96, 0.111, 0.833, [.chat, .tools, .thinking],
             ["glm45-air"], "官方 2026-11 分档：¥0.8/¥2（输出 <0.2K）…¥1.2/¥8（输入 ≥32K）"),
        spec("glm-4.5-airx", vZhipu, 128, 96, 0, 0, [.chat, .tools],
             ["glm45-airx"], "极速版；价以官网为准"),
        spec("glm-4.5-flash", vZhipu, 128, 96, 0, 0, [.chat, .tools],
             ["glm45-flash"], "免费"),
        spec("glm-4-plus", vZhipu, 128, 4, 0.694, 0.694, [.chat, .tools],
             ["glm4-plus", "glm-4-plus-2024"], "官方 2026-11：¥5/¥5（旧牌价 ¥50/1M 已下调）"),
        spec("glm-4-air", vZhipu, 128, 4, 0.069, 0.069, [.chat, .tools],
             ["glm4-air", "glm-4-air-250414"], "官方 2026-11：¥0.5/¥0.5"),
        spec("glm-4-airx", vZhipu, 8, 8, 1.389, 1.389, [.chat, .tools],
             ["glm4-airx"], "官方 2026-11：¥10/¥10；8K 上下文旧高速版"),
        spec("glm-4-long", vZhipu, 1024, 4, 0.139, 0.139, [.chat, .longContext],
             ["glm-4-long-v1"], "官方 2026-11：¥1/¥1；1M 上下文"),
        spec("glm-4-assistant", vZhipu, 128, 0, 0.694, 0.694, [.chat],
             [], "官方 2026-11：¥5/¥5"),
        spec("glm-4-flashx-250414", vZhipu, 128, 16, 0.014, 0.014, [.chat],
             ["glm-4-flashx"], "官方 2026-11：¥0.1/¥0.1"),
        spec("glm-4-flash-250414", vZhipu, 128, 16, 0, 0, [.chat],
             ["glm4-flash"], "免费"),
        spec("autoglm-phone", vZhipu, 20, 2, 0, 0, [.chat, .tools],
             ["auto-glm-phone"], "手机智能助理框架（App 操作）；价以官网为准"),
        // —— 视觉理解 ——
        spec("glm-4.6v", vZhipu, 128, 32, 0.139, 0.417, [.vision, .chat, .tools],
             ["glm46v"], "官方 2026-11：¥1/¥3（输入 <32K），≥32K 为 ¥2/¥6"),
        spec("glm-4.6v-flashx", vZhipu, 128, 32, 0.021, 0.208, [.vision, .chat],
             ["glm46vflashx"], "官方 2026-11：¥0.15/¥1.5（输入 <32K）"),
        spec("glm-4.6v-flash", vZhipu, 128, 32, 0, 0, [.vision, .chat],
             ["glm46vflash"], "免费视觉推理"),
        spec("glm-4.5v", vZhipu, 128, 32, 0.278, 0.833, [.vision, .chat],
             ["glm45v"], "官方 2026-11：¥2/¥6（输入 <32K）"),
        spec("glm-4v-plus-0111", vZhipu, 16, 4, 0.556, 0.556, [.vision, .chat, .tools],
             ["glm4v-plus", "glm-4v-plus"], "官方 2026-11：¥4/¥4；16K 上下文"),
        spec("glm-4v-flash", vZhipu, 4, 4, 0, 0, [.vision, .chat],
             ["glm4v-flash"], "免费视觉模型；4K 上下文"),
        spec("glm-4.1v-thinking-flashx", vZhipu, 64, 16, 0.278, 0.278, [.vision, .chat, .thinking],
             ["glm-4.1v-thinking"], "官方 2026-11：¥2/¥2"),
        spec("glm-4.1v-thinking-flash", vZhipu, 64, 16, 0, 0, [.vision, .chat, .thinking],
             [], "免费视觉推理"),
        spec("glm-ocr", vZhipu, 32, 0, 0.028, 0.028, [.vision],
             ["glm-ocr-2512"], "官方 2026-11：¥0.2/¥0.2；图文解析（单图 ≤10MB、PDF ≤50MB）"),
        // —— 推理（Z1 系列） ——
        spec("glm-z1-air", vZhipu, 128, 0, 0.069, 0.069, [.chat, .thinking],
             ["glm-z1-air-2025"], "官方 2026-11：¥0.5/¥0.5"),
        spec("glm-z1-airx", vZhipu, 32, 0, 0.694, 0.694, [.chat, .thinking],
             [], "官方 2026-11：¥5/¥5；32K 高速推理"),
        spec("glm-z1-flashx", vZhipu, 128, 0, 0.014, 0.014, [.chat, .thinking],
             [], "官方 2026-11：¥0.1/¥0.1"),
        spec("glm-z1-flash", vZhipu, 128, 0, 0, 0, [.chat, .thinking],
             [], "免费推理"),
        spec("glm-z1", vZhipu, 32, 32, 0.14, 0.56, [.chat, .thinking],
             ["glmz1"], "旧推理版（2025-05）；官网价格表未列，价以官网为准"),
        // —— 绘图 / 视频 ——
        spec("glm-image", vZhipu, 0, 0, 0, 0, [.image],
             ["glm-image-1"], "官方 2026-11：0.1 元/次；多分辨率"),
        spec("cogview-4", vZhipu, 0, 0, 0, 0, [.image],
             ["cogview4"], "官方 2026-11：0.06 元/次（Batch 0.03）"),
        spec("cogview-3-flash", vZhipu, 0, 0, 0, 0, [.image],
             [], "免费绘图"),
        spec("cogview-3", vZhipu, 0, 0, 0, 0, [.image],
             ["cogview"], "旧版绘图；价以官网为准"),
        spec("cogvideox-3", vZhipu, 0, 0, 0, 0, [.video],
             ["cogvideox3"], "官方 2026-11：1 元/次；支持首尾帧"),
        spec("cogvideox-2", vZhipu, 0, 0, 0, 0, [.video],
             ["cogvideox2"], "官方 2026-11：0.5 元/次（Batch 0.25）"),
        spec("cogvideox-flash", vZhipu, 0, 0, 0, 0, [.video],
             [], "免费视频生成"),
        spec("viduq1-text", vZhipu, 0, 0, 0, 0, [.video],
             ["vidu-q1", "viduq1"], "官方 2026-11：2.5 元/次（1080p 文生视频）"),
        spec("viduq1-image", vZhipu, 0, 0, 0, 0, [.video],
             [], "官方 2026-11：2.5 元/次（图生视频）"),
        spec("viduq1-start-end", vZhipu, 0, 0, 0, 0, [.video],
             [], "官方 2026-11：2.5 元/次（首尾帧）"),
        spec("vidu2-image", vZhipu, 0, 0, 0, 0, [.video],
             ["vidu2"], "官方 2026-11：1.25 元/次（720p 图生视频）"),
        spec("vidu2-start-end", vZhipu, 0, 0, 0, 0, [.video],
             [], "官方 2026-11：1.25 元/次（首尾帧）"),
        spec("vidu2-reference", vZhipu, 0, 0, 0, 0, [.video],
             [], "官方 2026-11：2.5 元/次（参考生视频）"),
        // —— 语音 ——
        spec("glm-tts", vZhipu, 0, 0, 0, 0, [.audio],
             ["glm-tts-1"], "官方 2026-11：2 元/万字符；流式与非流式"),
        spec("glm-tts-clone", vZhipu, 0, 0, 0, 0, [.audio],
             [], "音色克隆；6 元/次（3 秒音频）"),
        spec("glm-asr-2512", vZhipu, 0, 0, 2.22, 0, [.audio],
             ["glm-asr"], "官方 2026-11：输入 ¥16/1M（约 0.0002 元/秒），输出不计费"),
        spec("glm-4-voice", vZhipu, 0, 0, 11.11, 11.11, [.audio],
             [], "实时语音对话；官方 2026-11：80 元/1M"),
        spec("glm-realtime-flash", vZhipu, 0, 0, 0, 0, [.audio, .video],
             ["glm-realtime"], "实时音视频；音频 0.18 元/分钟、视频 1.2 元/分钟"),
        spec("glm-realtime-air", vZhipu, 0, 0, 0, 0, [.audio, .video],
             [], "实时音视频；音频 0.3 元/分钟、视频 2.1 元/分钟"),
        // —— 向量 / 代码 / 重排 ——
        spec("embedding-3", vZhipu, 8, 0, 0.069, 0, [.embedding],
             ["embedding3", "embedding-v3"], "官方 2026-11：¥0.5/1M；Batch 半价"),
        spec("embedding-2", vZhipu, 8, 0, 0.069, 0, [.embedding],
             ["embedding2", "embedding-v2"], "官方 2026-11：¥0.5/1M"),
        spec("codegeex-4", vZhipu, 128, 32, 0.014, 0.014, [.chat, .tools],
             ["codegeex"], "代码生成；官方 2026-11：¥0.1/1M"),
        spec("rerank", vZhipu, 4, 0, 0.111, 0, [.rerank],
             ["glm-rerank"], "文本重排；官方 2026-11：¥0.8/1M")
    ]

    // ========================================================================
    // MARK: - 阿里（通义千问 Qwen / 百炼 DashScope）
    // ========================================================================
    // 注：qwen-max / plus / turbo / long 等为 2025 牌价折算；官方 2026-11 在售新代为
    // qwen4-max / qwen3.7-plus / qwen3.8-flash（价格为 JS 表格未能取到 → 填 0 注明
    // 「以官网为准」）。百炼还托管第三方模型（deepseek-v4-pro-0813 / deepseek-v4.1-flash /
    // kimi-k3 / glm-5.3 / MiniMax-M3.1-Flash 等），以百炼控制台模型市场为准。

    private static let qwen: [ModelSpec] = [
        // —— 官方 2026-11 在售新代 ——
        spec("qwen4-max", vQwen, 0, 0, 0, 0, [.chat, .vision, .tools, .longContext],
             ["qwen-4-max"], "官方 2026-11 在售（复杂推理与编程，支持视觉）；价以官网为准"),
        spec("qwen3.7-plus", vQwen, 0, 0, 0, 0, [.chat, .vision, .tools],
             ["qwen-3.7-plus"], "官方 2026-11 在售（性能/速度/成本均衡）；价以官网为准"),
        spec("qwen3.8-flash", vQwen, 0, 0, 0, 0, [.chat, .tools],
             ["qwen-3.8-flash"], "官方 2026-11 在售（快速低成本）；价以官网为准"),
        // —— 上一代（2025 牌价折算） ——
        spec("qwen-max", vQwen, 32, 8, 0.33, 1.33, [.chat, .tools],
             ["qwenmax", "qwen-max-2025-01-25"], "折算价 ¥2.4/¥9.6；新版 1M 上下文需申请"),
        spec("qwen-plus", vQwen, 128, 8, 0.11, 0.28, [.chat, .tools],
             ["qwenplus", "qwen-plus-2024"], "折算价 ¥0.8/¥2"),
        spec("qwen-turbo", vQwen, 128, 8, 0.042, 0.083, [.chat, .tools],
             ["qwenturbo"], "折算价 ¥0.3/¥0.6"),
        spec("qwen-long", vQwen, 1024, 32, 0.07, 0.28, [.chat, .tools, .longContext],
             ["qwenlong"], "长文档 1M；折算价"),
        spec("qwen3-max", vQwen, 1024, 32, 1.6, 6.4, [.chat, .tools, .longContext],
             ["qwen3max"], "2025-09 发布；价格以官方为准"),
        spec("qwen3-max-preview", vQwen, 1024, 32, 0, 0, [.chat, .tools, .longContext],
             ["qwen3-max-preview"], "2025-09 预览版；价以官网为准"),
        spec("qwen3-coder-plus", vQwen, 1024, 64, 0, 0, [.chat, .tools],
             ["qwen3-coder", "qwen3coderplus"], "代码模型 1M；价以官方为准"),
        spec("qwen3-omni", vQwen, 1024, 0, 0, 0, [.chat, .vision, .audio, .video, .tools],
             ["qwen3-omni-flash"], "2025-09 全模态（文本/图像/音频/视频输入，文本+语音输出）；价以官网为准"),
        spec("qwen-vl-max", vQwen, 32, 8, 0.42, 1.25, [.vision, .chat, .tools],
             ["qwen-vl-max-2024"], "折算价 ¥3/¥9"),
        spec("qwen-vl-plus", vQwen, 32, 8, 0.21, 0.63, [.vision, .chat],
             ["qwen-vl-plus-2024"], "折算价"),
        spec("qwen2.5-72b-instruct", vQwen, 128, 8, 0, 0, [.chat, .tools],
             ["qwen2.5-72b"], "开源权重；托管免费额度"),
        spec("qwen2.5-7b-instruct", vQwen, 32, 8, 0, 0, [.chat, .tools],
             ["qwen2.5-7b"], "开源权重；32K"),
        spec("qwen2.5-vl-72b-instruct", vQwen, 128, 8, 0, 0, [.vision, .chat, .tools],
             ["qwen2.5-vl"], "开源视觉 72B"),
        spec("qwen3-235b-a22b", vQwen, 128, 32, 0, 0, [.chat, .tools, .thinking],
             ["qwen3-235b"], "开源 MoE；混合推理"),
        spec("qwen3-32b", vQwen, 32, 32, 0, 0, [.chat, .tools],
             ["qwen3-32b-dense"], "开源权重"),
        spec("qwq-plus", vQwen, 32, 32, 0, 0, [.chat, .thinking],
             ["qwq-plus-preview"], "2025 推理 API 版（开源对应 qwq-32b）；价以官网为准"),
        spec("qwq-32b", vQwen, 32, 32, 0, 0, [.chat, .thinking],
             ["qwq-32b-preview"], "开源推理权重"),
        spec("text-embedding-v3", vQwen, 8, 0, 0.097, 0, [.embedding],
             ["text-embedding-v3"], "折算价 ¥0.7/1M"),
        spec("text-embedding-v2", vQwen, 8, 0, 0.07, 0, [.embedding],
             [], "折算价 ¥0.5/1M"),
        spec("text-embedding-v1", vQwen, 8, 0, 0.05, 0, [.embedding],
             [], "旧版向量"),
        spec("wanx2.1-t2i-turbo", vQwen, 0, 0, 0, 0, [.image],
             ["wanx-t2i-turbo", "wanx"], "绘图；按张约 ¥0.016"),
        spec("wanx2.1-t2i-plus", vQwen, 0, 0, 0, 0, [.image],
             ["wanx-t2i", "wanx-plus"], "绘图；按张约 ¥0.2"),
        spec("paraformer-realtime-v2", vQwen, 0, 0, 0, 0, [.audio],
             ["paraformer-v2", "paraformer"], "实时语音识别；按小时计费"),
        spec("sensevoice-v1", vQwen, 0, 0, 0, 0, [.audio],
             ["sensevoice"], "语音识别；按小时计费")
    ]

    // ========================================================================
    // MARK: - 字节（豆包 Doubao / 火山方舟）
    // ========================================================================

    private static let doubao: [ModelSpec] = [
        spec("doubao-1.5-pro-32k", vDoubao, 32, 12, 0.11, 0.28, [.chat, .tools],
             ["doubao-pro"], "折算价 ¥0.8/¥2；12K 输出"),
        spec("doubao-1.5-pro-256k", vDoubao, 256, 12, 0.11, 0.28, [.chat, .tools, .longContext],
             ["doubao-1.5-pro"], "256K 上下文；折算价"),
        spec("doubao-1.5-lite-32k", vDoubao, 32, 12, 0.042, 0.083, [.chat],
             ["doubao-lite"], "轻量；折算价"),
        spec("doubao-1.5-vision-pro-32k", vDoubao, 32, 12, 0.11, 0.28, [.vision, .chat],
             ["doubao-vision-pro-32k", "doubao-vision"], "视觉理解；折算价"),
        spec("doubao-1.5-thinking-pro", vDoubao, 32, 32, 0, 0, [.chat, .thinking],
             ["doubao-thinking-pro"], "推理版；价以官方为准"),
        spec("doubao-seed-1.6", vDoubao, 256, 0, 0, 0, [.chat, .vision, .tools],
             ["doubao-1.6", "doubao-seed-1.6-flash"], "2025 版 Seed 1.6（256K 上下文）；价以官网为准"),
        spec("doubao-pro-32k", vDoubao, 32, 4, 0.11, 0.28, [.chat],
             [], "旧版 pro；折算价"),
        spec("doubao-pro-128k", vDoubao, 128, 4, 0.11, 0.28, [.chat],
             [], "旧版"),
        spec("doubao-pro-256k", vDoubao, 256, 4, 0.11, 0.28, [.chat, .longContext],
             [], "旧版长上下文"),
        spec("doubao-embedding", vDoubao, 4, 0, 0.056, 0, [.embedding],
             ["doubao-embed"], "折算价 ¥0.4/1M"),
        spec("doubao-seedream-3-0-t2i", vDoubao, 0, 0, 0, 0, [.image],
             ["seedream", "doubao-seedream"], "绘图；按张约 ¥0.2"),
        spec("seedance-1.0-lite-t2v", vDoubao, 0, 0, 0, 0, [.video],
             ["seedance"], "视频生成；按秒计费"),
        spec("seedance-1.0-pro-t2v", vDoubao, 0, 0, 0, 0, [.video],
             ["seedance-pro"], "视频生成（高清档）；按秒计费")
    ]

    // ========================================================================
    // MARK: - 腾讯（混元 Hunyuan）
    // ========================================================================

    private static let hunyuan: [ModelSpec] = [
        spec("hunyuan-turbos", vHunyuan, 32, 8, 0, 0, [.chat, .tools],
             ["hunyuan-turbos-latest"], "主流版；价以官方为准"),
        spec("hunyuan-t1", vHunyuan, 256, 64, 0, 0, [.chat, .thinking],
             ["hunyuan-t1-latest"], "混合推理；价以官方为准"),
        spec("hunyuan-large", vHunyuan, 128, 8, 0, 0, [.chat],
             ["hunyuan-large-1"], "旧旗舰"),
        spec("hunyuan-standard", vHunyuan, 32, 8, 0, 0, [.chat],
             ["hunyuan-standard-256k"], "标准版"),
        spec("hunyuan-lite", vHunyuan, 8, 4, 0, 0, [.chat],
             ["hunyuan-lite-1"], "轻量"),
        spec("hunyuan-vision", vHunyuan, 8, 4, 0, 0, [.vision, .chat],
             ["hunyuan-vision-pro"], "视觉理解"),
        spec("hunyuan-embedding", vHunyuan, 2, 0, 0, 0, [.embedding],
             ["hunyuan-embed"], "向量；价以官方为准"),
        spec("hunyuan-video", vHunyuan, 0, 0, 0, 0, [.video],
             ["hunyuan-video-t2v"], "视频生成；按秒计费")
    ]

    // ========================================================================
    // MARK: - Moonshot（Kimi）—— 官方 2026-11 模型列表核对
    // ========================================================================

    private static let moonshot: [ModelSpec] = [
        // —— 官方 2026-11 在售 ——
        spec("kimi-k3.1-pro", vMoonshot, 1024, 128, 0, 0, [.chat, .vision, .tools, .thinking, .longContext],
             ["kimi-k3.1-pro", "k3.1-pro"],
             "官方 2026-11：3 万亿参数旗舰；1M 上下文；max_completion_tokens 默认 128K / 最大 1M；"
             + "始终开启思考（reasoning_effort 三档）；价格表为 JS 渲染未能取到，以官网为准"),
        spec("kimi-k3.1-pro-highspeed", vMoonshot, 1024, 128, 0, 0, [.chat, .vision, .tools, .thinking, .longContext],
             ["kimi-k3.1-pro-高速"],
             "K3.1 Pro 高速版（约 2~3 倍速度）；不适用新用户代金券；价以官网为准"),
        spec("kimi-k3", vMoonshot, 1024, 128, 0, 0, [.chat, .vision, .tools, .thinking, .longContext],
             ["kimi-k3-latest", "moonshotai/kimi-k3"],
             "官方 2026-11：全球首个开源 3T 级模型（2.8 万亿参数）；1M 上下文；价以官网为准"),
        // —— 已下线（官方 2026-11 模型列表标注；保留历史牌价供对账） ——
        spec("moonshot-v1-8k", vMoonshot, 8, 8, 1.67, 1.67, [.chat],
             ["moonshot-v1-8k-240105"], "已下线；2025 折算价 ¥12/1M"),
        spec("moonshot-v1-32k", vMoonshot, 32, 32, 3.33, 3.33, [.chat],
             ["moonshot-v1-32k-240105"], "已下线；2025 折算价 ¥24/1M"),
        spec("moonshot-v1-128k", vMoonshot, 128, 128, 13.33, 13.33, [.chat, .longContext],
             ["moonshot-v1-128k-240105"], "已下线；2025 折算价 ¥96/1M"),
        spec("moonshot-v1-vision", vMoonshot, 32, 32, 3.33, 3.33, [.vision, .chat],
             ["moonshot-vision"], "已下线；2025 折算价"),
        spec("kimi-k2-0711-preview", vMoonshot, 256, 128, 0.56, 2.22, [.chat, .tools],
             ["kimi-k2", "moonshotai/kimi-k2-instruct"],
             "官方 2026-11 已下线（12 月底全面下线）；1T 参数 MoE 开源；2025 折算价 ¥4/¥16"),
        spec("kimi-k2-thinking", vMoonshot, 256, 128, 0, 0, [.chat, .tools, .thinking],
             ["kimi-k2-thinking-2025"], "2025-11 思考版；已被 kimi-k3 系列取代；价以官网为准"),
        spec("kimi-k2-turbo", vMoonshot, 256, 128, 0, 0, [.chat, .tools],
             ["kimi-k2-turbo-2025"], "2025-11 高速版（约 2 倍出速）；价以官网为准"),
        spec("kimi-latest", vMoonshot, 256, 128, 0.56, 2.22, [.chat, .tools],
             ["kimi-k2-latest"], "已下线；历史指向 K2"),
        spec("kimi-thinking-preview", vMoonshot, 256, 64, 8.33, 8.33, [.chat, .thinking, .tools],
             ["kimi-thinking"], "已下线；2025 折算价 ¥60/1M"),
        spec("kimi-vl-a3b-thinking", vMoonshot, 128, 32, 0, 0, [.vision, .chat, .thinking],
             ["kimi-vl"], "开源多模态推理权重；价以官网为准")
    ]

    // ========================================================================
    // MARK: - MiniMax
    // ========================================================================

    private static let miniMax: [ModelSpec] = [
        spec("minimax-text-01", vMiniMax, 4000, 64, 0, 0, [.chat, .tools, .longContext],
             ["MiniMax-Text-01"], "最长 4M 上下文；价以官方为准"),
        spec("minimax-m1", vMiniMax, 1000, 40, 0, 0, [.chat, .thinking],
             ["MiniMax-M1"], "456B 开源 MoE；1M 上下文；输出上限以官方为准"),
        spec("minimax-m2", vMiniMax, 204, 128, 0, 0, [.chat, .tools, .thinking],
             ["MiniMax-M2"], "204.8K 上下文；价以官方为准"),
        spec("abab6.5s-chat", vMiniMax, 128, 8, 0, 0, [.chat],
             ["abab6.5s", "abab6.5"], "价以官方为准"),
        spec("speech-02-turbo", vMiniMax, 0, 0, 0, 0, [.audio],
             ["speech-02", "minimax-tts"], "TTS；按字符计费"),
        spec("speech-02-hd", vMiniMax, 0, 0, 0, 0, [.audio],
             [], "高清 TTS；按字符计费")
    ]

    // ========================================================================
    // MARK: - 阶跃星辰（StepFun）
    // ========================================================================

    private static let stepFun: [ModelSpec] = [
        spec("step-3", vStepFun, 0, 0, 0, 0, [.chat, .vision, .tools, .thinking],
             ["step-3-2025"], "2025 多模态推理；上下文与价格以官网为准"),
        spec("step-2-16k", vStepFun, 16, 8, 1.39, 2.78, [.chat, .tools],
             ["step2", "step-2-16k-2024"], "折算价 ¥10/¥20 每 1M"),
        spec("step-2-mini", vStepFun, 16, 8, 1.39, 2.78, [.chat],
             ["step2-mini"], "折算价；价以官方为准"),
        spec("step-1-8k", vStepFun, 8, 4, 0.14, 0.56, [.chat],
             ["step1-8k"], "折算价 ¥1/¥4"),
        spec("step-1-32k", vStepFun, 32, 8, 0.83, 1.67, [.chat],
             ["step1-32k"], "折算价 ¥6/¥12"),
        spec("step-1-128k", vStepFun, 128, 8, 0, 0, [.chat, .longContext],
             ["step1-128k"], "长上下文；价以官方为准"),
        spec("step-1-256k", vStepFun, 256, 8, 0, 0, [.chat, .longContext],
             ["step1-256k"], "超长上下文；价以官方为准"),
        spec("step-1-flash", vStepFun, 128, 8, 0, 0, [.chat],
             ["step1-flash"], "低价档（常有免费额度）；价以官方为准"),
        spec("step-1v-32k", vStepFun, 32, 4, 0, 0, [.vision, .chat],
             ["step-1v", "step1v"], "视觉理解"),
        spec("step-1x-medium", vStepFun, 0, 0, 0, 0, [.image],
             ["step-1x", "step1x"], "图像生成；按张计费"),
        spec("step-video-t2v", vStepFun, 2, 0, 0, 0, [.video],
             ["step-video"], "开源视频生成 30B；价以托管方为准")
    ]

    // ========================================================================
    // MARK: - 零一万物（Yi）
    // ========================================================================

    private static let lingyi: [ModelSpec] = [
        spec("yi-large", vLingyi, 32, 8, 2.78, 2.78, [.chat, .tools],
             ["yi-large-2024"], "折算价 ¥20/1M"),
        spec("yi-lightning", vLingyi, 16, 8, 0.35, 0.35, [.chat],
             ["yi-lightning-2024"], "折算价 ¥2.5/1M"),
        spec("yi-medium", vLingyi, 16, 8, 0.35, 0.35, [.chat],
             ["yi-medium-2024"], "折算价 ¥2.5/1M"),
        spec("yi-spark", vLingyi, 16, 8, 0, 0, [.chat],
             ["yi-spark-2024"], "免费额度"),
        spec("yi-vision", vLingyi, 16, 8, 0.35, 0.35, [.vision, .chat],
             ["yi-vision-2024"], "视觉；折算价"),
        spec("yi-large-rag", vLingyi, 32, 8, 2.78, 2.78, [.chat, .longContext],
             ["yi-large-rag-2024"], "RAG 增强；折算价"),
        spec("yi-large-preview", vLingyi, 32, 8, 0, 0, [.chat],
             ["yi-large-turbo"], "预览档；价以官方为准")
    ]

    // ========================================================================
    // MARK: - 百川（Baichuan）
    // ========================================================================

    private static let baichuan: [ModelSpec] = [
        spec("Baichuan4", vBaichuan, 32, 8, 0, 0, [.chat],
             ["baichuan4"], "价以官方为准；2024-10"),
        spec("Baichuan3-Turbo", vBaichuan, 128, 8, 0, 0, [.chat, .longContext],
             ["baichuan3-turbo-128k"], "价以官方为准"),
        spec("Baichuan2-Turbo", vBaichuan, 32, 8, 0, 0, [.chat],
             ["baichuan2-turbo"], "旧款；价以官方为准"),
        spec("Baichuan-Text-Embedding", vBaichuan, 0, 0, 0, 0, [.embedding],
             ["baichuan-embedding"], "向量（窗口 512 token）；价以官方为准")
    ]

    // ========================================================================
    // MARK: - 讯飞星火（Spark）
    // ========================================================================

    private static let spark: [ModelSpec] = [
        spec("Spark-4.0-Ultra", vSpark, 128, 8, 0, 0, [.chat, .tools, .longContext],
             ["spark-4.0-ultra"], "旗舰；价以官方为准"),
        spec("Spark-Pro", vSpark, 128, 8, 0, 0, [.chat, .tools],
             ["spark-pro", "spark-pro-128k"], "专业版；版本差异较大，价以官方为准"),
        spec("Spark-Lite", vSpark, 8, 4, 0, 0, [.chat],
             ["spark-lite"], "轻量"),
        spec("Spark-Max", vSpark, 8, 8, 0, 0, [.chat],
             ["spark-max-32k"], "Max 版；价以官方为准"),
        spec("Spark-Describe", vSpark, 0, 0, 0, 0, [.chat],
             ["spark-describe", "Spark-Describe-4.0"], "讯飞星火 Spark-Describe 文本生成系列（3.5/4.0 档）；价以官网为准"),
        spec("Spark-Desk", vSpark, 8, 4, 0, 0, [.chat],
             ["spark-desk"], "旧版")
    ]

    // ========================================================================
    // MARK: - 百度（ERNIE / 文心）
    // ========================================================================

    private static let baidu: [ModelSpec] = [
        spec("ernie-5.0", vBaidu, 0, 0, 0, 0, [.chat, .tools],
             ["ERNIE-5.0"], "2025 底发布；价以官网为准"),
        spec("ernie-x1-turbo", vBaidu, 0, 0, 0, 0, [.chat, .thinking, .tools],
             ["ERNIE-X1-Turbo", "ernie-x1"], "深度推理 Turbo 档；价以官网为准"),
        spec("ERNIE-4.5-Turbo-128K", vBaidu, 128, 8, 0.11, 0.44, [.chat, .tools, .longContext],
             ["ernie-4.5-turbo", "ernie-4.5-turbo-128k"], "折算价 ¥0.8/¥3.2"),
        spec("ERNIE-Speed", vBaidu, 128, 8, 0, 0, [.chat],
             ["ernie-speed"], "免费"),
        spec("ERNIE-Lite", vBaidu, 128, 8, 0, 0, [.chat],
             ["ernie-lite"], "免费轻量"),
        spec("ERNIE-Speed-128K", vBaidu, 128, 8, 0, 0, [.chat, .longContext],
             ["ernie-speed-128k"], "免费长上下文"),
        spec("ERNIE-Character-8K", vBaidu, 8, 8, 0, 0, [.chat],
             ["ernie-character"], "角色扮演；免费"),
        spec("bge-large-zh", vBaidu, 0, 0, 0.07, 0, [.embedding],
             ["bge-large-zh-1.5"], "中文向量（窗口 512 token）；折算价 ¥0.5/1M")
    ]

    // ========================================================================
    // MARK: - xAI（Grok）
    // ========================================================================

    private static let xai: [ModelSpec] = [
        spec("grok-4", vXAI, 256, 256, 3, 15, [.chat, .vision, .tools, .thinking],
             ["grok4"], "256K 上下文；带视觉"),
        spec("grok-4-fast", vXAI, 2000, 64, 0.2, 0.5, [.chat, .tools, .thinking],
        spec("grok-4.1-fast", vXAI, 0, 0, 0, 0, [.chat, .vision, .tools, .thinking],
             ["grok-4.1-fast"], "2026 在售；价格与上下文以官网为准（4-fast 为 2M 上下文、$0.2/$0.5）"),
             ["grok4-fast"], "2M 上下文；统一推理档"),
        spec("grok-3", vXAI, 128, 32, 3, 15, [.chat, .tools, .thinking],
             ["grok3"], "推理可关"),
        spec("grok-3-mini", vXAI, 128, 32, 0.3, 0.5, [.chat, .thinking],
             ["grok3-mini"], "轻量推理"),
        spec("grok-2-vision", vXAI, 32, 8, 2, 10, [.vision, .chat],
             ["grok-2-vision-1212"], "视觉版"),
        spec("grok-2-image", vXAI, 0, 0, 0, 0, [.image],
             ["grok-image"], "绘图；按张 $0.07"),
        spec("grok-beta", vXAI, 32, 8, 2, 10, [.chat],
             ["grok-2", "grok-2-1212"], "旧 grok-2 文本版")
    ]

    // ========================================================================
    // MARK: - Meta（Llama 开源权重）
    // ========================================================================

    private static let meta: [ModelSpec] = [
        spec("llama-4-behemoth", vMeta, 0, 0, 0, 0, [.chat, .vision, .tools, .longContext],
             ["llama-4-behemoth-ultra", "meta-llama/llama-4-behemoth"], "开源权重预览（2T 总参 MoE）；未全面开放 API；托管平台常有免费档，价格以平台为准"),
        spec("llama-4-scout", vMeta, 10000, 64, 0, 0, [.chat, .vision, .tools, .longContext],
             ["llama-4-scout-17b-16e-instruct", "meta-llama/llama-4-scout"], "开源 MoE；官方称 10M 上下文，托管价格以平台为准"),
        spec("llama-4-maverick", vMeta, 1000, 64, 0, 0, [.chat, .vision, .tools, .longContext],
             ["llama-4-maverick-17b-128e-instruct"], "开源 1M 上下文"),
        spec("llama-3.3-70b-instruct", vMeta, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.3-70b-versatile", "meta-llama/llama-3.3-70b-instruct-turbo"], "开源 70B；Groq/Together 托管同名"),
        spec("llama-3.1-405b-instruct", vMeta, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.1-405b", "meta-llama/llama-3.1-405b-instruct-turbo"], "开源 405B"),
        spec("llama-3.1-70b-instruct", vMeta, 128, 8, 0, 0, [.chat, .tools],
             ["llama31-70b", "llama-3.1-70b-versatile"], "开源 70B"),
        spec("llama-3.1-8b-instruct", vMeta, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.1-8b-instant", "llama3.1-8b", "meta-llama/llama-3.1-8b-instruct-turbo"], "开源 8B；Groq 名 llama-3.1-8b-instant"),
        spec("llama-3.2-11b-vision-instruct", vMeta, 128, 8, 0, 0, [.vision, .chat],
             ["llama-3.2-vision-11b"], "开源视觉 11B"),
        spec("llama-3.2-90b-vision-instruct", vMeta, 128, 8, 0, 0, [.vision, .chat],
             ["llama-3.2-vision-90b"], "开源视觉 90B"),
        spec("llama-3.2-1b-instruct", vMeta, 128, 8, 0, 0, [.chat],
             ["llama-3.2-1b"], "开源 1B"),
        spec("llama-3.2-3b-instruct", vMeta, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.2-3b"], "开源 3B")
    ]

    // ========================================================================
    // MARK: - Mistral
    // ========================================================================

    private static let mistral: [ModelSpec] = [
        spec("mistral-large-latest", vMistral, 128, 8, 2, 6, [.chat, .tools],
             ["mistral-large"], "Large 2；输出上限以官方为准"),
        spec("mistral-medium-latest", vMistral, 128, 8, 0.4, 2, [.chat, .tools],
             ["mistral-medium"], "Medium 3；长上下文与文档"),
        spec("mistral-small-latest", vMistral, 128, 8, 0.1, 0.3, [.chat, .tools],
             ["mistral-small"], "Small 3"),
        spec("mistral-nemo", vMistral, 128, 8, 0.15, 0.15, [.chat, .tools],
             ["open-mistral-nemo"], "12B 开源 Apache"),
        spec("magistral-medium-latest", vMistral, 128, 8, 2, 5, [.chat, .thinking],
             ["magistral-medium"], "2025-06 推理模型"),
        spec("magistral-small-latest", vMistral, 128, 8, 0.5, 1.5, [.chat, .thinking],
             ["magistral-small"], "开源推理"),
        spec("codestral-latest", vMistral, 256, 8, 0.3, 0.9, [.chat, .tools],
             ["codestral"], "代码补全；256K"),
        spec("devstral-medium-latest", vMistral, 128, 8, 0.4, 2, [.chat, .tools],
             ["devstral-medium"], "SWE 代理编码"),
        spec("devstral-small-latest", vMistral, 128, 8, 0.1, 0.3, [.chat, .tools],
             ["devstral-small"], "轻量编码"),
        spec("pixtral-large-latest", vMistral, 128, 8, 2, 6, [.vision, .chat],
             ["pixtral-large"], "视觉 124B"),
        spec("pixtral-12b-2409", vMistral, 128, 8, 0.15, 0.15, [.vision, .chat],
             ["pixtral-12b"], "开源视觉 12B"),
        spec("mistral-embed", vMistral, 8, 0, 0.1, 0, [.embedding],
             ["mistral-embed-latest"], "1024 维向量"),
        spec("mistral-ocr-latest", vMistral, 0, 0, 0, 0, [.vision],
             ["mistral-ocr"], "OCR 文档理解；$1/1K 页")
    ]

    // ========================================================================
    // MARK: - Cohere
    // ========================================================================

    private static let cohere: [ModelSpec] = [
        spec("command-r-plus", vCohere, 128, 4, 2.5, 10, [.chat, .tools],
             ["command-r-plus-08-2024"], "RAG 优化"),
        spec("command-r", vCohere, 128, 4, 0.15, 0.6, [.chat, .tools],
             ["command-r-08-2024"], ""),
        spec("command-a", vCohere, 256, 4, 2.5, 10, [.chat, .tools],
             ["command-a-03-2025"], "2025-03；256K"),
        spec("command", vCohere, 4, 4, 1, 2, [.chat],
             ["command-nightly"], "旧款；价以官方为准"),
        spec("command-light", vCohere, 4, 4, 0.5, 1.5, [.chat],
             ["command-light-nightly"], "旧款轻量；价以官方为准"),
        spec("embed-v4.0", vCohere, 128, 0, 0.12, 0, [.embedding],
             ["embed-v4"], "多语向量"),
        spec("embed-english-v3.0", vCohere, 512, 0, 0.1, 0, [.embedding],
             ["embed-english-v3"], "1024 维"),
        spec("embed-multilingual-v3.0", vCohere, 512, 0, 0.1, 0, [.embedding],
             ["embed-multilingual-v3"], "100+ 语言"),
        spec("rerank-v3.5", vCohere, 0, 0, 2, 0, [.rerank],
             ["rerank-v3"], "重排；$2/1K 次搜索")
    ]

    // ========================================================================
    // MARK: - 硅基流动（SiliconCloud）
    // ========================================================================

    private static let siliconFlow: [ModelSpec] = [
        spec("Qwen/Qwen2.5-7B-Instruct", vSiliconFlow, 32, 4, 0, 0, [.chat, .tools],
             ["qwen2.5-7b-instruct"], "免费额度"),
        spec("Qwen/Qwen2.5-72B-Instruct", vSiliconFlow, 32, 8, 0.56, 1.67, [.chat, .tools],
             ["qwen2.5-72b"], "折算价 ¥4/¥12"),
        spec("Qwen/Qwen3-32B", vSiliconFlow, 32, 16, 0.14, 0.56, [.chat, .tools, .thinking],
             ["qwen3-32b"], "折算价 ¥1/¥4"),
        spec("Qwen/Qwen3-235B-A22B", vSiliconFlow, 128, 32, 0, 0, [.chat, .tools, .thinking],
             ["qwen3-235b-a22b"], "开源 MoE；价以官方为准"),
        spec("Qwen/Qwen2.5-VL-72B-Instruct", vSiliconFlow, 128, 8, 0, 0, [.vision, .chat],
             ["qwen2.5-vl-72b"], "开源视觉；价以官方为准"),
        spec("deepseek-ai/DeepSeek-R1", vSiliconFlow, 128, 64, 0.14, 0.56, [.chat, .thinking],
             ["deepseek-r1", "deepseek/deepseek-r1"], "折算价 ¥1/¥4"),
        spec("deepseek-ai/DeepSeek-V3", vSiliconFlow, 128, 8, 0.14, 0.28, [.chat, .tools],
             ["deepseek-v3"], "折算价 ¥1/¥2"),
        spec("deepseek-ai/DeepSeek-R1-Distill-Qwen-32B", vSiliconFlow, 64, 16, 0, 0, [.chat, .thinking],
             ["deepseek-r1-distill-qwen-32b"], "免费额度"),
        spec("Pro/Qwen/Qwen2.5-VL-7B-Instruct", vSiliconFlow, 32, 4, 0, 0, [.vision, .chat],
             ["qwen2.5-vl-7b"], "免费额度"),
        spec("internlm/internlm2_5-7b-chat", vSiliconFlow, 32, 8, 0, 0, [.chat],
             ["internlm2.5-7b-chat"], "免费额度"),
        spec("THUDM/GLM-4-9B-0414", vSiliconFlow, 128, 8, 0, 0, [.chat, .tools],
             ["glm-4-9b-0414"], "免费额度"),
        spec("THUDM/GLM-Z1-32B-0414", vSiliconFlow, 32, 16, 0, 0, [.chat, .thinking],
             ["glm-z1-32b"], "免费推理额度"),
        spec("meta-llama/Meta-Llama-3.1-70B-Instruct", vSiliconFlow, 128, 8, 0.56, 1.67, [.chat, .tools],
             ["llama-3.1-70b"], "折算价"),
        spec("meta-llama/Meta-Llama-3.1-8B-Instruct", vSiliconFlow, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.1-8b"], "免费额度"),
        spec("BAAI/bge-m3", vSiliconFlow, 8, 0, 0, 0, [.embedding],
             ["bge_m3", "bge-m3-local"], "免费向量"),
        spec("BAAI/bge-large-zh-v1.5", vSiliconFlow, 0, 0, 0, 0, [.embedding],
             ["bge-large-zh"], "免费中文向量（窗口 512 token）"),
        spec("netease-youdao/bce-embedding-base_v1", vSiliconFlow, 0, 0, 0, 0, [.embedding],
             ["bce-embedding-base"], "免费向量"),
        spec("FunAudioLLM/SenseVoiceSmall", vSiliconFlow, 0, 0, 0, 0, [.audio],
             ["sensevoicesmall"], "免费语音识别"),
        spec("InstantX/FLUX.1-schnell", vSiliconFlow, 0, 0, 0, 0, [.image],
             ["flux.1-schnell", "flux-schnell"], "绘图；按张约 ¥0.008"),
        spec("black-forest-labs/FLUX.1-dev", vSiliconFlow, 0, 0, 0, 0, [.image],
             ["flux.1-dev", "flux-dev"], "绘图；按张约 ¥0.025")
    ]

    // ========================================================================
    // MARK: - Groq（托管上游开源模型，用同一规范名 + 托管别名）
    // ========================================================================

    private static let groq: [ModelSpec] = [
        spec("llama-3.3-70b-versatile", vGroq, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.3-70b", "meta-llama/llama-3.3-70b-instruct"], "托管上游 llama-3.3-70b；免费额度"),
        spec("llama-3.1-8b-instant", vGroq, 128, 8, 0, 0, [.chat, .tools],
             ["llama3.1-8b-instant", "llama-3.1-8b"], "托管上游 llama-3.1-8b；免费额度"),
        spec("deepseek-r1-distill-llama-70b", vGroq, 128, 8, 0, 0, [.chat, .thinking],
             ["deepseek-r1-llama-70b"], "托管 R1 蒸馏版；免费额度"),
        spec("qwen-qwq-32b", vGroq, 32, 32, 0, 0, [.chat, .thinking],
             ["qwq-32b", "qwen/qwq-32b"], "托管上游 qwq-32b"),
        spec("gpt-oss-120b", vGroq, 128, 0, 0, 0, [.chat, .tools, .thinking],
             ["openai/gpt-oss-120b"], "OpenAI 开源权重（Apache 2.0）；Groq 托管，输出上限以官方为准"),
        spec("gpt-oss-20b", vGroq, 128, 0, 0, 0, [.chat, .tools],
             ["openai/gpt-oss-20b"], "开源轻量；免费额度")
    ]

    // ========================================================================
    // MARK: - Together AI（托管开源权重）
    // ========================================================================

    private static let together: [ModelSpec] = [
        spec("llama-3.3-70b-instruct", vTogether, 128, 8, 0.88, 0.88, [.chat, .tools],
             ["meta-llama/llama-3.3-70b-instruct-turbo", "llama-3.3-70b-versatile"], "托管开源权重；按量计费"),
        spec("llama-3.1-405b-instruct", vTogether, 128, 8, 3.5, 3.5, [.chat, .tools],
             ["meta-llama/llama-3.1-405b-instruct-turbo", "llama-3.1-405b"], "托管 405B；价以官方为准"),
        spec("deepseek-r1", vTogether, 128, 64, 3, 3, [.chat, .thinking],
             ["deepseek-ai/DeepSeek-R1"], "托管 R1；价以官方为准"),
        spec("qwen3-235b-a22b", vTogether, 128, 32, 0, 0, [.chat, .tools, .thinking],
             ["Qwen/Qwen3-235B-A22B-Instruct-2507"], "托管开源 MoE；价以官方为准")
    ]

    // ========================================================================
    // MARK: - Novita AI
    // ========================================================================

    private static let novita: [ModelSpec] = [
        spec("deepseek-r1", vNovita, 128, 64, 0, 0, [.chat, .thinking],
             ["deepseek/deepseek-r1"], "托管 DeepSeek-R1；价以官方为准"),
        spec("qwen3-235b-a22b", vNovita, 128, 32, 0, 0, [.chat, .tools, .thinking],
             ["qwen/qwen3-235b-a22b-instruct"], "托管 Qwen3 MoE；价以官方为准")
    ]

    // ========================================================================
    // MARK: - Amazon Nova
    // ========================================================================

    private static let amazon: [ModelSpec] = [
        spec("amazon-nova-pro", vAmazon, 300, 5, 0.8, 3.2, [.chat, .vision, .tools, .video, .longContext],
             ["nova-pro"], "300K 上下文；支持视频输入；输出上限以官方为准"),
        spec("amazon-nova-lite", vAmazon, 300, 5, 0.06, 0.24, [.chat, .vision, .tools, .video],
             ["nova-lite"], "300K 上下文多模态"),
        spec("amazon-nova-micro", vAmazon, 128, 5, 0.035, 0.14, [.chat, .tools],
             ["nova-micro"], "128K 纯文本")
    ]

    // ========================================================================
    // MARK: - Ollama 本机（开源，价格 0 = 免费）
    // ========================================================================

    private static let ollama: [ModelSpec] = [
        spec("deepseek-r1:7b", vOllama, 128, 8, 0, 0, [.chat, .thinking],
             ["deepseek-r1", "deepseek-r1-distill-qwen-7b"], "本地 7B 蒸馏；免费"),
        spec("deepseek-r1:14b", vOllama, 128, 8, 0, 0, [.chat, .thinking],
             ["deepseek-r1-distill-qwen-14b"], "本地 14B；免费"),
        spec("deepseek-r1:32b", vOllama, 128, 8, 0, 0, [.chat, .thinking],
             ["deepseek-r1-distill-qwen-32b"], "本地 32B；免费"),
        spec("deepseek-r1:70b", vOllama, 128, 8, 0, 0, [.chat, .thinking],
             ["deepseek-r1-distill-llama-70b", "deepseek-r1-70b"], "本地 70B 蒸馏；免费"),
        spec("llama3.1:8b", vOllama, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.1-8b", "llama31-8b"], "本地 8B；免费"),
        spec("llama3.1:70b", vOllama, 128, 8, 0, 0, [.chat, .tools],
             ["llama-3.1-70b", "llama31-70b"], "本地 70B；免费"),
        spec("llama3.2-vision", vOllama, 128, 8, 0, 0, [.vision, .chat],
             ["llama3.2-vision-11b"], "本地视觉 11B；免费"),
        spec("qwen2.5:7b", vOllama, 32, 4, 0, 0, [.chat, .tools],
             ["qwen2.5-7b"], "本地 7B；YaRN 可扩 128K；免费"),
        spec("qwen2.5:14b", vOllama, 32, 4, 0, 0, [.chat, .tools],
             ["qwen2.5-14b"], "本地 14B；免费"),
        spec("qwen2.5:32b", vOllama, 32, 8, 0, 0, [.chat, .tools],
             ["qwen2.5-32b"], "本地 32B；免费"),
        spec("qwen2.5:72b", vOllama, 32, 8, 0, 0, [.chat, .tools],
             ["qwen2.5-72b"], "本地 72B；免费"),
        spec("qwen2.5-coder:7b", vOllama, 32, 8, 0, 0, [.chat, .tools],
             ["qwen2.5-coder"], "本地代码 7B；免费"),
        spec("qwen3:8b", vOllama, 32, 8, 0, 0, [.chat, .tools, .thinking],
             ["qwen3-8b"], "本地 8B；混合推理；免费"),
        spec("qwen3:32b", vOllama, 32, 32, 0, 0, [.chat, .tools, .thinking],
             ["qwen3-32b-local"], "本地 32B；混合推理；免费"),
        spec("qwq:32b", vOllama, 32, 32, 0, 0, [.chat, .thinking],
             ["qwq-32b", "qwq-32b-preview"], "本地推理 32B；免费"),
        spec("gemma3:27b", vOllama, 128, 8, 0, 0, [.chat, .vision, .tools],
             ["gemma-3-27b"], "本地 27B 多模态；免费"),
        spec("gemma3:12b", vOllama, 128, 8, 0, 0, [.chat, .vision],
             ["gemma-3-12b"], "本地 12B；免费"),
        spec("gemma3:4b", vOllama, 128, 8, 0, 0, [.chat, .vision],
             ["gemma-3-4b"], "本地 4B；免费"),
        spec("gemma2:9b", vOllama, 8, 8, 0, 0, [.chat, .tools],
             ["gemma-2-9b"], "本地 9B；免费"),
        spec("phi-4", vOllama, 16, 8, 0, 0, [.chat, .tools],
             ["phi4"], "本地 14B；免费"),
        spec("mistral:7b", vOllama, 32, 8, 0, 0, [.chat],
             ["mistral-7b", "mistralv0.2"], "本地 7B；免费"),
        spec("codellama:13b", vOllama, 16, 8, 0, 0, [.chat, .tools],
             ["codellama"], "本地代码 13B；免费"),
        spec("nomic-embed-text", vOllama, 2, 0, 0, 0, [.embedding],
             ["nomicembedtext"], "本地向量；免费"),
        spec("bge-m3", vOllama, 8, 0, 0, 0, [.embedding],
             ["bge_m3"], "本地多语向量；免费"),
        spec("marco-o1", vOllama, 32, 8, 0, 0, [.chat, .thinking],
             [], "中文推理蒸馏；免费")
    ]
    // ========================================================================
    // MARK: - 公开 API
    // ========================================================================

    /// 内置全量库（官网核实版本优先，后接片段补充条目）
    static let all: [ModelSpec] =
        anthropic + google + deepSeek + zhipu + qwen + doubao + hunyuan
        + moonshot + miniMax + stepFun + lingyi + baichuan + spark + baidu
        + xai + meta + mistral + cohere + siliconFlow + groq + together + novita
        + amazon + ollama
        + openAI + china + openSource + usEu

    /// 按厂商名过滤（spec.vendor）。先精确（忽略大小写）再包含匹配；空字符串返回全量。
    static func specs(vendor: String) -> [ModelSpec] {
        let v = vendor.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return all }
        let lower = v.lowercased()
        let exact = all.filter { $0.vendor.lowercased() == lower }
        if !exact.isEmpty { return exact }
        return all.filter { $0.vendor.lowercased().contains(lower) }
    }

    /// 查找模型：规范名精确 → 别名精确 → 包含/前缀模糊（含 vendorHint 同厂商优先）
    static func lookup(model: String, vendorHint: String? = nil) -> ModelSpec? {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let hint = vendorHint ?? ""
        let key = normalizedKey(raw)
        guard !key.isEmpty else { return nil }

        if let indices = canonicalIndex[key], let hit = pick(indices, hint: hint) {
            return hit
        }
        if let indices = aliasIndex[key], let hit = pick(indices, hint: hint) {
            return hit
        }
        // 模糊匹配：短名不做模糊，避免误伤
        guard key.count >= 3 else { return nil }
        var hits: [Int] = []
        for (i, ck) in keyCache.enumerated() {
            guard ck.count >= 3 else { continue }
            if ck.contains(key) || key.contains(ck) { hits.append(i) }
        }
        if hits.isEmpty { return nil }
        if !hint.isEmpty, let hit = hits.first(where: { vendorMatches(all[$0].vendor, hint: hint) }) {
            return all[hit]
        }
        let shortest = hits.min { keyCache[$0].count < keyCache[$1].count }
        return shortest.map { all[$0] }
    }

    /// 建议倍率：one-api 语义下 rate 1 ≈ $2 / 1M tokens。
    /// 免费或未标价模型返回 0.01（占位，不影响实际计费）。
    static func autoRate(_ spec: ModelSpec, completionRatio: Double = 1.33) -> Double {
        if spec.inputPrice <= 0 && spec.outputPrice <= 0 { return 0.01 }
        let value = (spec.inputPrice + spec.outputPrice * completionRatio) / 4
        return max(0.01, value)
    }
}
