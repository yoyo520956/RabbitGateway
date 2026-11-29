# 兔子网关 RabbitGateway

**iPhone 上的本地 AI 网关** —— 把多个大模型渠道聚合到一处，无服务器、无登录、数据只存在本机。

本项目是 GitHub 上使用人数最多的 AI 网关 [songquanpeng/one-api](https://github.com/songquanpeng/one-api)（MIT）功能的 iPhone 本地移植：one-api 的「渠道 / 令牌 / 模型倍率 / 分组倍率 / 日志 / 额度 / 兑换码 / 失败重试 / 负载均衡」等管理能力全部 1:1 保留；「用户注册登录、多机部署、对外中继服务」等服务器侧能力按「本地、无登录」约束移除，由「本地单账户 + 调试页」替代。

## 功能映射（one-api → RabbitGateway）

| one-api 功能 | RabbitGateway（iPhone 本地版） |
| --- | --- |
| 渠道管理（30+ 厂商、批量创建） | 渠道页：20+ 厂商预设、Base URL、多密钥轮转、优先级 / 权重、倍率、自动禁用、测试、拖拽排序 |
| 负载均衡（多渠道 + 优先级） | 引擎按模型筛选渠道 → 优先级升序 → 同优先级 weight 加权随机 |
| 失败自动重试 | 同渠道换 Key → 换渠道 → 指数退避 0.5s→1s→2s（封顶 4s）→ **默认无限重试**：任一渠道恢复可用就立刻继续，只有手动停止才会停下 |
| 失败自动重试（故障转移） | 401/403 换 Key → 429/5xx/超时换渠道 + 冷却 → 流式尚未输出前可换渠道重试；已开始输出则保留已收到的内容 |
| stream 模式（打字机） | 调试页 SSE 流式渲染（OpenAI / Anthropic / Gemini 三种协议适配） |
| 令牌管理（额度 / 过期 / 模型限制 / 分组） | 令牌页（本地令牌表，无需登录） |
| 模型倍率 / 模型映射 | 模型页：倍率表、from→to 映射；内置 700+ 模型目录（含公开价格，本地模型标注「本地/自托管，无 API 费用」） |
| 分组 / 分组倍率 | 渠道分组 + 组倍率 |
| 额度计算：分组倍率 × 模型倍率 × (提示 + 补全 × 补全倍率) | `DataStore.consumeQuota` 同公式实现，1 美元 = 500,000 额度；另支持 new-api 表达式计费与缓存折扣 |
| 查看额度明细 | 额度页：本地账户流水（消耗 / 兑换 / 初始） |
| 兑换码管理（批量生成 / 导出 / 兑换） | 额度页：生成、分享文本、兑换入账 |
| 日志查看（按渠道 / 令牌 / 模型 / 时间筛选） | 日志页：JSONL 本地存储、筛选、详情 |
| 渠道测试 | 渠道测试走完整链路（计费 + 日志计入） |
| 以美元显示额度 / 主题切换 | 设置页 |
| 公告 / 初始额度 / 报警推送 | 设置页公告、初始额度、本地通知 + 报警 Webhook |

iPhone 本地版新增、原版没有的能力：灵动岛 / 锁屏实时活动、桌面小组件、桌面悬浮球、Siri 与快捷指令（问兔子网关 / 网关状态 / 开关全部渠道 / 测试全部渠道 / 复制最近日志）、WebDAV 每日自动备份与恢复、提示词库、健康巡检、中英双语、音效与触觉反馈、本机语音听写、深链接入（`rabbitgateway://`）。

不移植（本地版无对应场景）：用户注册与多种登录方式、多机部署、对外 API 端点与系统访问令牌、Turnstile 校验、绘图代理等。

## 页面结构（9 个功能页）

| 页面 | 对应 one-api 功能 |
| --- | --- |
| 仪表盘 | 首页数据统计：余额 / 渠道 / 令牌 / 模型 / 今日调用 / 近 7 日曲线 / 最近日志 / 快捷入口 |
| 渠道 | 渠道管理：厂商预设、Base URL、多密钥轮转、优先级权重、倍率、自动禁用、测试、增删改查；空状态提供「一键预设」（DeepSeek / 硅基流动 / 智谱 glm-4-flash / Groq / 本机 Ollama，创建后只需粘贴 Key）；「批量导入」每行一条（名称、API Key、Base URL、模型1,模型2）一次建多个渠道 |
| 渠道编辑器 | 新增 / 编辑渠道、从上游拉取模型、发送模型测试请求 |
| 令牌 | 令牌管理：额度、已用、有效期、允许 / 禁止模型、分组、复制 key、启停 |
| 日志 | 日志查看：关键字 / 渠道 / 模型 / 时间 / 仅失败筛选，分页，详情，清空 |
| 额度 | 查看额度明细 + 兑换码管理：批量生成、分享、兑换入账 |
| 模型 | 模型总览（聚合各渠道）、模型倍率表、模型映射 from→to、内置模型目录 |
| 调试 | 模型 / 渠道 / 分组 / 令牌选择，流式打字机，引擎自动负载均衡、重试、计费、记账；可从提示词库插入 |
| 设置 | 系统设置：外观、音效与触觉、灵动岛、网关参数、稳定性、计费方式、渠道亲和、敏感词、语言、分组倍率管理、提示词库、备份与恢复、自动备份、健康巡检、数据导出 / 重置、关于 |

> 桌面小组件的界面代码（Provider + 各尺寸视图）已完整写在 `RabbitGateway/Sources/Widget/`，与主 App 同 target；如后续改为独立 Widget Extension，把这两个文件搬过去并加 `@main struct GatewayWidgets: WidgetBundle` 即可，数据仍走同一个 UserDefaults key。

## 签名与权限

本 App **不使用任何需要付费账号的 entitlement**（无推送 / 无 App Groups / 无 iCloud / 无后台模式）：渠道失败提醒用本地通知，配置导入导出走系统文件选择器，背景图视频走系统相册单张授权。免费个人证书即可完成签名——完整流程（含 Bundle ID 冲突、.p12 证书导入失败、免费账号 7 天续期）见 [签名与权限指南.md](签名与权限指南.md)。

Info.plist 声明的系统权限都按需申请、不牵涉任何付费能力：

| Key | 用途 |
| --- | --- |
| `NSMicrophoneUsageDescription` | 听写（本机语音识别，仅主动开启时用） |
| `NSSpeechRecognitionUsageDescription` | 同上 |
| `NSLocalNetworkUsageDescription` | 作为客户端访问你自己的局域网服务（Ollama / LM Studio / vLLM） |
| `NSSupportsLiveActivities` | 灵动岛 / 锁屏实时活动（布尔键，不需要 entitlement） |
| `NSUserActivityTypes` | 深链路由（`rabbitgateway.ask`） |

## 构建

1. 用 Xcode 16+ 打开 `RabbitGateway.xcodeproj`（部署目标 iOS 17.0，iPhone / iPad）。
2. 选择 Signing & Capabilities 里的开发团队（个人免费账号即可）。
3. 在真机或模拟器上运行。访问本机 Ollama 或局域网部署时，系统会弹一次本地网络授权，允许即可。

> 工程文件由脚本生成，新增 / 删除 Swift 文件后执行一次：
>
> ```bash
> node tools/make-pbxproj.mjs      # 重新生成 project.pbxproj（扫描 Sources 全树）
> node tools/validate-pbxproj.mjs  # 校验（ID 唯一、引用完整、括号配平、文件未遗漏）
> node tools/check-syntax.mjs      # 全部 Swift 源文件的括号 / 字符串 / 关键字检查
> node tools/check-catalog.mjs     # 内置模型目录去重与规范名校验
> node tools/make-icon.mjs         # 重新生成 App 图标
> node tools/make-zip.mjs          # 打包到交付目录
> ```
>
> `validate-pbxproj.mjs` 还会检查三类「Xcode 打不开工程」的典型结构错误：
>
> | 错误 | 症状 | 规则 |
> | --- | --- | --- |
> | `PBXGroup.children` 引用了 `PBXBuildFile` | `-[PBXBuildFile group]: unrecognized selector` | 组的 children 只能是文件引用 / 子组 |
> | `XCBuildConfiguration` 缺 `isa` | `missing required key 'isa'` | 每个对象都必须有 isa |
> | `XCBuildConfiguration` 没写成 `buildSettings = { … }` + `name =` | Xcode 走 legacy 解析路径，`PBXBuildStyle.m` 断言崩溃 | 配置必须是嵌套字典且带 name |
>
> 另外，构建阶段的 `files` 必须引用 `PBXBuildFile`（不能是 `PBXFileReference`），
> 校验脚本也会一并检查。

## 云端编译打包（GitHub Actions）

没有 Mac、或者只想在手机上出包时，用仓库内置的 GitHub Actions 工作流
`.github/workflows/ios-build.yml` 在 GitHub 的 macOS 托管机上编译：

| 步骤 | 发生什么 |
| --- | --- |
| `checks` job（Ubuntu，秒级） | 跑 `validate-pbxproj` / `check-syntax` / `check-catalog`，工程有问题先在这一步拦住 |
| `build-ios` job（macOS runner + Xcode 16） | `xcodebuild -destination 'generic/platform=iOS'` 编译 Release 真机包 → 打成 `RabbitGateway-unsigned.ipa` → 上传为 Actions 产物 |
| 可选签名 | 仓库里配置 `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_PRIVATE_KEY` / `DEVELOPMENT_TEAM` 四个 Secret 后，同一个工作流会额外用你的开发者证书导出一份**已签名** IPA |
| 打 `v*` 标签 | 自动创建 GitHub Release 并挂上 IPA |

触发方式：推到 `main` / `master`、提 PR、手动点 “Run workflow”，或打 `v1.0.0` 这类标签。
产物下载：仓库 **Actions** 页 → 对应运行记录 → **Artifacts** → `RabbitGateway-unsigned-ipa`。

> **unsigned IPA 是未签名的**（GitHub 托管机拿不到你的 Apple 证书）。装到 iPhone 上需要用
> Sideloadly / AltStore / 爱思助手「自签名」等工具用自己的 Apple ID 重签一次，
> 流程与免费证书限制见 [签名与权限指南.md](签名与权限指南.md)。

### 命令行里一键发布 / 查状态

手机、树莓派、任何能跑 Node 18+ 且能联网的机器都能用，不依赖本机装 git：

```bash
# 1) 发布：建仓 + 推送全部源码（触发 Actions）
GITHUB_TOKEN=ghp_xxx node tools/publish-github.mjs --repo RabbitGateway --visibility private

# 2) 看最近的构建记录
GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway runs

# 3) 等这一次构建跑完
GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway watch

# 4) 把 IPA 产物下载并解压到本地目录
GITHUB_TOKEN=ghp_xxx node tools/fetch-build.mjs --repo RabbitGateway artifact --name RabbitGateway-unsigned-ipa --out ./out
```

令牌只需 `repo` 权限（fine-grained PAT 或 classic PAT 均可）；用完可在 GitHub
**Settings → Developer settings → Personal access tokens** 里一键吊销。

## 代码结构

```
RabbitGateway/
├── RabbitGateway.xcodeproj/     # 脚本生成的 Xcode 工程
├── RabbitGateway/
│   ├── App/                    # 入口、标签容器、运行时长计时器
│   ├── Data/                   # 数据模型、本地 JSON 仓库、WebDAV 客户端、自动备份、模型目录
│   ├── Design/                 # 设计系统、主题、玻璃卡片、音效与触觉、本地化（中 / 英）
│   ├── Engine/                 # 网关引擎：负载均衡、重试、三种上游协议、计费、日志
│   ├── Intents/                # Siri 快捷指令与深链
│   ├── Live/                   # 灵动岛 / 锁屏实时活动
│   ├── Widget/                 # 桌面小组件与快照
│   └── UI/                     # 仪表盘 / 渠道 / 令牌 / 日志 / 额度 / 模型 / 调试 / 设置 / 健康巡检 / 提示词库
└── tools/                      # 零依赖工具链（图标、pbxproj、校验、打包）
```

## 设计语言

与 App 图标完全同源：深空底色（#0B1020→#131A3A）+ 紫→蓝→青品牌渐变（#6D5BF6→#3B82F6→#22D3EE）+ 液态玻璃卡片（半透明材质、渐变描边、高光）+ 圆角字体；打开「减弱动态效果」后极光背景自动静止。

## 致谢与许可

功能设计参考 one-api（MIT License © songquanpeng）。按 one-api 的 MIT 附加要求，衍生作品需保留署名及项目链接——即本节。其余代码同 MIT 精神发布。