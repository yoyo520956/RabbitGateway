import SwiftUI

// ============================================================================
// 设置页可嵌入的「音效与触感」预览 / 调节卡：
//  - 两个总开关：音效 / 触觉（SoundCenter.shared，UserDefaults 持久化，默认开）；
//  - 触觉强度：轻 / 中 / 重（只影响冲击类触觉）；
//  - 试听列表：逐条试听每个语义的音 + 触觉（绕过 300ms 节流，连着点也听得到），
//    另有一键「整套感受」按真实场景顺序顺播一遍。
// 嵌入方式（例如 SettingsView 的设置分组里）：
//     Section { FeedbackPreviewView() }
// 或放进 ScrollView + VStack 中，自带 GlassCard 内边距，无需再包一层。
// ============================================================================

/// 音效与触感的预览 / 调节视图（设置页嵌入用）
struct FeedbackPreviewView: View {

    var body: some View {
        // 直接读单例开关（@Observable）：调节即时生效，全 App 共享
        let soundOn = SoundCenter.shared.soundEnabled
        let hapticOn = SoundCenter.shared.hapticEnabled
        let strength = SoundCenter.shared.hapticStrength

        GlassCard(padding: Theme.Space.md) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "音效与触感", systemImage: "speaker.wave.2.fill", color: Theme.brandPink) {
                    StatusPill(text: summaryText(soundOn: soundOn, hapticOn: hapticOn, strength: strength), color: Theme.brandPink)
                }

                Text("轻点、发送、成败都会有一次轻微的声与触觉确认；两个通道可单独关闭，强度只影响冲击类触觉。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)

                // 总开关：音效 / 触觉
                toggleRow(
                    symbol: "speaker.wave.2.fill",
                    tint: Theme.brandPink,
                    title: "音效",
                    subtitle: "系统轻音（pop / click 家族），不打包任何音频文件",
                    isOn: soundOn
                ) { newValue in
                    SoundCenter.shared.soundEnabled = newValue
                }
                toggleRow(
                    symbol: "waveform.path.ecg",
                    tint: Theme.brandCyan,
                    title: "触觉",
                    subtitle: "轻点、选择、成败各有一次触觉确认",
                    isOn: hapticOn
                ) { newValue in
                    SoundCenter.shared.hapticEnabled = newValue
                }

                // 触觉强度：轻 / 中 / 重
                HStack(spacing: Theme.Space.sm) {
                    feedbackIcon(symbol: "speedometer", tint: Theme.brandMint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("触觉强度")
                            .font(Theme.display(.subheadline))
                        Text("冲击类触觉的力度（发送 / 拖拽 / 步进）")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Theme.Space.sm)
                    Picker("", selection: Binding(
                        get: { strength },
                        set: { SoundCenter.shared.hapticStrength = $0 }
                    )) {
                        ForEach(HapticStrength.allCases) { level in
                            Text(level.label).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 148)
                }

                Divider().opacity(0.35)

                // 试听列表
                HStack(spacing: Theme.Space.sm) {
                    Text("试听")
                        .font(Theme.display(.caption, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Theme.Space.xs)
                    Button {
                        playSequence()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("整套感受")
                                .font(Theme.display(.caption2, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.brandGradient))
                    }
                    .buttonStyle(.plain)
                }

                ForEach(FeedbackEvent.allCases) { event in
                    auditionRow(event)
                }

                Text("同一反馈 300 毫秒内只触发一次，流式逐字因此细而不吵；关掉音效只留触觉，反之亦然。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 片段

    /// 状态胶囊摘要：音效 / 触觉开关 + 强度
    private func summaryText(soundOn: Bool, hapticOn: Bool, strength: HapticStrength) -> String {
        let sound = soundOn ? "音效开" : "音效关"
        let haptic = hapticOn ? "触觉开" : "触觉关"
        return "\(sound) · \(haptic) · 强度 \(strength.label)"
    }

    /// 行首小图标（与 CheckRow 同一视觉语言）
    private func feedbackIcon(symbol: String, tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                .fill(tint.opacity(0.20))
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 28, height: 28)
    }

    /// 总开关行（音效 / 触觉）
    private func toggleRow(
        symbol: String,
        tint: Color,
        title: String,
        subtitle: String,
        isOn: Bool,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        HStack(spacing: Theme.Space.sm) {
            feedbackIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(.subheadline))
                Text(subtitle)
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.sm)
            Toggle("", isOn: Binding(
                get: { isOn },
                set: { onChange($0) }
            ))
            .labelsHidden()
            .tint(Theme.brandBlue)
        }
    }

    /// 试听行：整行可点，点一次 = 该语义的「音 + 触觉」完整来一遍
    private func auditionRow(_ event: FeedbackEvent) -> some View {
        Button {
            SoundCenter.shared.audition(event)
        } label: {
            HStack(spacing: Theme.Space.sm) {
                feedbackIcon(symbol: event.symbol, tint: Theme.brandBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.displayName)
                        .font(Theme.display(.subheadline, weight: .medium))
                        .foregroundStyle(.primary)
                    Text("音 + \(event.hapticLevel.label)")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Theme.Space.sm)
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.brandPink)
            }
        }
        .buttonStyle(.plain)
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.chip)
        .accessibilityLabel("试听：\(event.displayName)")
    }

    // MARK: - 动作

    /// 按真实场景顺序顺播一遍（每条约 0.4 秒，试听不节流）
    private func playSequence() {
        let events: [FeedbackEvent] = [.tap, .light, .select, .toggleOn, .toggleOff, .send, .success, .warning, .failure, .complete]
        Task { @MainActor in
            for event in events {
                SoundCenter.shared.audition(event)
                try? await Task.sleep(for: .milliseconds(420))
            }
        }
    }
}

#Preview {
    FeedbackPreviewView()
        .padding()
}