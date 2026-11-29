import AudioToolbox
import Foundation
import UIKit

// ============================================================================
// 兔子网关 · 音效与触觉中枢（苹果质感反馈体系的唯一入口）
//
// 设计原则（HIG）：
//  - 反馈是「操作结果的确认」，不是装饰：轻点给一声轻音，成败给一次通知级触觉，
//    其余一律克制，不在每次滚动 / 输入时出声。
//  - 全部音效走系统的 AudioServicesPlaySystemSound（AudioToolbox），
//    不打包任何音频资源，随系统「音量克制」的 UI 音家族（pop / click 家族）。
//  - 同一事件 300ms 内不重复触发（节流），避免流式逐字反馈变成噪音。
//  - 音效 / 触觉各有一个总开关（UserDefaults 持久化，默认开），
//    触觉强度（轻 / 中 / 重）同样本机记忆；设置页用 FeedbackPreviewView 调节。
//
// 触觉不重复造轮子：直接复用 Design/Haptics.swift 的封装
// （Haptics.impact / Haptics.notify / Haptics.selection）。
// ============================================================================

@Observable
final class SoundCenter {

    /// 全局单例。反馈无状态语义，所有调用方共享同一份开关与节流表。
    static let shared = SoundCenter()

    // MARK: - UserDefaults 键（默认全部开启）

    /// 音效总开关的持久化键
    static let soundEnabledKey = "feedback.sound.enabled"
    /// 触觉总开关的持久化键
    static let hapticEnabledKey = "feedback.haptic.enabled"
    /// 触觉强度（轻 / 中 / 重）的持久化键
    static let hapticStrengthKey = "feedback.haptic.strength"

    /// 同一事件的节流窗口：300ms 内不重复触发
    static let throttleWindow: TimeInterval = 0.3

    // MARK: - 开关状态（@Observable：设置页改一处，全 App 即时生效）

    /// 音效总开关（默认 true；关闭后语义方法只留触觉）
    var soundEnabled: Bool {
        didSet {
            if oldValue != soundEnabled {
                defaults.set(soundEnabled, forKey: Self.soundEnabledKey)
            }
        }
    }

    /// 触觉总开关（默认 true；关闭后语义方法只留音效）
    var hapticEnabled: Bool {
        didSet {
            if oldValue != hapticEnabled {
                defaults.set(hapticEnabled, forKey: Self.hapticEnabledKey)
            }
        }
    }

    /// 触觉强度：轻 / 中 / 重（影响冲击类触觉的力度，默认中）
    var hapticStrength: HapticStrength {
        didSet {
            if oldValue != hapticStrength {
                defaults.set(hapticStrength.rawValue, forKey: Self.hapticStrengthKey)
            }
        }
    }

    // MARK: - 内部状态

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// 节流表：事件键 → 上次触发时间（timeIntervalSince1970）
    @ObservationIgnored private var lastFired: [String: TimeInterval] = [:]
    /// 节流表的锁（streamTick 可能在流式回调整里被密集调用）
    @ObservationIgnored private let throttleLock = NSLock()

    private init() {
        let defaults = UserDefaults.standard
        // 从未写入过 = 默认开启（object(forKey:) 为 nil 时不能当成 false）
        let sound = defaults.object(forKey: Self.soundEnabledKey) == nil
            ? true
            : defaults.bool(forKey: Self.soundEnabledKey)
        let haptic = defaults.object(forKey: Self.hapticEnabledKey) == nil
            ? true
            : defaults.bool(forKey: Self.hapticEnabledKey)
        let strength = HapticStrength(rawValue: defaults.string(forKey: Self.hapticStrengthKey) ?? "") ?? .medium
        self.soundEnabled = sound
        self.hapticEnabled = haptic
        self.hapticStrength = strength
    }

    // MARK: - 语义方法（音效 + 触觉成对给出，分别受两个总开关控制）

