import UIKit

/// 系统级触觉反馈（HIG：用触觉确认操作结果，而不是弹窗）。
/// 用法：Haptics.impact(.light) / Haptics.notify(.success) / Haptics.selection()
enum Haptics {

    /// 轻交互（切换、拖拽、步进）
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).prepare()
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    /// 操作结果（成功 / 失败 / 警告）
    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().prepare()
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    /// 选择类变化（分段控件、Picker）
    static func selection() {
        UISelectionFeedbackGenerator().prepare()
        UISelectionFeedbackGenerator().selectionChanged()
    }
}