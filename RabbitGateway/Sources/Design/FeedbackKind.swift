import SwiftUI

// ============================================================================
// 语义化反馈：给 SwiftUI 的交互点一个「意图」，而不是一次声音 / 一次震动。
//  View 侧用法（.gatewayFeedback(.impact, trigger: sending)）见
//  GatewaySensoryFeedback.swift；音与触觉的最终执行在 SoundCenter / Haptics。
//  每个 case 都注明：什么时候用、配什么音、配什么触觉强度。
// ============================================================================

/// 一次界面反馈的语义（苹果 HIG：反馈确认操作，不制造噪音）
enum FeedbackKind: CaseIterable, Hashable, Identifiable {

    /// 轻点：行点按 / 图标按钮 / 键盘上方的轻操作。
    /// 音 = Tink（1104）；触觉 = 轻冲击（受「轻 / 中 / 重」强度设置影响）。
    case tap

    /// 选择：Picker / 分段控件 / 筛选切换这类「选择位置变了」。
    /// 音 = Click（1150）；触觉 = 选择类（UISelectionFeedbackGenerator）。
    case select

    /// 成功：保存、测试通过、刷新完成、批量任务全部成功。
    /// 音 = 轻鸣（1152）；触觉 = 通知级成功。
    case success

    /// 警告：输入不合法、删除确认、流式中途断线（仍保留部分输出）、部分渠道失败。
    /// 音 = 提示音（1154）；触觉 = 通知级警告。
    case warning

    /// 失败：请求失败、删除失败、引擎抛错。
    /// 音 = 短促低调（1153）；触觉 = 通知级错误。
    case failure

    /// 冲击：发送请求、拖拽手柄、大幅度步进这类「明显的作用力」。
    /// 音 = 嗖（1151）；触觉 = 中冲击。
    case impact

    /// 极轻：流式逐字、微妙的进度变化，存在感越低越好。
    /// 音 = 最轻的点按音；触觉 = iOS 17 的 .soft 极轻档。
    case light

    var id: Self { self }

    /// 映射到 SoundCenter 语义方法 / FeedbackEvent（音效来源）
    var event: FeedbackEvent {
        switch self {
        case .tap: return .tap
        case .select: return .select
        case .success: return .success
        case .warning: return .warning
        case .failure: return .failure
        case .impact: return .send
        case .light: return .light
        }
    }

    /// 触觉强度档位（点击「轻 / 中 / 重」强度后由 SoundCenter 换算成实际力度）。
    /// 直接取事件表的档位，保证与 SoundCenter 实际播放的触觉永不漂移；
    /// 各 case 的注释里写明了「轻冲击 / 选择 / .soft / 通知级」的对应关系。
    var haptic: HapticLevel {
        event.hapticLevel
    }

    /// 中文名（设置页试听列表 / 无障碍标签）
    var displayName: String {
        switch self {
        case .tap: return "轻点"
        case .select: return "选择"
        case .success: return "成功"
        case .warning: return "警告"
        case .failure: return "失败"
        case .impact: return "冲击"
        case .light: return "极轻"
        }
    }

    /// 试听行的 SF Symbol
    var symbol: String {
        switch self {
        case .tap: return "hand.tap.fill"
        case .select: return "square.grid.2x2.fill"
        case .success: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        case .impact: return "paperplane.fill"
        case .light: return "waveform"
        }
    }

    /// 播放这一语义的完整反馈（音 + 触觉；分别受 SoundCenter 的总开关控制）。
    /// 已内置 300ms 同事件节流，可安全地放在 onChange / 按钮回调里直接调用。
    func perform() {
        SoundCenter.shared.play(event)
    }
}