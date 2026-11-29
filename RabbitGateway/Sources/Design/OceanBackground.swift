import SwiftUI

/// 全 App 背景：跟随系统浅色/深色切换的品牌化渐变。
/// 深色 = 深空 + 品牌极光；浅色 = 近白 + 同色系淡彩（保证材质卡片在两种模式下都有层次）。
/// 用 Canvas 画径向渐变（不依赖 blur），开启「减弱动态效果」时自动静止。
struct OceanBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                // 底色
                var base = Path()
                base.addRect(CGRect(origin: .zero, size: size))
                let stops = isDark
                    ? [Theme.bgTop, Theme.bgBottom]
                    : [Color(hex: 0xF6F8FF), Color(hex: 0xE7ECFA)]
                context.fill(
                    base,
                    with: GraphicsContext.Shading.linearGradient(
                        Gradient(colors: stops),
                        startPoint: CGPoint(x: size.width / 2, y: 0),
                        endPoint: CGPoint(x: size.width / 2, y: size.height)
                    )
                )
                let t = timeline.date.timeIntervalSince1970
                // 三团极光：紫 / 蓝 / 青
                let blobs: [(color: Color, cx: CGFloat, cy: CGFloat, r: CGFloat, dx: CGFloat, dy: CGFloat, phase: CGFloat)] = [
                    (Theme.brandPurple, 0.18, 0.16, 0.62, 0.05, 0.04, 0.0),
                    (Theme.brandBlue,   0.86, 0.30, 0.55, 0.04, 0.06, 1.7),
                    (Theme.brandCyan,   0.50, 0.94, 0.50, 0.06, 0.03, 3.1),
                ]
                for blob in blobs {
                    let cx = size.width * (blob.cx + sin(t * 0.10 + blob.phase) * blob.dx)
                    let cy = size.height * (blob.cy + cos(t * 0.13 + blob.phase) * blob.dy)
                    let r = min(size.width, size.height) * blob.r
                    let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                    var p = Path()
                    p.addEllipse(in: rect)
                    context.fill(
                        p,
                        with: .radialGradient(
                            .init(
                                colors: [blob.color.opacity(isDark ? 0.30 : 0.20), blob.color.opacity(0)],
                                center: CGPoint(x: cx, y: cy),
                                startRadius: 0,
                                endRadius: r
                            )
                        )
                    )
                }
            }
        }
        .ignoresSafeArea()
    }
}

#Preview {
    VStack {
        OceanBackground()
        Spacer()
    }
    .ignoresSafeArea()
}