import Foundation

// ============================================================================
// 网关运行心跳：一次「开一次」的启动计时器，每秒刷新灵动岛运行时长，
// 每 30 秒刷新桌面小组件快照，并同步一次灵动岛可用性（用户在系统设置里
// 关掉实时活动后，回到 App 能立刻反映出来，不需要重启）。
// ============================================================================

@MainActor
final class GatewayHeartbeat {
    static let shared = GatewayHeartbeat()

    private init() {}

    private var task: Task<Void, Never>?

    /// 心跳是否在跑
    var isRunning: Bool { task?.isCancelled == false }

    /// 启动心跳；重复调用会先取消旧任务
    func start(store: DataStore) {
        stop()
        task = Task { [weak self] in
            var lastSnapshot = Date.distantPast
            while !Task.isCancelled {
                LiveActivityController.shared.updateUptime()
                LiveActivityController.shared.refreshAvailability()
                if Date().timeIntervalSince(lastSnapshot) >= 30 {
                    lastSnapshot = Date()
                    GatewayWidgetSnapshot.makeSnapshot(from: store).apply(to: store)
                }
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self else { return }
            self.task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}