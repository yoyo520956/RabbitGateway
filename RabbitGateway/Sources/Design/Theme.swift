import SwiftUI

// MARK: - 颜色扩展（十六进制）

extension Color {
    /// 十六进制初始化，例如 Color(hex: 0x6D5BF6)
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 兔子网关设计系统 —— 与 App 图标完全同一套视觉语言：
/// 深空底色、紫 → 蓝 → 青品牌渐变、液态玻璃卡片、圆角字体。
/// 调色板与 tools/make-icon.mjs 中的 C 常量一一对应。
enum Theme {

    // MARK: 品牌色（图标调色板）
    static let brandPurple = Color(hex: 0x6D5BF6) // 图标背景起点
    static let brandBlue   = Color(hex: 0x3B82F6) // 图标背景中点 / 强调色
    static let brandCyan   = Color(hex: 0x22D3EE) // 图标背景终点
    static let brandPink   = Color(hex: 0xF4A8D8)
    static let brandMint   = Color(hex: 0xA7F3D0)
    static let ink         = Color(hex: 0x1E1B4B)

    // MARK: 背景色（深空）
    static let bgTop    = Color(hex: 0x0B1020)
    static let bgBottom = Color(hex: 0x131A3A)

    // MARK: 语义色
    static let success = Color(hex: 0x34D399)
    static let warning = Color(hex: 0xFBBF24)
    static let danger  = Color(hex: 0xF87171)
    static let info    = Color(hex: 0x60A5FA)

    // MARK: 渐变
    /// 主品牌渐变（图标背景同款）
    static let brandGradient = LinearGradient(
        colors: [brandPurple, brandBlue, brandCyan],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    /// 英雄区域渐变（横向，更鲜亮）
    static let heroGradient = LinearGradient(
        colors: [brandPurple, brandBlue],
        startPoint: .leading,
        endPoint: .trailing
    )
    /// 玻璃卡片上的淡色高光
    static let glassHighlight = LinearGradient(
        colors: [Color.white.opacity(0.16), Color.clear],
        startPoint: .top,
        endPoint: .center
    )
    /// 玻璃描边（随浅色/深色切换：深色用白、浅色用极淡黑，模拟 iOS 材质边缘）
    static func glassBorder(_ scheme: ColorScheme) -> LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color.black.opacity(0.10), Color.black.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 玻璃高光（深色才需要顶部亮边）
    static func glassHighlight(_ scheme: ColorScheme) -> LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color.white.opacity(0.16), Color.clear], startPoint: .top, endPoint: .center)
            : LinearGradient(colors: [Color.white.opacity(0.55), Color.clear], startPoint: .top, endPoint: .center)
    }

    // MARK: 强调色（系统控件跟随：TabView/Toggle/Slider/Segmented）

    enum Accent: String, Codable, CaseIterable, Identifiable {
        case brand = "品牌蓝", purple = "紫", cyan = "青", mint = "薄荷", orange = "橙", pink = "粉"
        var id: String { rawValue }

        var color: Color {
            switch self {
            case .brand: return Theme.brandBlue
            case .purple: return Theme.brandPurple
            case .cyan: return Theme.brandCyan
            case .mint: return Theme.brandMint
            case .orange: return Color(hex: 0xFB923C)
            case .pink: return Theme.brandPink
            }
        }
    }

    // MARK: 字体
    /// 系统同款 SF Pro（HIG 默认）：全 App 正文一律用它，保证 iOS 原生观感
    static func display(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        .system(style, weight: weight)
    }

    /// 品牌时刻专用圆体（欢迎语、兔子标识标题等少量点缀）
    static func displayRounded(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        .system(style, design: .rounded, weight: weight)
    }

    /// 等宽数字（金额 / 倒计时 / Key）
    static func mono(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        .system(style, design: .monospaced, weight: weight)
    }

    // MARK: 间距
    enum Space {
        static let xs: CGFloat = 6
        static let sm: CGFloat = 10
        static let md: CGFloat = 14
        static let lg: CGFloat = 20
        static let xl: CGFloat = 28
    }

    // MARK: 圆角
    enum Radius {
        static let card: CGFloat = 24
        static let control: CGFloat = 14
        static let tile: CGFloat = 18
        static let chip: CGFloat = 9
        static let squircle: CGFloat = 11
    }

    // MARK: 额度格式化（one-api 默认 quota_per_unit = 500000，1 美元 = 50 万额度）
    static let quotaPerUnit: Double = 500_000

    /// 额度值 → 美元
    static func quotaToUSD(_ quota: Double) -> Double { quota / quotaPerUnit }

    static func formatQuota(_ quota: Double, inUSD: Bool) -> String {
        if inUSD {
            let usd = quotaToUSD(quota)
            if usd >= 1000 { return String(format: "$%.1fK", usd / 1000) }
            if usd >= 1 { return String(format: "$%.2f", usd) }
            if usd > 0 { return String(format: "$%.4f", usd) }
            return "$0.00"
        } else {
            return String(format: "%.0f", quota)
        }
    }

    /// token 数紧凑格式：999 → "999"；1500 → "1.5K"；100000 → "100K";1.5M
    /// （统一用大写 K / M，与美元格式一致，避免同一屏出现两种大小写）
    static func formatTokenCount(_ count: Int) -> String {
        if count < 1000 { return "\(count)" }
        if count < 1_000_000 {
            let k = Double(count) / 1000
            return k == k.rounded() ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
        }
        let m = Double(count) / 1_000_000
        return m == m.rounded() ? String(format: "%.0fM", m) : String(format: "%.1fM", m)
    }
}