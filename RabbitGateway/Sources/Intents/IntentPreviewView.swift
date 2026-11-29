import SwiftUI

// ============================================================================
// 快捷指令预览页（只读）
//   · 静态卡片列出每条 Intent 的标题、说明与「模拟结果」示例文案；
//   · 不执行任何 Intent、不触网、不读取真实配置，可在 App 里直接展示；
//   · 模拟结果一律标注「示例」，避免被误当成真实回复。
// ============================================================================

/// 一条 Intent 的预览文案（纯静态数据，方便随时增删）。
struct IntentPreviewCard: Identifiable, Hashable {
    var id: String { title }
    var symbol: String
    var tint: Color
    var title: String
    var subtitle: String
    var simulatedResult: String
}

/// 预览视图模型：@MainActor，只在本机内存里持有静态文案。
@MainActor
final class IntentPreviewModel: ObservableObject {
    let cards: [IntentPreviewCard] = [
        IntentPreviewCard(
            symbol: "bubble.left.and.bubble.right.fill", tint: .orange,
            title: "问兔子网关",
            subtitle: "用本机默认渠道模型提问，回答只保存在这台 iPhone。",
            simulatedResult: "示例结果：由第一个已启用渠道的默认模型生成的回答文本。"
        ),
        IntentPreviewCard(
            symbol: "heart.text.square", tint: .pink,
            title: "兔子网关状态",
            subtitle: "一句话汇报：渠道启用情况、令牌余量、今日请求数与运行时长。",
            simulatedResult: "示例结果：渠道已启用 3/8；令牌 2 个，总余量 $0.96；今日请求 12 次；本次运行 5 分 12 秒。"
        ),
        IntentPreviewCard(
            symbol: "switch.2", tint: .green,
            title: "开关全部渠道",
            subtitle: "一键启用或停用本机全部渠道，改完立即保存。",
            simulatedResult: "示例结果：已启用全部 8 个渠道。"
        ),
        IntentPreviewCard(
            symbol: "wind", tint: .blue,
            title: "测试全部渠道",
            subtitle: "并发 2 逐个试调所有已启用渠道，返回成功 / 失败清单。",
            simulatedResult: "示例结果：测试完成：成功 5 / 失败 1；失败：渠道A（上游返回 429：容量不足）。"
        ),
        IntentPreviewCard(
            symbol: "doc.on.doc", tint: .indigo,
            title: "复制最近日志",
            subtitle: "把最近一条请求日志摘要写进剪贴板，并返回同一段摘要。",
            simulatedResult: "示例结果：2026-11-29 13:30:48 · 渠道A · gpt-4o-mini · 状态 200 · 耗时 820 毫秒 · 512 tokens"
        )
    ]

    /// 深链预览：AppDeepLink 的路由清单（纯名称展示，不触网）。
    let deepLinkRoutes: [DeepLinkRoute] = DeepLinkRoute.allCases
}

/// 快捷指令预览页。
struct IntentPreviewView: View {
    @StateObject private var model = IntentPreviewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    sectionHeader(title: "快捷指令（Siri / 快捷指令 App）",
                                  footnote: "Siri 短语由系统按指令标题自动派生，例如「嘿 Siri，问兔子网关」。")
                    ForEach(model.cards) { card in
                        cardView(card)
                    }

                    sectionHeader(title: "深链路由",
                                  footnote: "形如 rabbitgateway://channels 或 rabbitgateway://ask?prompt=…")
                    routeGrid
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("快捷指令预览")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }

    // MARK: - 片段

    private func sectionHeader(title: String, footnote: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            Text(footnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private func cardView(_ card: IntentPreviewCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: card.symbol)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(card.tint.gradient, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(.headline)
                    Text(card.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("模拟结果（示例文案，不会真实执行）")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(card.simulatedResult)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: .rect(cornerRadius: 12))
        }
        .padding(16)
        .background(.background, in: .rect(cornerRadius: 20))
    }

    private var routeGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 96), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(model.deepLinkRoutes) { route in
                HStack(spacing: 6) {
                    Image(systemName: route.systemImageName)
                        .foregroundStyle(.tint)
                    Text(route.title)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: .rect(cornerRadius: 10))
            }
        }
    }
}

#Preview {
    IntentPreviewView()
}