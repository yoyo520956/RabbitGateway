import Foundation
import Observation

// ============================================================================
// 运行计时器：从 App 进程启动那一刻开始计时。
// 规则：每次启动自动清零，不跨启动叠加——显示的是「本次正常运行时长」。
// ============================================================================

@Observable
final class UptimeClock {
    static let shared = UptimeClock()

    /// 进程启动时刻（启动后永不改变）
    let launchDate: Date

    private init() {
        launchDate = Date()
    }

    /// 距启动的秒数
    var elapsed: TimeInterval {
        Date().timeIntervalSince(launchDate)
    }

    /// 「X 小时 Y 分钟」；不足 1 小时显示分钟秒；不足 1 分钟显示秒
    static func formatted(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d 小时 %d 分钟", hours, minutes)
        }
        if minutes > 0 {
            return String(format: "%d 分钟 %d 秒", minutes, seconds)
        }
        return "\(seconds) 秒"
    }

    /// 当前本次运行时长文本
    static func nowText() -> String {
        formatted(shared.elapsed)
    }
}