    /// 轻点：行点按 / 图标按钮 / 键盘上方的小操作
    func tap()       { respond(to: .tap) }
    /// 选择：Picker / 分段控件 / 筛选切换（选择类触觉）
    func select()    { respond(to: .select) }
    /// 开关打开：上扬短音 + 轻冲击
    func toggleOn()  { respond(to: .toggleOn) }
    /// 开关关闭：略沉短音 + 轻冲击
    func toggleOff() { respond(to: .toggleOff) }
    /// 发送：请求发出的「嗖」+ 中冲击
    func send()      { respond(to: .send) }
    /// 成功：保存 / 测试通过 / 刷新完成（通知级成功触觉）
    func success()   { respond(to: .success) }
    /// 警告：输入不合法 / 删除确认 / 流式中途失败（通知级警告触觉）
    func warning()   { respond(to: .warning) }
    /// 失败：请求失败 / 删除失败（通知级错误触觉）
    func failure()   { respond(to: .failure) }
    /// 流式逐字：极轻的细咔哒，密集但有 300ms 节流兜底，不出触觉
    func streamTick() { respond(to: .streamTick) }
    /// 完成：整段输出收尾的轻音
    func complete()  { respond(to: .complete) }

    /// 播放某个事件的完整反馈（音 + 触觉；带 300ms 同事件节流）
    func play(_ event: FeedbackEvent) {
        respond(to: event)
    }

    /// 试听（设置页用）：绕过 300ms 节流，连着点也能每次都听到
    func audition(_ event: FeedbackEvent) {
        respond(to: event, force: true)
    }

    // MARK: - 核心：一次反馈 = 可选音 + 可选触觉，300ms 同事件节流

    private func respond(to event: FeedbackEvent, force: Bool = false) {
        guard passThrottle(for: event.rawValue, force: force) else { return }
        if soundEnabled {
            AudioServicesPlaySystemSound(event.soundID)
        }
        if hapticEnabled, event.hapticLevel != .none {
            event.hapticLevel.play(strength: hapticStrength)
        }
    }

    /// 节流闸门：同一事件在 300ms 内只放行一次；force = 试听，直接放行
    private func passThrottle(for key: String, force: Bool) -> Bool {
        if force { return true }
        throttleLock.lock()
        defer { throttleLock.unlock() }
        let now = Date().timeIntervalSince1970
        let last = lastFired[key] ?? (-.infinity)
        guard now - last >= Self.throttleWindow else { return false }
        lastFired[key] = now
        return true
    }
}

// ============================================================================
// 反馈事件表：每个语义唯一对应一个系统音 + 一个触觉档位。
// SoundCenter 的语义方法只是这张表的糖；试听列表也直接遍历它。
// ============================================================================

/// 一次反馈的「事件」：系统音 ID + 触觉档位 + 中文名（设置页试听行共用）
enum FeedbackEvent: String, CaseIterable, Identifiable {

    /// 轻点（Tink：最轻的点按音）
    case tap
    /// 选择变化（Click：分段 / Picker 的咔哒）
    case select
    /// 开关打开
    case toggleOn
    /// 开关关闭
    case toggleOff
    /// 发送请求
    case send
    /// 成功
    case success
    /// 警告
    case warning
    /// 失败
    case failure
    /// 极轻（微妙状态变化：最轻的点按音 + .soft 极轻触觉）
    case light
    /// 流式逐字（极细的咔哒，配 300ms 节流）
    case streamTick
    /// 整段完成（收尾轻音）
    case complete

    var id: String { rawValue }

    /// 设置页试听行的中文名
    var displayName: String {
        switch self {
        case .tap: return "轻点"
        case .select: return "选择"
        case .toggleOn: return "开关打开"
        case .toggleOff: return "开关关闭"
        case .send: return "发送"
        case .success: return "成功"
        case .warning: return "警告"
        case .failure: return "失败"
        case .light: return "极轻"
        case .streamTick: return "流式逐字"
        case .complete: return "完成"
        }
    }

    /// 试听行的 SF Symbol
    var symbol: String {
        switch self {
        case .tap: return "hand.tap.fill"
        case .select: return "square.grid.2x2.fill"
        case .toggleOn: return "switch.2"
        case .toggleOff: return "power"
        case .send: return "paperplane.fill"
        case .success: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        case .light: return "speaker.wave.1"
        case .streamTick: return "waveform"
        case .complete: return "flag.checkered"
        }
    }

    /// 系统音 ID（AudioToolbox，pop / click 家族，全部是零点几秒的极轻音）
    var soundID: SystemSoundID {
        switch self {
        case .tap: return 1104          // Tink：轻点
        case .select: return 1150       // Click：选择
        case .toggleOn: return 1105     // 开：短促上扬
        case .toggleOff: return 1106    // 关：略沉的短音
        case .send: return 1151         // 发送：轻微「嗖」
        case .success: return 1152      // 成功：轻鸣
        case .failure: return 1153      // 失败：短促低调
        case .light: return 1104        // 极轻：与轻点同源的最轻音
        case .warning: return 1154      // 警告：提示音
        case .streamTick: return 1155   // 流式：极细的咔哒
        case .complete: return 1156     // 完成：收尾轻音
        }
    }

