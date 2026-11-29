import Foundation
import UserNotifications

// ============================================================================
// 渠道失败本地通知：使用 iOS **本地通知**（UNUserNotificationCenter），
// 不需要任何 entitlement / 不需要推送证书 —— 免费个人证书签名也能用。
// 由设置页「失败本地通知」开关控制；带 60 秒节流，避免轮换时刷屏。
//
// 本轮新增：本地通知之后，若设置里填了 Webhook 地址（合法 https URL），
// 再 URLSession POST 一份 JSON（title / body / time）——结果忽略失败，
// 不影响本地通知；节流逻辑保持不变（与本地通知共用同一窗口）。
// ============================================================================

enum FailureNotifier {

    /// App 启动时申请本地通知权限（用户拒绝也不影响任何功能）
    static func requestAuthorizationIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            // 权限结果不影响主流程
        }
    }

    /// 满足开关且过了节流窗口才发通知（本地通知 + Webhook 二连发）
    static func notifyIfNeeded(store: DataStore, title: String, body: String) {
        guard store.data.settings.notifyOnFailure else { return }
        let now = Date()
        if now.timeIntervalSince(lastNotifiedAt) < throttleInterval { return }
        lastNotifiedAt = now

        // 本地通知（免费证书可用：本地通知不需要任何 entitlement）
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)

        // Webhook 报警（本地通知之外的自建推送；失败一律忽略，不影响主流程）
        postWebhookIfNeeded(store: store, title: title, body: body)
    }

    /// 设置里填了合法 https Webhook 地址时，异步 POST 一份 JSON：
    /// {"title": …, "body": …, "time": ISO8601}。请求结果忽略失败。
    private static func postWebhookIfNeeded(store: DataStore, title: String, body: String) {
        let raw = store.data.settings.webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host != nil else { return }
        let payload: [String: String] = [
            "title": title,
            "body": body,
            "time": Self.isoFormatter.string(from: Date()),
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        URLSession.shared.dataTask(with: request).resume()
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static var lastNotifiedAt: Date = .distantPast
    private static let throttleInterval: TimeInterval = 60
}