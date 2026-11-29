import Foundation
import SwiftUI

/// 全 App 背景：跟随系统浅色/深色切换的品牌化渐变。
/// 深色 = 深空 + 品牌极光；浅色 = 近白 + 同色系淡彩（保证材质卡片在两种模式下都有层次）。
/// 用 SwiftUI 的 LinearGradient / RadialGradient 叠加实现（不依赖 blur），
/// 开启「减弱动态效果」时自动静止。
struct OceanBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    /// 一团极光：颜色 / 相对位置 / 半径 / 漂移幅度 / 相位
    private struct Blob {
        let color: Color
        let cx: CGFloat
        let cy: CGFloat
        let r: CGFloat
        let dx: CGFloat
        let dy: CGFloat
        let phase: CGFloat
    }

    private let blobs: [Blob] = [
        Blob(color: Theme.brandPurple, cx: 0.18, cy: 0.16, r: 0.62, dx: 0.05, dy: 0.04, phase: 0.0),
        Blob(color: Theme.brandBlue,   cx: 0.86, cy: 0.30, r: 0.55, dx: 0.04, dy: 0.06, phase: 1.7),
        Blob(color: Theme.brandCyan,   cx: 0.50, cy: 0.94, r: 0.50, dx: 0.06, dy: 0.03, phase: 3.1),
    ]

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                ZStack {
                    baseGradient
                    ForEach(Array(blobs.enumerated()), id: \.offset) { _, blob in
                        blobView(blob, at: timeline.date.timeIntervalSince1970, in: geo.size)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    /// 底色：深空 / 近白
    private var baseGradient: some View {
        LinearGradient(
            colors: isDark
                ? [Theme.bgTop, Theme.bgBottom]
                : [Color(hex: 0xF6F8FF), Color(hex: 0xE7ECFA)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 单团极光：径向渐变 + 轻微漂移
    private func blobView(_ blob: Blob, at t: TimeInterval, in size: CGSize) -> some View {
        let cx = size.width * (blob.cx + sin(t * 0.10 + blob.phase) * blob.dx)
        let cy = size.height * (blob.cy + cos(t * 0.13 + blob.phase) * blob.dy)
        let r = min(size.width, size.height) * blob.r
        return RadialGradient(
            colors: [blob.color.opacity(isDark ? 0.30 : 0.20), blob.color.opacity(0)],
            center: .center,
            startRadius: 0,
            endRadius: r
        )
        .frame(width: r * 2, height: r * 2)
        .position(x: cx, y: cy)
        .blendMode(.plusLighter)
    }
}

#Preview {
    VStack {
        OceanBackground()
        Spacer()
    }
    .ignoresSafeArea()
}
