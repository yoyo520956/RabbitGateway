import SwiftUI

/// 液态玻璃卡片：半透明材质 + 淡染 + 高光 + 渐变描边 + 柔和投影。
/// 深浅两种模式各自适配（描边/投影强度/高光），与 iOS 材质规范一致。
struct GlassCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme

    var padding: CGFloat = Theme.Space.lg
    var cornerRadius: CGFloat = Theme.Radius.card
    var tint: Color? = nil
    @ViewBuilder var content: Content

    private var isDark: Bool { scheme == .dark }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                (tint ?? Color.white).opacity(tint == nil ? (isDark ? 0.07 : 0.35) : (isDark ? 0.14 : 0.10)),
                                (tint ?? Color.white).opacity(tint == nil ? (isDark ? 0.02 : 0.18) : (isDark ? 0.05 : 0.04)),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    shape.fill(Theme.glassHighlight(scheme))
                }
                .clipShape(shape)
            }
            .overlay {
                shape.stroke(Theme.glassBorder(scheme), lineWidth: 1)
            }
            .compositingGroup()
            .shadow(
                color: isDark ? Color.black.opacity(0.30) : Color.black.opacity(0.08),
                radius: isDark ? 22 : 14,
                x: 0,
                y: isDark ? 12 : 6
            )
    }
}

/// 任意视图的玻璃卡片修饰器
struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = Theme.Space.lg
    var cornerRadius: CGFloat = Theme.Radius.card

    func body(content: Content) -> some View {
        GlassCard(padding: padding, cornerRadius: cornerRadius) { content }
    }
}

extension View {
    func glassCard(padding: CGFloat = Theme.Space.lg, cornerRadius: CGFloat = Theme.Radius.card) -> some View {
        modifier(GlassCardModifier(padding: padding, cornerRadius: cornerRadius))
    }

    /// 玻璃小圆片（设置行、列表行等）
    func glassRow(cornerRadius: CGFloat = Theme.Radius.control) -> some View {
        modifier(GlassRowModifier(cornerRadius: cornerRadius))
    }
}

struct GlassRowModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat

    private var isDark: Bool { scheme == .dark }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Theme.glassHighlight(scheme))
                }
                .clipShape(shape)
            }
            .overlay { shape.stroke(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06), lineWidth: 1) }
    }
}

// MARK: - 按钮样式

/// 主按钮：品牌渐变胶囊
struct PrimaryButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.display(.headline))
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 10 : 14)
            .padding(.horizontal, compact ? Theme.Space.md : Theme.Space.lg)
            .background(Theme.brandGradient, in: Capsule())
            .foregroundStyle(.white)
            .shadow(color: Theme.brandBlue.opacity(0.40), radius: 14, x: 0, y: 8)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.22, bounce: 0.4), value: configuration.isPressed)
    }
}

/// 次按钮：玻璃胶囊
struct GlassButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.display(.headline))
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 10 : 14)
            .padding(.horizontal, compact ? Theme.Space.md : Theme.Space.lg)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
            .foregroundStyle(.primary)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.22, bounce: 0.4), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var brandPrimary: PrimaryButtonStyle { .init() }
}

extension ButtonStyle where Self == GlassButtonStyle {
    static var brandGlass: GlassButtonStyle { .init() }
}