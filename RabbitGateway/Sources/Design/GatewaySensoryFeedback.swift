import SwiftUI

// ============================================================================
// 语义化反馈的 SwiftUI 入口：等价 iOS 17 的 .sensoryFeedback(trigger:)，
// 但自带音效（AudioToolbox 系统音）与「音效 / 触觉」两个总开关，且不受
// 系统「振动」总开关之外的限制——用户在 App 内即可关闭任一通道。
//
// 典型用法：
//   .gatewayFeedback(.impact, trigger: sending)               // 发送请求
//   .gatewayFeedback(.success, trigger: phase == .finished)   // 请求成功
//   .gatewayFeedback(.failure, trigger: phase == .failed)     // 请求失败
//   .gatewayToggleFeedback(isEnabled, trigger: isEnabled)     // 开关开 / 关
//
// 语义与 .sensoryFeedback 一致：trigger 的值发生变化时触发一次，首次出现不触发；
// 想「一出现就响」的场景请改用 .onAppear { kind.perform() }。
// iOS 16.4 以下自动降级为 no-op（两个开关都不读、不挂任何回调）。
// ============================================================================

extension View {

    /// 语义反馈修饰器：trigger 变化时播放一次「音 + 触觉」。
    /// - Parameters:
    ///   - kind: 反馈语义（FeedbackKind）
    ///   - trigger: 任意 Equatable 触发值；变化即触发，初次渲染不触发
    func gatewayFeedback<Trigger: Equatable>(_ kind: FeedbackKind, trigger: Trigger) -> some View {
        modifier(GatewayFeedbackModifier(kind: kind, trigger: trigger))
    }

    /// 开关专用变体：trigger 变化时按 isOn 分别播「打开 / 关闭」。
    /// Toggle、滑动开关、左滑启停这类「一个值两个方向」的交互用它最准。
    func gatewayToggleFeedback<Trigger: Equatable>(_ isOn: Bool, trigger: Trigger) -> some View {
        modifier(GatewayToggleFeedbackModifier(isOn: isOn, trigger: trigger))
    }
}

/// gatewayFeedback 的 ViewModifier 版本（需要显式写类型时用，例如自定义容器）
struct GatewayFeedbackModifier<Trigger: Equatable>: ViewModifier {

    let kind: FeedbackKind
    let trigger: Trigger

    @ViewBuilder
    func body(content: Content) -> some View {
        // 读 SoundCenter.shared 的开关：任一通道开启才挂监听，
        // 全关时这个修饰器与不存在完全等价（no-op）。
        let center = SoundCenter.shared
        let feedbackEnabled = center.soundEnabled || center.hapticEnabled
        if #available(iOS 16.4, *), feedbackEnabled {
            content.onChange(of: trigger) { _, _ in
                kind.perform()
            }
        } else {
            content
        }
    }
}

/// gatewayToggleFeedback 的 ViewModifier 版本（isOn = 开关的新值）
struct GatewayToggleFeedbackModifier<Trigger: Equatable>: ViewModifier {

    let isOn: Bool
    let trigger: Trigger

    @ViewBuilder
    func body(content: Content) -> some View {
        let center = SoundCenter.shared
        let feedbackEnabled = center.soundEnabled || center.hapticEnabled
        if #available(iOS 16.4, *), feedbackEnabled {
            content.onChange(of: trigger) { _, _ in
                SoundCenter.shared.play(isOn ? .toggleOn : .toggleOff)
            }
        } else {
            content
        }
    }
}