    /// 触觉档位（与 SoundCenter 的语义方法一一对应）
    var hapticLevel: HapticLevel {
        switch self {
        case .tap: return .impactLight
        case .select: return .selection
        case .toggleOn: return .impactLight
        case .toggleOff: return .impactLight
        case .send: return .impactMedium
        case .success: return .notificationSuccess
        case .warning: return .notificationWarning
        case .failure: return .notificationError
        case .light: return .soft              // 极轻：iOS 17 .soft 档
        case .streamTick: return .none          // 流式密集反馈不出触觉
        case .complete: return .notificationSuccess
        }
    }
}

// ============================================================================
// 触觉档位与强度：档位决定「哪种触觉」，强度（轻 / 中 / 重）决定「多用力」。
// 触觉执行一律走 Design/Haptics.swift 的封装，不直接 new generator。
// ============================================================================

/// 触觉档位：一次反馈配哪一种系统触觉
enum HapticLevel {

    /// 无触觉（只出音效，例如流式逐字）
    case none
    /// 极轻（iOS 17 的 .soft，用于微妙状态变化）
    case soft
    /// 选择类（UISelectionFeedbackGenerator）
    case selection
    /// 轻冲击
    case impactLight
    /// 中冲击
    case impactMedium
    /// 重冲击
    case impactHeavy
    /// 通知 · 成功
    case notificationSuccess
    /// 通知 · 警告
    case notificationWarning
    /// 通知 · 失败
    case notificationError

    /// 档位中文名（设置页与调试文案）
    var label: String {
        switch self {
        case .none: return "无触觉"
        case .soft: return "极轻触觉"
        case .selection: return "选择触觉"
        case .impactLight: return "轻冲击"
        case .impactMedium: return "中冲击"
        case .impactHeavy: return "重冲击"
        case .notificationSuccess: return "成功触觉"
        case .notificationWarning: return "警告触觉"
        case .notificationError: return "失败触觉"
        }
    }

    /// 按用户选择的「轻 / 中 / 重」强度执行触觉（读 SoundCenter.shared.hapticStrength）
    func play(strength: HapticStrength) {
        switch self {
        case .none:
            return
        case .soft:
            Haptics.impact(.soft)                 // iOS 17 起可用的最轻档
        case .selection:
            Haptics.selection()
        case .notificationSuccess:
            Haptics.notify(.success)
        case .notificationWarning:
            Haptics.notify(.warning)
        case .notificationError:
            Haptics.notify(.error)
        case .impactLight:
            Haptics.impact(strength.impactStyle(tier: self))
        case .impactMedium:
            Haptics.impact(strength.impactStyle(tier: self))
        case .impactHeavy:
            Haptics.impact(strength.impactStyle(tier: self))
        }
    }
}

/// 触觉强度（设置页的「轻 / 中 / 重」）：影响冲击类触觉的力度
enum HapticStrength: String, CaseIterable, Identifiable {

    /// 轻
    case light
    /// 中（默认）
    case medium
    /// 重
    case heavy

    var id: String { rawValue }

    /// 分段控件 / 菜单用的中文名
    var label: String {
        switch self {
        case .light: return "轻"
        case .medium: return "中"
        case .heavy: return "重"
        }
    }

    /// 该强度下的冲击力度：档位（轻 / 中 / 重冲击）在基准上最多提一档，
    /// 重档位一律给 .heavy，保证语义层级不被强度设置抹平。
    func impactStyle(tier: HapticLevel) -> UIImpactFeedbackGenerator.FeedbackStyle {
        // 基准由用户强度决定
        let base: UIImpactFeedbackGenerator.FeedbackStyle
        switch self {
        case .light: base = .light
        case .medium: base = .medium
        case .heavy: base = .heavy
        }
        // 档位最多在基准上提一档
        switch tier {
        case .impactLight: return base
        case .impactMedium: return base == .heavy ? .heavy : (base == .medium ? .heavy : .medium)
        case .impactHeavy: return .heavy
        default: return base
        }
    }
}