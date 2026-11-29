import SwiftUI

// MARK: - 分区标题（图标方块 + 标题 + 右侧操作）

struct SectionHeader<Trailing: View>: View {
    var title: String
    var systemImage: String?
    var color: Color = Theme.brandBlue
    @ViewBuilder var trailing: Trailing

    init(title: String, systemImage: String? = nil, color: Color = Theme.brandBlue, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            if let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                        .fill(color.opacity(0.20))
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(color)
                }
                .frame(width: 28, height: 28)
            }
            Text(title)
                .font(Theme.display(.headline))
                .foregroundStyle(.primary)
            Spacer(minLength: Theme.Space.sm)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, systemImage: String? = nil, color: Color = Theme.brandBlue) {
        self.init(title: title, systemImage: systemImage, color: color) { EmptyView() }
    }
}

// MARK: - 数据小卡

struct StatTile: View {
    var title: String
    var value: String
    var systemImage: String
    var tint: Color = Theme.brandBlue

    var body: some View {
        GlassCard(padding: Theme.Space.md, cornerRadius: Theme.Radius.tile) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.18))
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                }
                .frame(width: 30, height: 30)
                Spacer(minLength: 0)
                Text(value)
                    .font(Theme.display(.title3, weight: .bold))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text(title)
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    var systemImage: String
    var title: String
    var message: String
    var action: (() -> Void)? = nil
    var actionTitle: String = ""

    var body: some View {
        VStack(spacing: Theme.Space.md) {
            ZStack {
                Circle()
                    .fill(Theme.brandGradient)
                    .frame(width: 64, height: 64)
                    .opacity(0.9)
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: Theme.brandBlue.opacity(0.35), radius: 16, y: 8)
            Text(title)
                .font(Theme.display(.headline))
            Text(message)
                .font(Theme.display(.subheadline))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Space.lg)
            if let action, !actionTitle.isEmpty {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .padding(.horizontal, Theme.Space.xl)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xl)
    }
}

// MARK: - 勾选行（用于"本地 / 无服务器 / 无登录"这类特性说明）

struct CheckRow: View {
    var title: String
    var subtitle: String? = nil
    var systemImage: String
    var tint: Color = Theme.success

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(.subheadline, weight: .medium))
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 状态胶囊

struct StatusPill: View {
    var text: String
    var color: Color
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(Theme.display(.caption2, weight: .semibold))
                .foregroundStyle(filled ? .white : color)
        }
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, 5)
        .background(Capsule().fill(filled ? color : color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - 标签（小圆角文字）

struct TagChip: View {
    var text: String
    var color: Color = Theme.brandBlue

    var body: some View {
        Text(text)
            .font(Theme.display(.caption2, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, Theme.Space.sm)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - 兔子标识（与 App 图标同款图形的矢量缩小版）

struct MascotMark: View {
    var size: CGFloat

    private func dot(_ d: CGFloat, _ color: Color, at point: CGPoint) -> some View {
        Circle()
            .fill(color)
            .frame(width: size * d, height: size * d)
            .position(point)
    }

    var body: some View {
        ZStack {
            // 背景：品牌渐变圆角方
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Theme.brandGradient)
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(colors: [.white.opacity(0.26), .clear], startPoint: .top, endPoint: .center)
                )
            // 网关圆环（右上方断开）
            Circle()
                .trim(from: 0.08, to: 0.86)
                .stroke(style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round))
                .foregroundStyle(.white.opacity(0.92))
                .rotationEffect(.degrees(90))
                .frame(width: size * 0.64, height: size * 0.64)
                .position(x: size * 0.5, y: size * 0.52)
            // 圆环上的三个节点（连接多家上游）
            dot(0.068, Theme.brandMint, at: CGPoint(x: size * 0.27, y: size * 0.35))
            dot(0.058, .white, at: CGPoint(x: size * 0.80, y: size * 0.50))
            dot(0.05, Theme.brandPink, at: CGPoint(x: size * 0.69, y: size * 0.80))
            // 兔耳
            Ellipse()
                .fill(.white)
                .frame(width: size * 0.085, height: size * 0.165)
                .rotationEffect(.degrees(-11))
                .position(x: size * 0.42, y: size * 0.355)
            Ellipse()
                .fill(.white)
                .frame(width: size * 0.085, height: size * 0.165)
                .rotationEffect(.degrees(11))
                .position(x: size * 0.58, y: size * 0.355)
            // 耳朵内侧
            Ellipse()
                .fill(Theme.brandPink)
                .frame(width: size * 0.045, height: size * 0.11)
                .rotationEffect(.degrees(-11))
                .position(x: size * 0.421, y: size * 0.372)
            Ellipse()
                .fill(Theme.brandPink)
                .frame(width: size * 0.045, height: size * 0.11)
                .rotationEffect(.degrees(11))
                .position(x: size * 0.579, y: size * 0.372)
            // 兔头
            Ellipse()
                .fill(.white)
                .frame(width: size * 0.30, height: size * 0.26)
                .position(x: size * 0.5, y: size * 0.58)
            // 眼睛
            Ellipse()
                .fill(Theme.ink)
                .frame(width: size * 0.021, height: size * 0.027)
                .position(x: size * 0.451, y: size * 0.556)
            Ellipse()
                .fill(Theme.ink)
                .frame(width: size * 0.021, height: size * 0.027)
                .position(x: size * 0.549, y: size * 0.556)
            // 鼻子
            Ellipse()
                .fill(Theme.brandPink)
                .frame(width: size * 0.028, height: size * 0.018)
                .position(x: size * 0.5, y: size * 0.607)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .stroke(.white.opacity(0.35), lineWidth: size * 0.014)
        )
    }
}

#Preview {
    ZStack {
        OceanBackground().ignoresSafeArea()
        VStack(spacing: Theme.Space.lg) {
            MascotMark(size: 96)
            SectionHeader(title: "分区标题", systemImage: "star.fill")
            HStack {
                StatTile(title: "渠道", value: "12", systemImage: "server.rack")
                StatTile(title: "余额", value: "$6.24", systemImage: "dollarsign.circle.fill", tint: Theme.success)
            }
            StatusPill(text: "运行中", color: Theme.success)
            TagChip(text: "OpenAI 兼容")
        }
        .padding()
    }
}