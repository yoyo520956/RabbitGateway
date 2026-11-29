import SwiftUI

// ============================================================================
// 画中画模式：可拖动悬浮球（折叠）+ 实时状态小面板（展开）
// 折叠态：状态圆点 + 失败数徽标（失败 > 0 时出现）
// 展开态：今日请求 / 失败次数 / 冷却中渠道 / 今日消耗，1 秒级实时刷新
// 交互：点按展开收起，拖拽移动并吸附回可视区域，原生触觉反馈。
// ============================================================================

struct FloatingOverlay: View {
    @Environment(DataStore.self) private var store

    @State private var expanded = false
    @State private var dragOffset: CGSize = .zero
    @GestureState private var isDragging = false

    /// 每秒重算的实时统计
    private struct Snapshot {
        var calls = 0
        var failures = 0
        var cooling = 0
        var quota = 0.0
        var contextTokens = 0   // 最近一次请求实际占用的上下文长度（提示 token）

        static func now(store: DataStore, date: Date) -> Snapshot {
            var s = Snapshot()
            let startOfToday = Calendar.current.startOfDay(for: date)
            for entry in store.logStore.entries where entry.date >= startOfToday {
                s.calls += 1
                if entry.status >= 400 { s.failures += 1 }
                s.quota += entry.quota
            }
            // 日志新的在前：取最近一条有 prompt token 的记录
            if let last = store.logStore.entries.first(where: { $0.promptTokens > 0 }) {
                s.contextTokens = last.promptTokens
            }
            s.cooling = store.data.channels.filter { ($0.cooldownUntil ?? .distantPast) > date }.count
            return s
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let home = CGPoint(x: proxy.size.width - 44, y: proxy.size.height - 148)
            ZStack(alignment: .topLeading) {
                if expanded {
                    panel
                } else {
                    bubble
                }
            }
            .position(
                x: clamped(home.x + dragOffset.width, half: proxy.size.width / 2 - 40),
                y: clamped(home.y + dragOffset.height, half: proxy.size.height / 2 - 60)
            )
            .animation(.spring(duration: 0.28, bounce: 0.4), value: expanded)
            .animation(.spring(duration: 0.28, bounce: 0.4), value: dragOffset)
            .gesture(
                DragGesture()
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { value in dragOffset = value.translation }
                    .onEnded { value in
                        SoundCenter.shared.tap()
                        dragOffset = CGSize(
                            width: clampValue(value.translation.width, half: proxy.size.width / 2 - 40),
                            height: clampValue(value.translation.height, half: proxy.size.height / 2 - 60)
                        )
                    }
            )
            .onTapGesture {
                expanded.toggle()
                SoundCenter.shared.send()
            }
            .accessibilityLabel("网关悬浮球")
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            .accessibilityHint("点按展开或收起，拖拽移动")
        }
    }

    private func clampValue(_ value: CGFloat, half: CGFloat) -> CGFloat {
        max(-half, min(half, value))
    }

    private func clamped(_ value: CGFloat, half: CGFloat) -> CGFloat {
        clampValue(value, half: half)
    }

    // MARK: - 折叠态：悬浮球

    private var bubble: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let snapshot = Snapshot.now(store: store, date: context.date)
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 1))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
                Image(systemName: snapshot.failures > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(snapshot.failures > 0 ? Theme.danger : Theme.success)
                if snapshot.failures > 0 {
                    Text("\(snapshot.failures)")
                        .font(Theme.display(.caption2, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.danger))
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 0.5))
                        .offset(x: 15, y: -15)
                }
            }
            .frame(width: 56, height: 56)
            .contentShape(Circle())
        }
    }

    // MARK: - 展开态：状态面板

    private var panel: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let snapshot = Snapshot.now(store: store, date: context.date)
            GlassCard(padding: Theme.Space.md, cornerRadius: Theme.Radius.control, tint: snapshot.failures > 0 ? Theme.danger : Theme.brandBlue) {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(snapshot.failures > 0 ? Theme.danger : Theme.success)
                        Text("网关悬浮球")
                            .font(Theme.display(.caption, weight: .semibold))
                        Spacer(minLength: 0)
                        Button {
                            expanded = false
                            SoundCenter.shared.tap()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    statRow(title: "今日请求", value: "\(snapshot.calls)", tint: Theme.brandBlue)
                    statRow(title: "失败次数", value: "\(snapshot.failures)", tint: snapshot.failures > 0 ? Theme.danger : Theme.success)
                    statRow(title: "上下文占用", value: snapshot.contextTokens > 0 ? Theme.formatTokenCount(snapshot.contextTokens) : "—", tint: Theme.brandCyan)
                    statRow(title: "冷却中渠道", value: "\(snapshot.cooling)", tint: Theme.warning)
                    statRow(title: "今日消耗", value: Theme.formatQuota(snapshot.quota, inUSD: store.data.settings.quotaInUSD), tint: Theme.brandPink)
                    statRow(title: "运行时长", value: UptimeClock.nowText(), tint: Theme.success)
                }
                .frame(width: 172)
            }
        }
    }

    private func statRow(title: String, value: String, tint: Color) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Circle()
                .fill(tint.opacity(0.18))
                .frame(width: 8, height: 8)
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            Spacer(minLength: Theme.Space.xs)
            Text(value)
                .font(Theme.display(.caption, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }
}

#Preview {
    ZStack {
        OceanBackground().ignoresSafeArea()
        FloatingOverlay()
            .environment(DataStore())
    }
}